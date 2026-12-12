import 'dart:async';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pack_log/core/analytics/core_analytics_service.dart';
import 'package:pack_log/core/database/database.dart';
import 'package:pack_log/features/trips/model/suitcase_edit.dart';
import 'package:pack_log/core/database/tables/mixins/syncable_table.dart';
import 'package:pack_log/core/monitoring/monitoring_service.dart';
import 'package:pack_log/core/sync/supabase_repository.dart';
import 'package:pack_log/core/sync/sync_service.dart';
import 'package:pack_log/core/sync/sync_orchestrator.dart';
import 'package:pack_log/core/sync/sync_session.dart';
import 'package:pack_log/core/sync/tombstone_config_service.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/luggages/model/luggage_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import '../../helpers/test_database_setup.dart';

class MockSupabaseRepository extends Mock implements SupabaseRepository {}

class MockMonitoringService extends Mock implements AppMonitoringService {}

class MockTombstoneConfigService extends Mock
    implements TombstoneConfigService {}

class MockCoreAnalyticsService extends Mock implements CoreAnalyticsService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late MockSupabaseRepository mockRemote;
  late MockMonitoringService mockMonitoring;
  late MockTombstoneConfigService mockTombstoneConfig;
  late SyncService syncService;

  setUp(() {
    database = createTestDatabase();
    mockRemote = MockSupabaseRepository();
    mockMonitoring = MockMonitoringService();
    mockTombstoneConfig = MockTombstoneConfigService();

    when(
      () => mockMonitoring.logBreadcrumb(
        any(),
        category: any(named: 'category'),
        data: any(named: 'data'),
      ),
    ).thenReturn(null);

    when(
      () => mockTombstoneConfig.getRetentionDays(),
    ).thenAnswer((_) async => 15);

    // Default: nessun kit sul server. I test dei kit lo sostituiscono.
    when(
      () => mockRemote.fetchAllKitsByUserId(any()),
    ).thenAnswer((_) async => []);
    when(
      () => mockRemote.fetchAllKitItemsByUserId(any()),
    ).thenAnswer((_) async => []);

    syncService = SyncService(
      housesDao: database.housesDao,
      itemsDao: database.itemsDao,
      spacesDao: database.spacesDao,
      luggagesDao: database.luggagesDao,
      kitsDao: database.kitsDao,
      kitItemsDao: database.kitItemsDao,
      tripsDao: database.tripsDao,
      suitcaseEditsDao: database.suitcaseEditsDao,
      remote: mockRemote,
      monitoring: mockMonitoring,
      tombstoneConfig: mockTombstoneConfig,
    );
  });

  tearDown(() async {
    await closeTestDatabase(database);
  });

  Future<void> insertHouse(String id, {DateTime? updatedAt}) async {
    final now = updatedAt ?? DateTime.now();
    await database.housesDao.insertHouse(
      HousesCompanion.insert(
        id: id,
        name: 'House $id',
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  Future<void> insertItem(
    String id,
    String houseId, {
    DateTime? updatedAt,
  }) async {
    final now = updatedAt ?? DateTime.now();
    await database.itemsDao.insertItem(
      ItemsCompanion.insert(
        id: id,
        houseId: houseId,
        name: 'Item $id',
        category: ItemCategory.varie,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  Future<void> insertTrip(String id, {DateTime? updatedAt}) async {
    final now = updatedAt ?? DateTime.now();
    await database.tripsDao.insertTrip(
      TripsCompanion.insert(
        id: id,
        name: 'Trip $id',
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  group('SyncService - processQueue', () {
    test(
      'tombstone recovery runs again for a replacement owner at same epoch',
      () async {
        // Recente: un tombstone più vecchio della retention si purga senza push.
        final now = DateTime.now().toUtc();
        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'stale-tombstone',
            name: 'Deleted',
            userId: const Value('user-A'),
            isDeleted: const Value(true),
            syncStatus: const Value(SyncStatus.synced),
            createdAt: now,
            updatedAt: now,
          ),
        );
        when(
          () => mockRemote.fetchHouseById(
            'stale-tombstone',
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => null);
        var pushes = 0;
        when(
          () => mockRemote.upsertHouse(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async {
          pushes++;
          throw StateError('offline');
        });

        final firstOwner = SyncLocalWriteBarrier()..beginSwitch(1);
        firstOwner.activate(firstOwner.createContext(1, 'user-A'));
        syncService.bindSessionBarrier(firstOwner);
        await syncService.processQueue();
        expect(pushes, 1);

        await database.housesDao.updateHouse(
          const HousesCompanion(
            id: Value('stale-tombstone'),
            syncStatus: Value(SyncStatus.synced),
            syncRetryCount: Value(0),
            lastSyncError: Value(null),
            nextSyncAttemptAt: Value(null),
          ),
        );
        expect(
          (await database.housesDao.findHouseById(
            'stale-tombstone',
          ))?.syncStatus,
          SyncStatus.synced,
        );
        final replacementOwner = SyncLocalWriteBarrier()..beginSwitch(1);
        replacementOwner.activate(replacementOwner.createContext(1, 'user-A'));
        syncService.bindSessionBarrier(replacementOwner);
        await syncService.processQueue();

        expect(pushes, 2);
      },
    );

    test('obsolete push keeps captured owner and skips its receipt', () async {
      final serverReceipt = Completer<DateTime>();
      final upsertStarted = Completer<Map<String, dynamic>>();
      final now = DateTime.utc(2026, 11, 10);
      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'owned-house',
          name: 'House',
          userId: const Value('user-A'),
          createdAt: now,
          updatedAt: now,
        ),
      );
      when(
        () => mockRemote.fetchHouseById(
          'owned-house',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => null);
      when(
        () => mockRemote.upsertHouse(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((invocation) {
        upsertStarted.complete(
          invocation.positionalArguments[0] as Map<String, dynamic>,
        );
        return serverReceipt.future;
      });
      final barrier = SyncLocalWriteBarrier()..beginSwitch(1);
      barrier.activate(barrier.createContext(1, 'user-A'));
      syncService.bindSessionBarrier(barrier);

      final push = syncService.processQueue();
      final payload = await upsertStarted.future;
      barrier.beginSwitch(2);
      serverReceipt.complete(DateTime.utc(2026, 11, 11));

      await expectLater(push, throwsA(isA<SyncSessionInvalid>()));
      expect(payload['user_id'], 'user-A');
      expect(
        (await database.housesDao.findHouseById('owned-house'))!.syncStatus,
        SyncStatus.pendingCreate,
      );
    });

    test(
      'new orchestrator drains a held DAO commit before preparing its owner',
      () async {
        final serverReceipt = Completer<DateTime>();
        final upsertStarted = Completer<void>();
        final now = DateTime.utc(2026, 11, 10);
        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'held-house',
            name: 'House',
            userId: const Value('user-A'),
            createdAt: now,
            updatedAt: now,
          ),
        );
        when(
          () => mockRemote.fetchHouseById(
            'held-house',
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => null);
        when(
          () => mockRemote.upsertHouse(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) {
          upsertStarted.complete();
          return serverReceipt.future;
        });
        final oldBarrier = SyncLocalWriteBarrier()..beginSwitch(1);
        oldBarrier.activate(oldBarrier.createContext(1, 'user-A'));
        syncService.bindSessionBarrier(oldBarrier);

        final oldPush = syncService.processQueue();
        await upsertStarted.future;
        final transactionStarted = Completer<void>();
        final finishTransaction = Completer<void>();
        final heldTransaction = database.transaction(() async {
          transactionStarted.complete();
          await finishTransaction.future;
        });
        await transactionStarted.future;
        serverReceipt.complete(DateTime.utc(2026, 11, 11));
        await Future<void>.delayed(Duration.zero);
        expect(oldBarrier.activeLocalWrites, 1);

        final newOrchestrator = SyncOrchestrator(syncService, mockMonitoring);
        var prepared = false;
        final replace = newOrchestrator.replaceSession(
          'user-B',
          prepareLocalData: () async {
            prepared = true;
            return false;
          },
        );
        await Future<void>.delayed(Duration.zero);
        expect(prepared, isFalse);

        finishTransaction.complete();
        await heldTransaction;
        await Future.wait([oldPush, replace]);
        expect(prepared, isTrue);
        newOrchestrator.dispose();
      },
    );

    test('pushes local record when remote does not exist', () async {
      await insertHouse('h1');

      when(
        () => mockRemote.fetchHouseById(
          'h1',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => null);
      when(
        () => mockRemote.upsertHouse(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => DateTime.utc(2026, 1, 1));

      await syncService.processQueue();

      verify(
        () => mockRemote.upsertHouse(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).called(1);

      final house = await database.housesDao.getHouseById('h1');
      expect(house!.syncStatus, equals(SyncStatus.synced));
    });

    test('pushes when local is newer than remote', () async {
      final localTime = DateTime(2026, 4, 28, 14, 0);
      final remoteTime = DateTime(2026, 4, 28, 12, 0);
      await insertHouse('h2', updatedAt: localTime);

      when(
        () => mockRemote.fetchHouseById(
          'h2',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer(
        (_) async => {
          'id': 'h2',
          'name': 'Remote House',
          'updated_at': remoteTime.toIso8601String(),
        },
      );
      when(
        () => mockRemote.upsertHouse(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => DateTime.utc(2026, 1, 1));

      await syncService.processQueue();

      verify(
        () => mockRemote.upsertHouse(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).called(1);
    });

    test('pulls remote when remote is newer or equal', () async {
      final localTime = DateTime(2026, 4, 28, 10, 0);
      final remoteTime = DateTime(2026, 4, 28, 14, 0);
      await insertHouse('h3', updatedAt: localTime);

      when(
        () => mockRemote.fetchHouseById(
          'h3',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer(
        (_) async => {
          'id': 'h3',
          'name': 'Updated Remote House',
          'description': null,
          'location_place_id': null,
          'location_display_name': null,
          'location_name': null,
          'location_city': null,
          'location_state': null,
          'location_country': null,
          'location_type': null,
          'location_lat': null,
          'location_lon': null,
          'icon_name': 'home',
          'is_primary': false,
          'created_at': localTime.toIso8601String(),
          'updated_at': remoteTime.toIso8601String(),
          'is_deleted': false,
        },
      );

      await syncService.processQueue();

      verifyNever(
        () => mockRemote.upsertHouse(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      );

      final house = await database.housesDao.getHouseById('h3');
      expect(house!.name, equals('Updated Remote House'));
      expect(house.syncStatus, equals(SyncStatus.synced));
    });

    test('continues processing after a single record failure', () async {
      await insertHouse('fail-house');
      await insertHouse('ok-house');

      when(
        () => mockRemote.fetchHouseById(
          'fail-house',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenThrow(Exception('network error'));
      when(
        () => mockRemote.fetchHouseById(
          'ok-house',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => null);
      when(
        () => mockRemote.upsertHouse(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => DateTime.utc(2026, 1, 1));

      await syncService.processQueue();

      final failHouse = await database.housesDao.getHouseById('fail-house');
      expect(failHouse!.syncRetryCount, equals(1));
      expect(failHouse.syncStatus, isNot(equals(SyncStatus.synced)));

      final okHouse = await database.housesDao.getHouseById('ok-house');
      expect(okHouse!.syncStatus, equals(SyncStatus.synced));
    });

    test(
      'processes in FK-safe order: houses → spaces → luggages → items → trips',
      () async {
        final callOrder = <String>[];

        await insertHouse('fk-house');
        await database.spacesDao.insertSpace(
          SpacesCompanion.insert(
            id: 'fk-space',
            houseId: 'fk-house',
            name: 'Armadio',
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ),
        );
        await database.luggagesDao.insertLuggage(
          LuggagesCompanion.insert(
            id: 'fk-luggage',
            houseId: Value('fk-house'),
            name: 'Zaino',
            sizeType: LuggageSize.cabinBaggage,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ),
        );
        await insertItem('fk-item', 'fk-house');
        await insertTrip('fk-trip');

        when(
          () => mockRemote.fetchHouseById(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async {
          callOrder.add('house');
          return null;
        });
        when(
          () => mockRemote.upsertHouse(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => DateTime.utc(2026, 1, 1));

        when(
          () => mockRemote.fetchSpaceById(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async {
          callOrder.add('space');
          return null;
        });
        when(
          () => mockRemote.upsertSpace(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => DateTime.utc(2026, 1, 1));

        when(
          () => mockRemote.fetchLuggageById(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async {
          callOrder.add('luggage');
          return null;
        });
        when(
          () => mockRemote.upsertLuggage(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => DateTime.utc(2026, 1, 1));

        when(
          () => mockRemote.fetchItemById(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async {
          callOrder.add('item');
          return null;
        });
        when(
          () => mockRemote.upsertItem(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => DateTime.utc(2026, 1, 1));

        when(
          () => mockRemote.fetchTripById(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async {
          callOrder.add('trip');
          return null;
        });
        when(
          () => mockRemote.upsertTrip(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => DateTime.utc(2026, 1, 1));

        await syncService.processQueue();

        expect(
          callOrder,
          equals(['house', 'space', 'luggage', 'item', 'trip']),
        );
      },
    );
  });

  group('SyncService - fullPull tombstone propagation', () {
    Map<String, dynamic> houseJson(
      String id, {
      required DateTime updatedAt,
      DateTime? createdAt,
      bool isDeleted = false,
      String name = 'House',
    }) {
      return {
        'id': id,
        'user_id': null,
        'name': name,
        'description': null,
        'location_place_id': null,
        'location_display_name': null,
        'location_name': null,
        'location_city': null,
        'location_state': null,
        'location_country': null,
        'location_type': null,
        'location_lat': null,
        'location_lon': null,
        'icon_name': 'home',
        'is_primary': false,
        'created_at': (createdAt ?? updatedAt).toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'is_deleted': isDeleted,
      };
    }

    Map<String, dynamic> itemJson(
      String id,
      String houseId, {
      required DateTime updatedAt,
      DateTime? createdAt,
      bool isDeleted = false,
      String? spaceId,
      String? aiMetadata,
    }) {
      return {
        'id': id,
        'user_id': null,
        'house_id': houseId,
        'name': 'Item',
        'category': 'varie',
        'description': null,
        'quantity': null,
        'space_id': spaceId,
        'created_at': (createdAt ?? updatedAt).toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'is_deleted': isDeleted,
        'ai_metadata': aiMetadata,
      };
    }

    Map<String, dynamic> tripJson(
      String id, {
      required DateTime updatedAt,
      DateTime? createdAt,
      bool isDeleted = false,
    }) {
      return {
        'id': id,
        'user_id': null,
        'name': 'Trip',
        'description': null,
        'departure_date_time': null,
        'return_date_time': null,
        'destination_house_id': null,
        'location_place_id': null,
        'location_display_name': null,
        'location_name': null,
        'location_city': null,
        'location_state': null,
        'location_country': null,
        'location_type': null,
        'location_lat': null,
        'location_lon': null,
        'is_saved': false,
        'created_at': (createdAt ?? updatedAt).toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'is_deleted': isDeleted,
      };
    }

    void stubFetchAll({
      List<Map<String, dynamic>> houses = const [],
      List<Map<String, dynamic>> spaces = const [],
      List<Map<String, dynamic>> luggages = const [],
      List<Map<String, dynamic>> items = const [],
      List<Map<String, dynamic>> trips = const [],
    }) {
      when(
        () => mockRemote.fetchAllHousesByUserId(any()),
      ).thenAnswer((_) async => houses);
      when(
        () => mockRemote.fetchAllSpacesByUserId(any()),
      ).thenAnswer((_) async => spaces);
      when(
        () => mockRemote.fetchAllLuggagesByUserId(any()),
      ).thenAnswer((_) async => luggages);
      when(
        () => mockRemote.fetchAllItemsByUserId(any()),
      ).thenAnswer((_) async => items);
      when(
        () => mockRemote.fetchAllTripsByUserId(any()),
      ).thenAnswer((_) async => trips);
    }

    test('obsolete pull cannot apply late remote rows', () async {
      final fetch = Completer<List<Map<String, dynamic>>>();
      when(
        () => mockRemote.fetchAllHousesByUserId('user-A'),
      ).thenAnswer((_) => fetch.future);
      when(
        () => mockRemote.fetchAllSpacesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllLuggagesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllItemsByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllTripsByUserId(any()),
      ).thenAnswer((_) async => []);
      final barrier = SyncLocalWriteBarrier()..beginSwitch(1);
      barrier.activate(barrier.createContext(1, 'user-A'));
      syncService.bindSessionBarrier(barrier);

      final pull = syncService.fullPull('user-A');
      await Future<void>.delayed(Duration.zero);
      barrier.beginSwitch(2);
      fetch.complete([
        houseJson('late-house', updatedAt: DateTime.utc(2026, 11, 10)),
      ]);

      await expectLater(pull, throwsA(isA<SyncSessionInvalid>()));
      expect(await database.housesDao.findHouseById('late-house'), isNull);
    });

    test(
      'late legacy call cannot bypass a subsequently bound barrier',
      () async {
        final fetch = Completer<List<Map<String, dynamic>>>();
        when(
          () => mockRemote.fetchAllHousesByUserId('user-A'),
        ).thenAnswer((_) => fetch.future);
        when(
          () => mockRemote.fetchAllSpacesByUserId(any()),
        ).thenAnswer((_) async => []);
        when(
          () => mockRemote.fetchAllLuggagesByUserId(any()),
        ).thenAnswer((_) async => []);
        when(
          () => mockRemote.fetchAllItemsByUserId(any()),
        ).thenAnswer((_) async => []);
        when(
          () => mockRemote.fetchAllTripsByUserId(any()),
        ).thenAnswer((_) async => []);

        final pull = syncService.fullPull('user-A');
        await Future<void>.delayed(Duration.zero);
        final barrier = SyncLocalWriteBarrier()..beginSwitch(1);
        barrier.activate(barrier.createContext(1, 'user-A'));
        syncService.bindSessionBarrier(barrier);
        fetch.complete([
          houseJson('late-legacy-house', updatedAt: DateTime.utc(2026, 11, 10)),
        ]);

        await expectLater(pull, throwsA(isA<SyncSessionInvalid>()));
        expect(
          await database.housesDao.findHouseById('late-legacy-house'),
          isNull,
        );
      },
    );

    test('old barrier cannot write through a new same-user owner', () async {
      final fetch = Completer<List<Map<String, dynamic>>>();
      when(
        () => mockRemote.fetchAllHousesByUserId('user-A'),
      ).thenAnswer((_) => fetch.future);
      when(
        () => mockRemote.fetchAllSpacesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllLuggagesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllItemsByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllTripsByUserId(any()),
      ).thenAnswer((_) async => []);
      final oldBarrier = SyncLocalWriteBarrier()..beginSwitch(1);
      oldBarrier.activate(oldBarrier.createContext(1, 'user-A'));
      syncService.bindSessionBarrier(oldBarrier);

      final pull = syncService.fullPull('user-A');
      await Future<void>.delayed(Duration.zero);
      final newBarrier = SyncLocalWriteBarrier()..beginSwitch(1);
      newBarrier.activate(newBarrier.createContext(1, 'user-A'));
      syncService.bindSessionBarrier(newBarrier);
      fetch.complete([
        houseJson('stale-owner-house', updatedAt: DateTime.utc(2026, 11, 10)),
      ]);

      await expectLater(pull, throwsA(isA<SyncSessionInvalid>()));
      expect(
        await database.housesDao.findHouseById('stale-owner-house'),
        isNull,
      );
    });

    test('soft-deletes local house when remote returns a tombstone', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();
      final t2 = DateTime(2026, 5, 1, 14, 0).toUtc();

      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-1',
          name: 'House 1',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );

      stubFetchAll(
        houses: [
          houseJson('h-1', updatedAt: t2, createdAt: t1, isDeleted: true),
        ],
      );

      await syncService.fullPull('user-1');

      final house = await database.housesDao.findHouseById('h-1');
      expect(house, isNotNull);
      expect(house!.isDeleted, isTrue);
    });

    test('soft-deletes local item when remote returns a tombstone', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();
      final t2 = DateTime(2026, 5, 1, 14, 0).toUtc();

      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-parent',
          name: 'House',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );
      await database.itemsDao.insertItem(
        ItemsCompanion.insert(
          id: 'i-1',
          houseId: 'h-parent',
          name: 'Item',
          category: ItemCategory.varie,
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );

      stubFetchAll(
        items: [
          itemJson(
            'i-1',
            'h-parent',
            updatedAt: t2,
            createdAt: t1,
            isDeleted: true,
          ),
        ],
      );

      await syncService.fullPull('user-1');

      final item = await database.itemsDao.findItemById('i-1');
      expect(item, isNotNull);
      expect(item!.isDeleted, isTrue);
    });

    test('soft-deletes local trip when remote returns a tombstone', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();
      final t2 = DateTime(2026, 5, 1, 14, 0).toUtc();

      await database.tripsDao.insertTrip(
        TripsCompanion.insert(
          id: 't-1',
          name: 'Trip',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );

      stubFetchAll(
        trips: [tripJson('t-1', updatedAt: t2, createdAt: t1, isDeleted: true)],
      );

      await syncService.fullPull('user-1');

      final trip = await database.tripsDao.findTripById('t-1');
      expect(trip, isNotNull);
      expect(trip!.isDeleted, isTrue);
    });

    test('skips remote tombstone when no local record exists', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

      stubFetchAll(
        houses: [houseJson('h-unknown', updatedAt: t1, isDeleted: true)],
      );

      await syncService.fullPull('user-1');

      final house = await database.housesDao.findHouseById('h-unknown');
      expect(house, isNull);
    });

    test(
      'keeps local alive when local is newer than remote tombstone',
      () async {
        final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();
        final t2 = DateTime(2026, 5, 1, 14, 0).toUtc();

        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'h-1',
            name: 'House 1',
            createdAt: t1,
            updatedAt: t2,
            syncStatus: const Value(SyncStatus.pendingUpdate),
          ),
        );

        stubFetchAll(
          houses: [houseJson('h-1', updatedAt: t1, isDeleted: true)],
        );

        await syncService.fullPull('user-1');

        final house = await database.housesDao.findHouseById('h-1');
        expect(house, isNotNull);
        expect(house!.isDeleted, isFalse);
      },
    );

    test('saves item with null spaceId when remote space_id is unknown', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

      // Local: parent house, no spaces (mirror del bug: spaces non sincronizzati).
      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-parent',
          name: 'House',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );

      stubFetchAll(
        items: [
          itemJson('i-1', 'h-parent', updatedAt: t1, spaceId: 'unknown-space'),
        ],
      );

      await syncService.fullPull('user-1');

      final item = await database.itemsDao.findItemById('i-1');
      expect(
        item,
        isNotNull,
        reason:
            'item must land in the general pool, not silently disappear on restore',
      );
      expect(item!.spaceId, isNull);
    });

    test('preserves spaceId when remote space_id exists locally', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-parent',
          name: 'House',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );
      await database.spacesDao.insertSpace(
        SpacesCompanion.insert(
          id: 'space-1',
          houseId: 'h-parent',
          name: 'Armadio',
          createdAt: t1,
          updatedAt: t1,
        ),
      );

      stubFetchAll(
        items: [itemJson('i-1', 'h-parent', updatedAt: t1, spaceId: 'space-1')],
      );

      await syncService.fullPull('user-1');

      final item = await database.itemsDao.findItemById('i-1');
      expect(item, isNotNull);
      expect(item!.spaceId, equals('space-1'));
    });

    test('fullPull preserves ai_metadata when remote includes it', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-parent',
          name: 'House',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );

      const expectedMetadata = '{"clothingType":"shirt","color":"blue"}';
      stubFetchAll(
        items: [
          itemJson(
            'i-1',
            'h-parent',
            updatedAt: t1,
            aiMetadata: expectedMetadata,
          ),
        ],
      );

      await syncService.fullPull('user-1');

      final item = await database.itemsDao.findItemById('i-1');
      expect(item, isNotNull);
      expect(
        item!.aiMetadata,
        equals(expectedMetadata),
        reason:
            'fullPull must carry over ai_metadata so AI-imported items keep '
            'their attribution after a restore',
      );
    });

    test(
      'updates local item with null spaceId when remote points to unknown space',
      () async {
        final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();
        final t2 = DateTime(2026, 5, 1, 14, 0).toUtc();

        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'h-parent',
            name: 'House',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        // Local has a space, and the item starts assigned to it.
        await database.spacesDao.insertSpace(
          SpacesCompanion.insert(
            id: 'space-local',
            houseId: 'h-parent',
            name: 'Armadio',
            createdAt: t1,
            updatedAt: t1,
          ),
        );
        await database.itemsDao.insertItem(
          ItemsCompanion.insert(
            id: 'i-1',
            houseId: 'h-parent',
            name: 'Item',
            category: ItemCategory.varie,
            createdAt: t1,
            updatedAt: t1,
            spaceId: const Value('space-local'),
            syncStatus: const Value(SyncStatus.synced),
          ),
        );

        // Remote update is newer and points to a space we don't know locally.
        stubFetchAll(
          items: [
            itemJson(
              'i-1',
              'h-parent',
              updatedAt: t2,
              spaceId: 'unknown-space',
            ),
          ],
        );

        await syncService.fullPull('user-1');

        final item = await database.itemsDao.findItemById('i-1');
        expect(item, isNotNull);
        expect(
          item!.spaceId,
          isNull,
          reason:
              'unknown remote space must land the item in the general pool, not block the update entirely',
        );
        // Sanity: the update went through (updatedAt reflects remote ts).
        expect(item.updatedAt.toUtc(), equals(t2));
      },
    );

    test('delete-wins: fullPull non risuscita una house locale soft-deleted '
        'anche se il remoto vivo è più recente', () async {
      await insertHouse('h-dw');
      await database.housesDao.deleteHouse(
        'h-dw',
      ); // soft-delete → pendingUpdate

      // Remoto VIVO con updated_at nel futuro (batte qualsiasi timestamp locale).
      final remoteNewer = DateTime.now().toUtc().add(const Duration(hours: 1));
      stubFetchAll(houses: [houseJson('h-dw', updatedAt: remoteNewer)]);

      await syncService.fullPull('user-1');

      final local = await database.housesDao.findHouseById('h-dw');
      expect(
        local!.isDeleted,
        isTrue,
        reason: 'delete-wins: il tombstone locale non va sovrascritto',
      );
      expect(
        local.syncStatus,
        isNot(equals(SyncStatus.synced)),
        reason: 'la cancellazione deve restare in coda per il push',
      );
    });

    test(
      'delete-wins: fullPull non risuscita un item locale soft-deleted',
      () async {
        await insertHouse('h-dw2');
        await insertItem('i-dw', 'h-dw2');
        await database.itemsDao.deleteItem(
          'i-dw',
        ); // soft-delete → pendingUpdate

        final remoteNewer = DateTime.now().toUtc().add(
          const Duration(hours: 1),
        );
        stubFetchAll(
          houses: [houseJson('h-dw2', updatedAt: DateTime(2026, 5, 1).toUtc())],
          items: [itemJson('i-dw', 'h-dw2', updatedAt: remoteNewer)],
        );

        await syncService.fullPull('user-1');

        final local = await database.itemsDao.findItemById('i-dw');
        expect(local!.isDeleted, isTrue);
        expect(local.syncStatus, isNot(equals(SyncStatus.synced)));
      },
    );

    test('un record house malformato non abortisce il fullPull', () async {
      final good = houseJson('h-good', updatedAt: DateTime(2026, 5, 1).toUtc());
      final bad = houseJson('h-bad', updatedAt: DateTime(2026, 5, 1).toUtc());
      bad['updated_at'] = 'not-a-date'; // parse failure

      // Il record corrotto arriva PRIMA di quello valido.
      stubFetchAll(houses: [bad, good]);

      await syncService.fullPull('user-1'); // non deve lanciare

      final goodLocal = await database.housesDao.findHouseById('h-good');
      expect(
        goodLocal,
        isNotNull,
        reason:
            'il record valido deve essere inserito nonostante il precedente corrotto',
      );

      verify(
        () => mockMonitoring.captureException(
          any(),
          stackTrace: any(named: 'stackTrace'),
          tags: any(named: 'tags'),
        ),
      ).called(greaterThanOrEqualTo(1));
    });

    test(
      'viaggio con casa di arrivo assente in locale: si aggiorna senza casa',
      () async {
        final t0 = DateTime.utc(2026, 10, 28, 19);
        await insertTrip('t-leuca', updatedAt: t0);
        final remote = tripJson(
          't-leuca',
          updatedAt: t0.add(const Duration(minutes: 5)),
        )..['destination_house_id'] = 'h-purgata';
        stubFetchAll(trips: [remote]);

        await syncService.fullPull('user-1');

        final local = await database.tripsDao.findTripById('t-leuca');
        expect(local!.name, 'Trip');
        expect(local.destinationHouseId, isNull);
        verifyNever(
          () => mockMonitoring.captureException(
            any(),
            stackTrace: any(named: 'stackTrace'),
            tags: any(named: 'tags'),
          ),
        );
      },
    );

    test(
      'viaggio nuovo con casa di arrivo assente: entra senza casa',
      () async {
        final remote = tripJson(
          't-nuovo',
          updatedAt: DateTime.utc(2026, 10, 28),
        )..['destination_house_id'] = 'h-purgata';
        stubFetchAll(trips: [remote]);

        await syncService.fullPull('user-1');

        final local = await database.tripsDao.findTripById('t-nuovo');
        expect(local, isNotNull);
        expect(local!.destinationHouseId, isNull);
      },
    );

    test('un secondo pull senza novità non riscrive niente', () async {
      // Il server salva i microsecondi, il telefono i secondi.
      final ts = DateTime.utc(2026, 11, 16, 13, 53, 34, 176, 507);
      stubFetchAll(
        houses: [houseJson('h-1', updatedAt: ts)],
        items: [itemJson('i-1', 'h-1', updatedAt: ts)],
        trips: [tripJson('t-1', updatedAt: ts)],
      );

      await syncService.fullPull('user-1');
      clearInteractions(mockMonitoring);
      await syncService.fullPull('user-1');

      final message =
          verify(
                () => mockMonitoring.logBreadcrumb(
                  captureAny(that: startsWith('fullPull:')),
                  category: any(named: 'category'),
                  data: any(named: 'data'),
                ),
              ).captured.single
              as String;
      expect(message, 'fullPull: 0 inseriti, 0 aggiornati, 3 invariati');
    });
  });

  group('SyncService - trip items checklist sync', () {
    Map<String, dynamic> tripItemPayload(
      String id, {
      String name = 'Item',
      String category = 'vestiti',
      int quantity = 1,
      String originHouseId = '',
      bool isChecked = false,
    }) {
      return {
        'id': id,
        'name': name,
        'category': category,
        'quantity': quantity,
        'origin_house_id': originHouseId,
        'is_checked': isChecked,
      };
    }

    Map<String, dynamic> tripJsonWithItems(
      String id, {
      required DateTime updatedAt,
      DateTime? createdAt,
      List<Map<String, dynamic>>? items,
    }) {
      return {
        'id': id,
        'user_id': null,
        'name': 'Trip',
        'description': null,
        'departure_date_time': null,
        'return_date_time': null,
        'destination_house_id': null,
        'location_place_id': null,
        'location_display_name': null,
        'location_name': null,
        'location_city': null,
        'location_state': null,
        'location_country': null,
        'location_type': null,
        'location_lat': null,
        'location_lon': null,
        'is_saved': false,
        'created_at': (createdAt ?? updatedAt).toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'is_deleted': false,
        if (items != null) 'items': items,
      };
    }

    void stubEmptyFetches() {
      when(
        () => mockRemote.fetchAllHousesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllSpacesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllLuggagesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllItemsByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllTripsByUserId(any()),
      ).thenAnswer((_) async => []);
    }

    test('fullPull restores trip items from remote payload', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

      stubEmptyFetches();
      when(() => mockRemote.fetchAllTripsByUserId('user-1')).thenAnswer(
        (_) async => [
          tripJsonWithItems(
            't-1',
            updatedAt: t1,
            items: [
              tripItemPayload('ti-1', name: 'T-shirt', isChecked: true),
              tripItemPayload('ti-2', name: 'Pants', quantity: 2),
            ],
          ),
        ],
      );

      await syncService.fullPull('user-1');

      final entries = await database.tripsDao.getTripItemsByTripId('t-1');
      expect(entries, hasLength(2));
      final tshirt = entries.firstWhere((e) => e.id == 'ti-1');
      expect(tshirt.name, equals('T-shirt'));
      expect(tshirt.isChecked, isTrue);
      final pants = entries.firstWhere((e) => e.id == 'ti-2');
      expect(pants.name, equals('Pants'));
      expect(pants.quantity, equals(2));
      expect(pants.isChecked, isFalse);
    });

    test(
      'fullPull replaces local trip items when remote update arrives',
      () async {
        final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();
        final t2 = DateTime(2026, 5, 1, 14, 0).toUtc();

        // Local trip already has an item (snapshot of an earlier session).
        await database.tripsDao.insertTrip(
          TripsCompanion.insert(
            id: 't-1',
            name: 'Trip',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        await database.tripsDao.insertTripItem(
          TripItemEntriesCompanion.insert(
            id: 'ti-old',
            tripId: 't-1',
            name: 'Old Item',
            category: ItemCategory.vestiti,
          ),
        );

        // Remote update brings a completely different set of items.
        stubEmptyFetches();
        when(() => mockRemote.fetchAllTripsByUserId('user-1')).thenAnswer(
          (_) async => [
            tripJsonWithItems(
              't-1',
              updatedAt: t2,
              items: [
                tripItemPayload('ti-new-1', name: 'New A', isChecked: true),
                tripItemPayload('ti-new-2', name: 'New B'),
              ],
            ),
          ],
        );

        await syncService.fullPull('user-1');

        final entries = await database.tripsDao.getTripItemsByTripId('t-1');
        final ids = entries.map((e) => e.id).toSet();
        expect(
          ids,
          equals({'ti-new-1', 'ti-new-2'}),
          reason: 'old local snapshot must be replaced by the remote items',
        );
        expect(entries.firstWhere((e) => e.id == 'ti-new-1').isChecked, isTrue);
      },
    );

    test(
      'processQueue serializes trip items into the pushed payload',
      () async {
        final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

        await database.tripsDao.insertTrip(
          TripsCompanion.insert(
            id: 'trip-push',
            name: 'Trip',
            createdAt: t1,
            updatedAt: t1,
          ),
        );
        await database.tripsDao.insertTripItem(
          TripItemEntriesCompanion.insert(
            id: 'ti-a',
            tripId: 'trip-push',
            name: 'Item A',
            category: ItemCategory.vestiti,
            quantity: const Value(2),
            isChecked: const Value(true),
          ),
        );
        await database.tripsDao.insertTripItem(
          TripItemEntriesCompanion.insert(
            id: 'ti-b',
            tripId: 'trip-push',
            name: 'Item B',
            category: ItemCategory.elettronica,
            originHouseId: const Value('h-origin'),
          ),
        );

        Map<String, dynamic>? capturedData;
        when(
          () => mockRemote.fetchTripById(
            'trip-push',
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => null);
        when(
          () => mockRemote.upsertTrip(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((invocation) async {
          capturedData =
              invocation.positionalArguments[0] as Map<String, dynamic>;
          return DateTime.utc(2026, 1, 1);
        });

        await syncService.processQueue();

        expect(capturedData, isNotNull, reason: 'upsertTrip must be called');
        final items = capturedData!['items'] as List<dynamic>?;
        expect(
          items,
          isNotNull,
          reason: 'trip payload must include items array',
        );
        expect(items, hasLength(2));
        final byId = <String, Map<dynamic, dynamic>>{
          for (final m in items!) (m as Map)['id'] as String: m,
        };
        expect(byId['ti-a']!['name'], equals('Item A'));
        expect(byId['ti-a']!['is_checked'], isTrue);
        expect(byId['ti-a']!['quantity'], equals(2));
        expect(byId['ti-a']!['category'], equals('vestiti'));
        expect(byId['ti-b']!['origin_house_id'], equals('h-origin'));
        expect(byId['ti-b']!['is_checked'], isFalse);
      },
    );
  });

  group('SyncService - AI packing sul pull', () {
    Map<String, dynamic> viaggioRemoto(
      DateTime updatedAt, {
      Map<String, dynamic>? setup,
      Map<String, dynamic>? result,
    }) {
      return {
        'id': 't-ai',
        'user_id': null,
        'name': 'Remote name',
        'description': null,
        'departure_date_time': null,
        'return_date_time': null,
        'destination_house_id': null,
        'location_place_id': null,
        'location_display_name': null,
        'location_name': null,
        'location_city': null,
        'location_state': null,
        'location_country': null,
        'location_type': null,
        'location_lat': null,
        'location_lon': null,
        'is_saved': false,
        'created_at': updatedAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'is_deleted': false,
        'ai_packing_setup': ?setup,
        'ai_packing_result': ?result,
      };
    }

    void stubViaggi(List<Map<String, dynamic>> trips) {
      when(
        () => mockRemote.fetchAllHousesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllSpacesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllLuggagesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllItemsByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllTripsByUserId(any()),
      ).thenAnswer((_) async => trips);
    }

    test(
      'viaggio modificato offline: riceve il setup e il risultato AI remoti senza toccare il resto',
      () async {
        final remoto = DateTime(2026, 5, 1, 8, 0).toUtc();
        final locale = DateTime(2026, 5, 1, 14, 0).toUtc();
        await database.tripsDao.insertTrip(
          TripsCompanion.insert(
            id: 't-ai',
            name: 'Nome locale',
            createdAt: remoto,
            updatedAt: locale,
            syncStatus: const Value(SyncStatus.pendingUpdate),
          ),
        );
        stubViaggi([
          viaggioRemoto(
            remoto,
            setup: {'giorni': 3},
            result: {'valigia': 'ok'},
          ),
        ]);

        await syncService.fullPull('user-1');

        final trip = await database.tripsDao.findTripById('t-ai');
        expect(trip!.aiPackingSetup, isNotNull);
        expect(trip.aiPackingSetup, contains('"giorni":3'));
        expect(trip.aiPackingResult, contains('"valigia":"ok"'));
        // Nessun'altra colonna: nome, data di modifica e stato di sync restano.
        expect(trip.name, equals('Nome locale'));
        expect(trip.updatedAt.toUtc(), equals(locale));
        expect(trip.syncStatus, equals(SyncStatus.pendingUpdate));
      },
    );

    test('non sovrascrive un risultato AI gia presente in locale', () async {
      final remoto = DateTime(2026, 5, 1, 8, 0).toUtc();
      final locale = DateTime(2026, 5, 1, 14, 0).toUtc();
      await database.tripsDao.insertTrip(
        TripsCompanion.insert(
          id: 't-ai',
          name: 'Nome locale',
          createdAt: remoto,
          updatedAt: locale,
          aiPackingResult: const Value('{"locale":true}'),
          syncStatus: const Value(SyncStatus.synced),
        ),
      );
      stubViaggi([
        viaggioRemoto(remoto, setup: {'giorni': 3}, result: {'remoto': true}),
      ]);

      await syncService.fullPull('user-1');

      final trip = await database.tripsDao.findTripById('t-ai');
      expect(trip!.aiPackingResult, equals('{"locale":true}'));
      // Il setup mancava in locale: quello sì arriva.
      expect(trip.aiPackingSetup, contains('"giorni":3'));
    });
  });

  group('SyncService - account lifecycle', () {
    test(
      'wipeAllUserData clears all local entities (houses → trip entries)',
      () async {
        final now = DateTime.now();
        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'h-wipe',
            name: 'House',
            createdAt: now,
            updatedAt: now,
          ),
        );
        await database.spacesDao.insertSpace(
          SpacesCompanion.insert(
            id: 's-wipe',
            houseId: 'h-wipe',
            name: 'Armadio',
            createdAt: now,
            updatedAt: now,
          ),
        );
        await database.luggagesDao.insertLuggage(
          LuggagesCompanion.insert(
            id: 'l-wipe',
            houseId: Value('h-wipe'),
            name: 'Zaino',
            sizeType: LuggageSize.cabinBaggage,
            createdAt: now,
            updatedAt: now,
          ),
        );
        await database.itemsDao.insertItem(
          ItemsCompanion.insert(
            id: 'i-wipe',
            houseId: 'h-wipe',
            name: 'Item',
            category: ItemCategory.varie,
            createdAt: now,
            updatedAt: now,
          ),
        );
        await database.tripsDao.insertTrip(
          TripsCompanion.insert(
            id: 't-wipe',
            name: 'Trip',
            createdAt: now,
            updatedAt: now,
          ),
        );

        await database.suitcaseEditsDao.enqueue([
          SuitcaseEdit(
            id: 'e-wipe',
            tripId: 't-wipe',
            itemKey: 'k',
            userId: 'u1',
            at: now,
            action: SuitcaseEditAction.removed,
            origin: SuitcaseEditOrigin.proposal,
            analysisAllowed: true,
          ),
        ]);

        await syncService.wipeAllUserData();

        expect(await database.suitcaseEditsDao.pending(), isEmpty);
        expect(await database.select(database.houses).get(), isEmpty);
        expect(await database.select(database.spaces).get(), isEmpty);
        expect(await database.select(database.luggages).get(), isEmpty);
        expect(await database.select(database.items).get(), isEmpty);
        expect(await database.select(database.trips).get(), isEmpty);
        expect(
          await database.select(database.tripItemEntries).get(),
          isEmpty,
          reason: 'cascade must purge snapshots too',
        );
      },
    );

    test(
      'countPendingChanges sums pending records across all entities',
      () async {
        final now = DateTime.now();
        // 1 house pendingCreate (default)
        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'h-pending',
            name: 'House',
            createdAt: now,
            updatedAt: now,
          ),
        );
        // 1 trip pendingCreate (default)
        await database.tripsDao.insertTrip(
          TripsCompanion.insert(
            id: 't-pending',
            name: 'Trip',
            createdAt: now,
            updatedAt: now,
          ),
        );
        // 1 item synced → NOT pending
        await database.itemsDao.insertItem(
          ItemsCompanion.insert(
            id: 'i-synced',
            houseId: 'h-pending',
            name: 'Item',
            category: ItemCategory.varie,
            createdAt: now,
            updatedAt: now,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );

        final count = await syncService.countPendingChanges();
        expect(
          count,
          equals(2),
          reason:
              'should count house + trip (pendingCreate), not the synced item',
        );
      },
    );
  });

  group('SyncService - spaces sync', () {
    Map<String, dynamic> spaceJson(
      String id,
      String houseId, {
      required DateTime updatedAt,
      DateTime? createdAt,
      bool isDeleted = false,
      String name = 'Armadio',
      String? iconName,
    }) {
      return {
        'id': id,
        'user_id': null,
        'house_id': houseId,
        'name': name,
        'icon_name': iconName,
        'created_at': (createdAt ?? updatedAt).toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'is_deleted': isDeleted,
      };
    }

    void stubEmptyFetches() {
      when(
        () => mockRemote.fetchAllHousesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllSpacesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllLuggagesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllItemsByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllTripsByUserId(any()),
      ).thenAnswer((_) async => []);
    }

    test('processQueue pushes a pending space', () async {
      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-parent',
          name: 'House',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          syncStatus: const Value(SyncStatus.synced),
        ),
      );
      await database.spacesDao.insertSpace(
        SpacesCompanion.insert(
          id: 's-push',
          houseId: 'h-parent',
          name: 'Armadio Camera',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );

      Map<String, dynamic>? capturedData;
      when(
        () => mockRemote.fetchSpaceById(
          's-push',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => null);
      when(
        () => mockRemote.upsertSpace(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((invocation) async {
        capturedData =
            invocation.positionalArguments[0] as Map<String, dynamic>;
        return DateTime.utc(2026, 1, 1);
      });

      await syncService.processQueue();

      expect(capturedData, isNotNull, reason: 'upsertSpace must be called');
      expect(capturedData!['id'], equals('s-push'));
      expect(capturedData!['house_id'], equals('h-parent'));
      expect(capturedData!['name'], equals('Armadio Camera'));

      final localSpace = await database.spacesDao.getSpaceById('s-push');
      expect(localSpace, isNotNull);
    });

    test('fullPull restores a space from remote', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-parent',
          name: 'House',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );

      stubEmptyFetches();
      when(() => mockRemote.fetchAllSpacesByUserId('user-1')).thenAnswer(
        (_) async => [
          spaceJson(
            's-1',
            'h-parent',
            updatedAt: t1,
            name: 'Garage',
            iconName: 'garage',
          ),
        ],
      );

      await syncService.fullPull('user-1');

      final space = await database.spacesDao.getSpaceById('s-1');
      expect(space, isNotNull, reason: 'remote space must be inserted locally');
      expect(space!.name, equals('Garage'));
      expect(space.iconName, equals('garage'));
      expect(space.houseId, equals('h-parent'));
    });

    test(
      'fullPull soft-deletes local space when remote returns a tombstone',
      () async {
        final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();
        final t2 = DateTime(2026, 5, 1, 14, 0).toUtc();

        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'h-parent',
            name: 'House',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        await database.spacesDao.insertSpace(
          SpacesCompanion.insert(
            id: 's-1',
            houseId: 'h-parent',
            name: 'Armadio',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );

        stubEmptyFetches();
        when(() => mockRemote.fetchAllSpacesByUserId('user-1')).thenAnswer(
          (_) async => [
            spaceJson('s-1', 'h-parent', updatedAt: t2, isDeleted: true),
          ],
        );

        await syncService.fullPull('user-1');

        // Soft-deleted: invisible to getSpaceById but still present in DB.
        final visible = await database.spacesDao.getSpaceById('s-1');
        expect(visible, isNull);
        final all = await database.select(database.spaces).get();
        expect(all, hasLength(1));
        expect(all.first.isDeleted, isTrue);
      },
    );
  });

  group('SyncService - luggages sync', () {
    Map<String, dynamic> luggageJson(
      String id,
      String houseId, {
      required DateTime updatedAt,
      DateTime? createdAt,
      bool isDeleted = false,
      String name = 'Zaino',
      String sizeType = 'cabinBaggage',
      int? volumeLiters,
    }) {
      return {
        'id': id,
        'user_id': null,
        'house_id': houseId,
        'name': name,
        'size_type': sizeType,
        'volume_liters': volumeLiters,
        'created_at': (createdAt ?? updatedAt).toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'is_deleted': isDeleted,
      };
    }

    void stubEmptyFetches() {
      when(
        () => mockRemote.fetchAllHousesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllSpacesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllLuggagesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllItemsByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllTripsByUserId(any()),
      ).thenAnswer((_) async => []);
    }

    test('processQueue pushes a pending luggage', () async {
      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-parent',
          name: 'House',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          syncStatus: const Value(SyncStatus.synced),
        ),
      );
      await database.luggagesDao.insertLuggage(
        LuggagesCompanion.insert(
          id: 'l-push',
          houseId: Value('h-parent'),
          name: 'Valigia Grande',
          sizeType: LuggageSize.holdBaggage,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );

      Map<String, dynamic>? capturedData;
      when(
        () => mockRemote.fetchLuggageById(
          'l-push',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => null);
      when(
        () => mockRemote.upsertLuggage(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((invocation) async {
        capturedData =
            invocation.positionalArguments[0] as Map<String, dynamic>;
        return DateTime.utc(2026, 1, 1);
      });

      await syncService.processQueue();

      expect(capturedData, isNotNull, reason: 'upsertLuggage must be called');
      expect(capturedData!['id'], equals('l-push'));
      expect(capturedData!['house_id'], equals('h-parent'));
      expect(capturedData!['name'], equals('Valigia Grande'));
      expect(capturedData!['size_type'], equals('holdBaggage'));
    });

    test('processQueue pushes a luggage without a house', () async {
      await database.luggagesDao.insertLuggage(
        LuggagesCompanion.insert(
          id: 'l-push',
          name: 'Valigia Grande',
          sizeType: LuggageSize.holdBaggage,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );

      Map<String, dynamic>? capturedData;
      when(
        () => mockRemote.fetchLuggageById(
          'l-push',
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async => null);
      when(
        () => mockRemote.upsertLuggage(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((invocation) async {
        capturedData =
            invocation.positionalArguments[0] as Map<String, dynamic>;
        return DateTime.utc(2026, 1, 1);
      });

      await syncService.processQueue();

      expect(capturedData, isNotNull, reason: 'upsertLuggage must be called');
      expect(capturedData!['id'], equals('l-push'));
      expect(capturedData!.containsKey('house_id'), isTrue);
      expect(capturedData!['house_id'], isNull);
      expect(capturedData!['name'], equals('Valigia Grande'));
      expect(capturedData!['size_type'], equals('holdBaggage'));
    });

    test('fullPull restores a luggage from remote', () async {
      final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

      await database.housesDao.insertHouse(
        HousesCompanion.insert(
          id: 'h-parent',
          name: 'House',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );

      stubEmptyFetches();
      when(() => mockRemote.fetchAllLuggagesByUserId('user-1')).thenAnswer(
        (_) async => [
          luggageJson(
            'l-1',
            'h-parent',
            updatedAt: t1,
            name: 'Trolley',
            sizeType: 'holdBaggage',
            volumeLiters: 80,
          ),
        ],
      );

      await syncService.fullPull('user-1');

      final luggage = await database.luggagesDao.getLuggageById('l-1');
      expect(
        luggage,
        isNotNull,
        reason: 'remote luggage must be inserted locally',
      );
      expect(luggage!.name, equals('Trolley'));
      expect(luggage.sizeType, equals(LuggageSize.holdBaggage));
      expect(luggage.volumeLiters, equals(80));
    });

    test(
      'fullPull soft-deletes local luggage when remote returns a tombstone',
      () async {
        final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();
        final t2 = DateTime(2026, 5, 1, 14, 0).toUtc();

        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'h-parent',
            name: 'House',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        await database.luggagesDao.insertLuggage(
          LuggagesCompanion.insert(
            id: 'l-1',
            houseId: Value('h-parent'),
            name: 'Zaino',
            sizeType: LuggageSize.cabinBaggage,
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );

        stubEmptyFetches();
        when(() => mockRemote.fetchAllLuggagesByUserId('user-1')).thenAnswer(
          (_) async => [
            luggageJson('l-1', 'h-parent', updatedAt: t2, isDeleted: true),
          ],
        );

        await syncService.fullPull('user-1');

        final visible = await database.luggagesDao.getLuggageById('l-1');
        expect(visible, isNull);
        final all = await database.select(database.luggages).get();
        expect(all, hasLength(1));
        expect(all.first.isDeleted, isTrue);
      },
    );
  });

  group('SyncService - analytics sui fallimenti', () {
    test(
      'trackSyncFailed emesso quando il push di un record fallisce',
      () async {
        final mockAnalytics = MockCoreAnalyticsService();
        final serviceWithAnalytics = SyncService(
          housesDao: database.housesDao,
          itemsDao: database.itemsDao,
          spacesDao: database.spacesDao,
          luggagesDao: database.luggagesDao,
          kitsDao: database.kitsDao,
          kitItemsDao: database.kitItemsDao,
          tripsDao: database.tripsDao,
          suitcaseEditsDao: database.suitcaseEditsDao,
          remote: mockRemote,
          monitoring: mockMonitoring,
          tombstoneConfig: mockTombstoneConfig,
          analytics: mockAnalytics,
        );

        await insertHouse('h-fail');
        when(
          () => mockRemote.fetchHouseById(
            'h-fail',
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenThrow(Exception('network down'));

        await serviceWithAnalytics.processQueue();

        verify(
          () => mockAnalytics.trackSyncFailed(
            entity: 'house',
            errorType: any(named: 'errorType'),
          ),
        ).called(1);
      },
    );
  });

  group('SyncService - trip luggages sync', () {
    void stubEmptyFetches() {
      when(
        () => mockRemote.fetchAllHousesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllSpacesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllLuggagesByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllItemsByUserId(any()),
      ).thenAnswer((_) async => []);
      when(
        () => mockRemote.fetchAllTripsByUserId(any()),
      ).thenAnswer((_) async => []);
    }

    test(
      'processQueue serializes luggage_ids in the pushed trip payload',
      () async {
        // Setup: trip linked to one luggage via junction.
        await database.housesDao.insertHouse(
          HousesCompanion.insert(
            id: 'h-parent',
            name: 'House',
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        await database.luggagesDao.insertLuggage(
          LuggagesCompanion.insert(
            id: 'l-a',
            houseId: Value('h-parent'),
            name: 'Zaino',
            sizeType: LuggageSize.cabinBaggage,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        await database.tripsDao.insertTrip(
          TripsCompanion.insert(
            id: 'trip-push',
            name: 'Trip',
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ),
        );
        await database.luggagesDao.linkLuggageToTrip('trip-push', 'l-a');

        Map<String, dynamic>? capturedData;
        when(
          () => mockRemote.fetchTripById(
            'trip-push',
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((_) async => null);
        when(
          () => mockRemote.upsertTrip(
            any(),
            sentryTrace: any(named: 'sentryTrace'),
          ),
        ).thenAnswer((invocation) async {
          capturedData =
              invocation.positionalArguments[0] as Map<String, dynamic>;
          return DateTime.utc(2026, 1, 1);
        });

        await syncService.processQueue();

        expect(capturedData, isNotNull, reason: 'upsertTrip must be called');
        final luggageIds = capturedData!['luggage_ids'] as List<dynamic>?;
        expect(
          luggageIds,
          isNotNull,
          reason: 'trip payload must include luggage_ids',
        );
        expect(luggageIds, contains('l-a'));
      },
    );

    test(
      'fullPull restores global luggage and its trip link without any house',
      () async {
        final t1 = DateTime(2026, 5, 1, 8, 0).toUtc();

        stubEmptyFetches();
        when(() => mockRemote.fetchAllLuggagesByUserId('user-1')).thenAnswer(
          (_) async => [
            {
              'id': 'l-a',
              'user_id': 'user-1',
              'house_id': null,
              'name': 'Zaino',
              'size_type': 'cabinBaggage',
              'created_at': t1.toIso8601String(),
              'updated_at': t1.toIso8601String(),
              'is_deleted': false,
            },
          ],
        );
        when(() => mockRemote.fetchAllTripsByUserId('user-1')).thenAnswer(
          (_) async => [
            {
              'id': 't-1',
              'user_id': null,
              'name': 'Trip',
              'description': null,
              'departure_date_time': null,
              'return_date_time': null,
              'destination_house_id': null,
              'location_place_id': null,
              'location_display_name': null,
              'location_name': null,
              'location_city': null,
              'location_state': null,
              'location_country': null,
              'location_type': null,
              'location_lat': null,
              'location_lon': null,
              'is_saved': false,
              'created_at': t1.toIso8601String(),
              'updated_at': t1.toIso8601String(),
              'is_deleted': false,
              'luggage_ids': ['l-a'],
            },
          ],
        );

        await syncService.fullPull('user-1');

        // The junction should be populated and querying luggages by trip
        // should return the linked luggage.
        final luggagesForTrip = await database.luggagesDao.getLuggagesByTrip(
          't-1',
        );
        expect(luggagesForTrip, hasLength(1));
        expect(luggagesForTrip.first.id, equals('l-a'));
        expect(luggagesForTrip.first.houseId, isNull);
        expect(await database.housesDao.getAllHouses(), isEmpty);
      },
    );
  });

  group('SyncService.getUnsyncedBreakdown', () {
    test('returns empty list when nothing is pending', () async {
      final breakdown = await syncService.getUnsyncedBreakdown();
      expect(breakdown, isEmpty);
    });

    test(
      'groups pending records by entity type with count and reason',
      () async {
        await insertHouse('house-1');
        // A second house is pendingCreate by default (see insertHouse helper) —
        // insert one more record to exercise a count > 1 for one entity type.
        await insertHouse('house-2');

        // insertHouse leaves syncStatus at its default (pendingCreate) with no
        // lastSyncError yet (never attempted) — exercise the "unknown/generic"
        // reason path first.
        final breakdown = await syncService.getUnsyncedBreakdown();

        expect(breakdown.length, 1);
        expect(breakdown.single.entityLabelKey, 'houses.title');
        expect(breakdown.single.count, 2);
        expect(breakdown.single.reasonKey, 'profile.sync_reason_unknown');
      },
    );

    test('reflects a friendly reason once a sync attempt has failed', () async {
      await insertHouse('house-1');
      await database.housesDao.incrementSyncRetry(
        'house-1',
        'SocketException: Failed host lookup: api.supabase.co',
      );

      final breakdown = await syncService.getUnsyncedBreakdown();

      expect(breakdown.single.reasonKey, 'profile.sync_reason_network');
    });

    test(
      'includes records still inside their backoff window (matches what the tile counts)',
      () async {
        await insertHouse('house-1');
        await database.housesDao.incrementSyncRetry(
          'house-1',
          'SocketException: Failed host lookup: api.supabase.co',
        );
        // Do NOT clear nextSyncAttemptAt — it's still in the future backoff
        // window right now. The whole point of this test is confirming the
        // record is NOT silently hidden during that window.

        final breakdown = await syncService.getUnsyncedBreakdown();

        expect(breakdown.length, 1);
        expect(breakdown.single.entityLabelKey, 'houses.title');
        expect(breakdown.single.count, 1);
        expect(breakdown.single.reasonKey, 'profile.sync_reason_network');
      },
    );

    test(
      'includes records stuck past the retry limit (matches what the tile counts)',
      () async {
        await insertHouse('house-1');
        for (var i = 0; i < 6; i++) {
          await database.housesDao.incrementSyncRetry(
            'house-1',
            'PostgrestException(message: internal error, code: 500)',
          );
        }
        // retryCount is now 6, past the maxRetries=5 default that
        // getPendingSyncRecords applies — this record would be invisible to
        // the retry queue, but must still show up here.

        final breakdown = await syncService.getUnsyncedBreakdown();

        expect(breakdown.length, 1);
        expect(breakdown.single.count, 1);
        expect(breakdown.single.reasonKey, 'profile.sync_reason_server');
      },
    );

    test(
      'only includes entity types that actually have pending records',
      () async {
        await insertHouse('house-1');
        // No items/spaces/luggages/trips inserted — they must not appear.

        final breakdown = await syncService.getUnsyncedBreakdown();

        expect(breakdown.length, 1);
        expect(breakdown.single.entityLabelKey, 'houses.title');
      },
    );
  });

  group('SyncService - kit sync', () {
    final t1 = DateTime(2026, 11, 1, 8).toUtc();

    Map<String, dynamic> kitJson(
      String id, {
      DateTime? updatedAt,
      bool isDeleted = false,
      String name = 'Sci',
    }) => {
      'id': id,
      'user_id': null,
      'house_id': 'h-parent',
      'name': name,
      'activities': ['ski'],
      'transports': <String>[],
      'learned': {
        'yes': {'trekking': 2},
        'no': <String>[],
      },
      'created_at': t1.toIso8601String(),
      'updated_at': (updatedAt ?? t1).toIso8601String(),
      'is_deleted': isDeleted,
    };

    Map<String, dynamic> rowJson(
      String id,
      String kitId,
      String itemId, {
      int copies = 1,
    }) => {
      'id': id,
      'user_id': null,
      'kit_id': kitId,
      'item_id': itemId,
      'copies': copies,
      'created_at': t1.toIso8601String(),
      'updated_at': t1.toIso8601String(),
      'is_deleted': false,
    };

    void stubFetchAll({
      List<Map<String, dynamic>> kits = const [],
      List<Map<String, dynamic>> kitItems = const [],
    }) {
      for (final f in [
        () => mockRemote.fetchAllHousesByUserId(any()),
        () => mockRemote.fetchAllSpacesByUserId(any()),
        () => mockRemote.fetchAllLuggagesByUserId(any()),
        () => mockRemote.fetchAllItemsByUserId(any()),
        () => mockRemote.fetchAllTripsByUserId(any()),
      ]) {
        when(f).thenAnswer((_) async => <Map<String, dynamic>>[]);
      }
      when(
        () => mockRemote.fetchAllKitsByUserId(any()),
      ).thenAnswer((_) async => kits);
      when(
        () => mockRemote.fetchAllKitItemsByUserId(any()),
      ).thenAnswer((_) async => kitItems);
    }

    Future<void> seedHouseAndItem() async {
      await insertHouse('h-parent', updatedAt: t1);
      await insertItem('i-1', 'h-parent', updatedAt: t1);
    }

    test('fullPull inserisce un kit e le sue righe dopo gli oggetti', () async {
      await seedHouseAndItem();
      stubFetchAll(
        kits: [kitJson('k-1')],
        kitItems: [rowJson('r-1', 'k-1', 'i-1', copies: 2)],
      );

      await syncService.fullPull('user-1');

      final kit = await database.kitsDao.findKitById('k-1');
      expect(kit, isNotNull);
      expect(kit!.activities, '["ski"]');
      expect(kit.syncStatus, SyncStatus.synced);
      final row = await database.kitItemsDao.findKitItemById('r-1');
      expect(row!.copies, 2);
      expect(row.itemId, 'i-1');
    });

    test('fullPull salta una riga il cui oggetto o kit non esiste, senza '
        'errori in Sentry', () async {
      await seedHouseAndItem();
      stubFetchAll(
        kits: [kitJson('k-1')],
        kitItems: [
          rowJson('r-1', 'k-1', 'oggetto-assente'),
          rowJson('r-2', 'kit-assente', 'i-1'),
        ],
      );

      await syncService.fullPull('user-1');

      expect(await database.kitsDao.findKitById('k-1'), isNotNull);
      expect(await database.kitItemsDao.findKitItemById('r-1'), isNull);
      expect(await database.kitItemsDao.findKitItemById('r-2'), isNull);
      verifyNever(
        () => mockMonitoring.captureException(
          any<Object>(),
          stackTrace: any(named: 'stackTrace'),
          tags: any(named: 'tags'),
        ),
      );
    });

    test('fullPull: stessa coppia con un altro id, vince il remoto', () async {
      await seedHouseAndItem();
      await database.kitsDao.upsertKit(
        KitsCompanion.insert(
          id: 'k-1',
          houseId: 'h-parent',
          name: 'Sci',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );
      await database.kitsDao.upsertKitItem(
        KitItemsCompanion.insert(
          id: 'locale',
          kitId: 'k-1',
          itemId: 'i-1',
          createdAt: t1,
          updatedAt: t1,
        ),
      );
      stubFetchAll(
        kits: [kitJson('k-1')],
        kitItems: [rowJson('remota', 'k-1', 'i-1', copies: 3)],
      );

      await syncService.fullPull('user-1');

      expect(await database.kitItemsDao.findKitItemById('locale'), isNull);
      expect((await database.kitItemsDao.findKitItemById('remota'))!.copies, 3);
    });

    test(
      'fullPull: la coppia con un altro id non cancella modifiche non spedite',
      () async {
        await seedHouseAndItem();
        await database.kitsDao.upsertKit(
          KitsCompanion.insert(
            id: 'k-1',
            houseId: 'h-parent',
            name: 'Sci',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        final later = t1.add(const Duration(hours: 2));
        await database.kitsDao.upsertKitItem(
          KitItemsCompanion.insert(
            id: 'locale',
            kitId: 'k-1',
            itemId: 'i-1',
            copies: const Value(5),
            createdAt: t1,
            updatedAt: later,
          ),
        );
        stubFetchAll(
          kits: [kitJson('k-1')],
          kitItems: [rowJson('remota', 'k-1', 'i-1', copies: 3)],
        );

        await syncService.fullPull('user-1');

        // La riga locale è più recente e non ancora spedita: resta, e la
        // riga remota non viene inserita (violerebbe l'unicità).
        final local = await database.kitItemsDao.findKitItemById('locale');
        expect(local, isNotNull);
        expect(local!.copies, 5);
        expect(local.syncStatus, SyncStatus.pendingCreate);
        expect(await database.kitItemsDao.findKitItemById('remota'), isNull);
      },
    );

    test(
      'fullPull: la coppia locale non spedita ma più vecchia cede al remoto',
      () async {
        await seedHouseAndItem();
        await database.kitsDao.upsertKit(
          KitsCompanion.insert(
            id: 'k-1',
            houseId: 'h-parent',
            name: 'Sci',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        await database.kitsDao.upsertKitItem(
          KitItemsCompanion.insert(
            id: 'locale',
            kitId: 'k-1',
            itemId: 'i-1',
            createdAt: t1.subtract(const Duration(hours: 2)),
            updatedAt: t1.subtract(const Duration(hours: 1)),
          ),
        );
        stubFetchAll(
          kits: [kitJson('k-1')],
          kitItems: [rowJson('remota', 'k-1', 'i-1', copies: 3)],
        );

        await syncService.fullPull('user-1');

        expect(await database.kitItemsDao.findKitItemById('locale'), isNull);
        expect(
          (await database.kitItemsDao.findKitItemById('remota'))!.copies,
          3,
        );
      },
    );

    test(
      'fullPull: coppia cancellata qui e ricreata altrove con un altro id',
      () async {
        await seedHouseAndItem();
        await database.kitsDao.upsertKit(
          KitsCompanion.insert(
            id: 'k-1',
            houseId: 'h-parent',
            name: 'Sci',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        await database.kitsDao.upsertKitItem(
          KitItemsCompanion.insert(
            id: 'id1',
            kitId: 'k-1',
            itemId: 'i-1',
            createdAt: t1,
            updatedAt: t1,
            syncStatus: const Value(SyncStatus.synced),
          ),
        );
        await database.kitsDao.softDeleteKitItem('k-1', 'i-1');
        await database.kitItemsDao.markAsSynced(
          'id1',
          t1,
          localUpdatedAt: (await database.kitItemsDao.findKitItemById(
            'id1',
          ))!.updatedAt,
        );
        // Dopo il push dell'altro dispositivo (upsert su kit_id,item_id) la
        // riga del server ha l'id nuovo ed è viva.
        stubFetchAll(
          kits: [kitJson('k-1')],
          kitItems: [rowJson('id2', 'k-1', 'i-1', copies: 2)],
        );

        await syncService.fullPull('user-1');

        final rows = await database
            .customSelect('SELECT id FROM kit_items WHERE is_deleted = 0')
            .get();
        expect(rows.map((r) => r.read<String>('id')), ['id2']);
      },
    );

    test('fullPull: un tombstone remoto cancella il kit locale', () async {
      await seedHouseAndItem();
      await database.kitsDao.upsertKit(
        KitsCompanion.insert(
          id: 'k-1',
          houseId: 'h-parent',
          name: 'Sci',
          createdAt: t1,
          updatedAt: t1,
          syncStatus: const Value(SyncStatus.synced),
        ),
      );
      stubFetchAll(
        kits: [
          kitJson(
            'k-1',
            isDeleted: true,
            updatedAt: t1.add(const Duration(hours: 1)),
          ),
        ],
      );

      await syncService.fullPull('user-1');

      expect((await database.kitsDao.findKitById('k-1'))!.isDeleted, isTrue);
    });

    test('processQueue spinge un kit pending e poi le sue righe', () async {
      await seedHouseAndItem();
      await database.kitsDao.upsertKit(
        KitsCompanion.insert(
          id: 'k-push',
          houseId: 'h-parent',
          name: 'Mare',
          activities: const Value('["sea"]'),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      await database.kitsDao.upsertKitItem(
        KitItemsCompanion.insert(
          id: 'r-push',
          kitId: 'k-push',
          itemId: 'i-1',
          copies: const Value(2),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      await database.housesDao.markAsSynced('h-parent', t1, localUpdatedAt: t1);
      await database.itemsDao.markAsSynced('i-1', t1, localUpdatedAt: t1);

      final order = <String>[];
      Map<String, dynamic>? kitPayload;
      Map<String, dynamic>? rowPayload;
      when(
        () => mockRemote.fetchKitById(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async {
        order.add('kit');
        return null;
      });
      when(
        () =>
            mockRemote.upsertKit(any(), sentryTrace: any(named: 'sentryTrace')),
      ).thenAnswer((inv) async {
        kitPayload = inv.positionalArguments[0] as Map<String, dynamic>;
        return DateTime.utc(2026, 11, 3);
      });
      when(
        () => mockRemote.fetchKitItemById(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((_) async {
        order.add('kit_item');
        return null;
      });
      when(
        () => mockRemote.upsertKitItem(
          any(),
          sentryTrace: any(named: 'sentryTrace'),
        ),
      ).thenAnswer((inv) async {
        rowPayload = inv.positionalArguments[0] as Map<String, dynamic>;
        return DateTime.utc(2026, 11, 3);
      });

      await syncService.processQueue();

      expect(order, ['kit', 'kit_item']);
      expect(kitPayload!['activities'], ['sea']);
      expect(kitPayload!['house_id'], 'h-parent');
      expect(rowPayload!['copies'], 2);
      expect(rowPayload!['kit_id'], 'k-push');
      expect(
        (await database.kitsDao.findKitById('k-push'))!.syncStatus,
        SyncStatus.synced,
      );
    });

    test('wipeAllUserData svuota anche i kit', () async {
      await seedHouseAndItem();
      await database.kitsDao.upsertKit(
        KitsCompanion.insert(
          id: 'k-1',
          houseId: 'h-parent',
          name: 'Sci',
          createdAt: t1,
          updatedAt: t1,
        ),
      );
      await database.kitsDao.upsertKitItem(
        KitItemsCompanion.insert(
          id: 'r-1',
          kitId: 'k-1',
          itemId: 'i-1',
          createdAt: t1,
          updatedAt: t1,
        ),
      );

      await syncService.wipeAllUserData();

      expect(await database.select(database.kits).get(), isEmpty);
      expect(await database.select(database.kitItems).get(), isEmpty);
    });

    test('i kit non sincronizzati contano e compaiono nel dettaglio', () async {
      await seedHouseAndItem();
      await database.housesDao.markAsSynced('h-parent', t1, localUpdatedAt: t1);
      await database.itemsDao.markAsSynced('i-1', t1, localUpdatedAt: t1);
      await database.kitsDao.upsertKit(
        KitsCompanion.insert(
          id: 'k-1',
          houseId: 'h-parent',
          name: 'Sci',
          createdAt: t1,
          updatedAt: t1,
        ),
      );
      await database.kitsDao.upsertKitItem(
        KitItemsCompanion.insert(
          id: 'r-1',
          kitId: 'k-1',
          itemId: 'i-1',
          createdAt: t1,
          updatedAt: t1,
        ),
      );

      expect(await syncService.countAllUnsyncedChanges(), 2);
      expect(await syncService.countPendingChanges(), 2);
      final breakdown = await syncService.getUnsyncedBreakdown();
      expect(breakdown.map((b) => b.entityLabelKey), [
        'profile.sync_entity_kits',
        'profile.sync_entity_kit_items',
      ]);
    });
  });
  group('SyncService - modifiche alla valigia', () {
    SuitcaseEdit edit(String id, {int minute = 0}) => SuitcaseEdit(
      id: id,
      tripId: 't-1',
      itemKey: 'k-$id',
      userId: 'u1',
      at: DateTime.utc(2026, 11, 8, 10, minute),
      action: SuitcaseEditAction.removed,
      origin: SuitcaseEditOrigin.proposal,
      card: const {'category': 'abbigliamento'},
      analysisAllowed: true,
    );

    test(
      'tre eventi in coda: un solo insert con tre righe, coda vuota',
      () async {
        when(
          () => mockRemote.insertSuitcaseEdits(any()),
        ).thenAnswer((_) async {});
        await database.suitcaseEditsDao.enqueue([
          edit('e1'),
          edit('e2', minute: 1),
          edit('e3', minute: 2),
        ]);

        await syncService.processQueue();

        final rows =
            verify(
                  () => mockRemote.insertSuitcaseEdits(captureAny()),
                ).captured.single
                as List<Map<String, dynamic>>;
        expect(rows.map((r) => r['id']), ['e1', 'e2', 'e3']);
        expect(rows.first['azione'], 'tolto');
        expect(rows.first['origine'], 'proposta');
        expect(rows.first['analisi_consentita'], true);
        expect(rows.first['user_id'], 'u1');
        expect(rows.first['chiave_oggetto'], 'k-e1');
        expect(await database.suitcaseEditsDao.pending(), isEmpty);
      },
    );

    test(
      'insert che fallisce: coda intatta e processQueue non lancia',
      () async {
        when(
          () => mockRemote.insertSuitcaseEdits(any()),
        ).thenThrow(Exception('offline'));
        when(
          () => mockMonitoring.captureException(
            any<Object>(),
            stackTrace: any(named: 'stackTrace'),
            tags: any(named: 'tags'),
          ),
        ).thenAnswer((_) async {});
        await database.suitcaseEditsDao.enqueue([edit('e1'), edit('e2')]);

        await syncService.processQueue();

        expect((await database.suitcaseEditsDao.pending()).map((e) => e.id), [
          'e1',
          'e2',
        ]);
      },
    );

    test('piu di 200 eventi: blocchi da 200', () async {
      when(
        () => mockRemote.insertSuitcaseEdits(any()),
      ).thenAnswer((_) async {});
      await database.suitcaseEditsDao.enqueue([
        for (var i = 0; i < 250; i++) edit('e$i', minute: i % 60),
      ]);

      await syncService.processQueue();

      final calls = verify(
        () => mockRemote.insertSuitcaseEdits(captureAny()),
      ).captured.cast<List<Map<String, dynamic>>>();
      expect(calls.map((c) => c.length), [200, 50]);
      expect(await database.suitcaseEditsDao.pending(limit: 1000), isEmpty);
    });

    test(
      'invio ripetuto con gli stessi id: stesse righe, id invariati',
      () async {
        when(
          () => mockRemote.insertSuitcaseEdits(any()),
        ).thenThrow(Exception('timeout dopo la scrittura'));
        when(
          () => mockMonitoring.captureException(
            any<Object>(),
            stackTrace: any(named: 'stackTrace'),
            tags: any(named: 'tags'),
          ),
        ).thenAnswer((_) async {});
        await database.suitcaseEditsDao.enqueue([edit('e1')]);
        await syncService.processQueue();

        when(
          () => mockRemote.insertSuitcaseEdits(any()),
        ).thenAnswer((_) async {});
        await syncService.processQueue();

        final calls = verify(
          () => mockRemote.insertSuitcaseEdits(captureAny()),
        ).captured.cast<List<Map<String, dynamic>>>();
        expect(calls.map((c) => c.single['id']), ['e1', 'e1']);
        expect(await database.suitcaseEditsDao.pending(), isEmpty);
      },
    );

    void stubMonitoring() => when(
      () => mockMonitoring.captureException(
        any<Object>(),
        stackTrace: any(named: 'stackTrace'),
        tags: any(named: 'tags'),
      ),
    ).thenAnswer((_) async {});

    /// Insert che rifiuta ogni blocco con più righe e, riga per riga, lancia
    /// [errors[id]] per gli id indicati.
    void stubRows(Map<String, Object> errors) {
      when(() => mockRemote.insertSuitcaseEdits(any())).thenAnswer((inv) async {
        final rows =
            inv.positionalArguments.first as List<Map<String, dynamic>>;
        if (rows.length > 1) {
          throw PostgrestException(message: 'bad', code: '23514');
        }
        final err = errors[rows.single['id']];
        if (err != null) throw err;
      });
    }

    test('riga avvelenata (23): il blocco si rimanda una riga alla volta, '
        'le altre arrivano, quella rifiutata si toglie', () async {
      stubMonitoring();
      stubRows({'e2': PostgrestException(message: 'bad', code: '23514')});
      await database.suitcaseEditsDao.enqueue([
        edit('e1'),
        edit('e2', minute: 1),
        edit('e3', minute: 2),
      ]);

      await syncService.processQueue();

      expect(await database.suitcaseEditsDao.pending(), isEmpty);
      verify(
        () => mockMonitoring.captureException(
          any<Object>(),
          stackTrace: any(named: 'stackTrace'),
          tags: any(named: 'tags'),
        ),
      ).called(1);
    });

    test('riga rifiutata con 22 (dati non validi): tolta', () async {
      stubMonitoring();
      stubRows({'e1': PostgrestException(message: 'bad', code: '22P02')});
      await database.suitcaseEditsDao.enqueue([
        edit('e1'),
        edit('e2', minute: 1),
      ]);
      await syncService.processQueue();
      expect(await database.suitcaseEditsDao.pending(), isEmpty);
    });

    test(
      'errore di rete nel rimando riga per riga: la riga resta in coda',
      () async {
        stubMonitoring();
        stubRows({
          'e1': PostgrestException(message: 'bad', code: '23514'),
          'e2': Exception('offline'),
        });
        await database.suitcaseEditsDao.enqueue([
          edit('e1'),
          edit('e2', minute: 1),
          edit('e3', minute: 2),
        ]);

        await syncService.processQueue();

        expect((await database.suitcaseEditsDao.pending()).map((e) => e.id), [
          'e2',
        ]);
      },
    );

    test(
      'utente diverso (RLS 42501): le righe si tolgono, non si riprova per sempre',
      () async {
        stubMonitoring();
        when(
          () => mockRemote.insertSuitcaseEdits(any()),
        ).thenThrow(PostgrestException(message: 'rls', code: '42501'));
        await database.suitcaseEditsDao.enqueue([
          edit('e1'),
          edit('e2', minute: 1),
        ]);

        await syncService.processQueue();

        expect(await database.suitcaseEditsDao.pending(), isEmpty);
      },
    );

    test('errore Postgrest non di dati (es. 500): la coda resta', () async {
      stubMonitoring();
      when(
        () => mockRemote.insertSuitcaseEdits(any()),
      ).thenThrow(PostgrestException(message: 'down', code: '503'));
      await database.suitcaseEditsDao.enqueue([edit('e1')]);
      await syncService.processQueue();
      expect((await database.suitcaseEditsDao.pending()).map((e) => e.id), [
        'e1',
      ]);
    });
  });
}
