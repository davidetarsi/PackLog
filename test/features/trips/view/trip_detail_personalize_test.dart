import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pack_log/core/analytics/core_analytics_service.dart';
import 'package:pack_log/core/sync/sync_orchestrator.dart';
import 'package:pack_log/core/sync/sync_provider.dart';
import 'package:pack_log/features/houses/model/house_model.dart';
import 'package:pack_log/features/houses/repositories/house_repository.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/items/providers/item_provider.dart';
import 'package:pack_log/features/luggages/repositories/luggage_repository.dart';
import 'package:pack_log/features/trips/model/ai_packing.dart';
import 'package:pack_log/features/trips/model/trip_model.dart';
import 'package:pack_log/features/trips/providers/trip_provider.dart';
import 'package:pack_log/features/trips/repositories/trip_repository.dart';
import 'package:pack_log/features/trips/services/trip_lifecycle_service.dart';
import 'package:pack_log/features/trips/view/trip_detail_screen.dart';
import 'package:pack_log/shared/theme/app_theme.dart';

import '../../../helpers/memory_asset_loader.dart';
import '../../../helpers/mock_suitcase_edits.dart';

class MockTripRepository extends Mock implements TripRepository {}

class MockHouseRepository extends Mock implements HouseRepository {}

class MockLuggageRepository extends Mock implements LuggageRepository {}

class MockTripLifecycleService extends Mock implements TripLifecycleService {}

class MockCoreAnalyticsService extends Mock implements CoreAnalyticsService {}

class MockSyncOrchestrator extends Mock implements SyncOrchestrator {}

/// La casa senza database: registra le modifiche.
class _FakeItemNotifier extends ItemNotifier {
  _FakeItemNotifier(this.initial);

  final List<ItemModel> initial;
  final updated = <ItemModel>[];
  final deleted = <String>[];
  final restored = <String>[];

  @override
  Future<List<ItemModel>> build(String houseId) async => initial;

  @override
  Future<void> updateItem(ItemModel model) async {
    updated.add(model);
    state = AsyncData([
      for (final item in state.valueOrNull ?? const <ItemModel>[])
        item.id == model.id ? model : item,
    ]);
  }

  @override
  Future<void> deleteItem(String id, String houseId) async {
    deleted.add(id);
  }

  @override
  Future<void> restoreItem(String id, String houseId) async {
    restored.add(id);
  }
}

final _casa = HouseModel(
  id: 'h1',
  name: 'Casa',
  isPrimary: true,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

ItemModel _houseItem(
  String id,
  String name, {
  int quantity = 1,
  ItemCategory category = ItemCategory.vestiti,
}) => ItemModel(
  id: id,
  houseId: 'h1',
  name: name,
  category: category,
  quantity: quantity,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

/// "Giacca impermeabile" nata da "Aggiungi tutti": in valigia e nella casa.
TripModel _trip() => TripModel(
  id: 'trip-1',
  name: 'Lisbona',
  items: [
    TripItem(
      id: 'g1',
      name: 'Giacca impermeabile',
      category: ItemCategory.vestiti,
      quantity: 1,
      originHouseId: 'h1',
    ),
  ],
  aiResult: AiPackingResult(
    generatedAt: DateTime(2026, 11),
    houseId: 'h1',
    slots: const [
      AiSlot(
        id: 'u-giacca',
        type: 'giacca',
        category: ItemCategory.vestiti,
        level: AiSlotLevel.useful,
        name: 'Giacca impermeabile',
        copies: 1,
        remaining: 0,
        addLabel: 'Aggiungi la tua',
        addedItems: {'g1': 1},
        suggestedItemIds: ['g1'],
      ),
    ],
  ),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  late MockTripRepository tripRepo;
  late MockHouseRepository houseRepo;
  late MockLuggageRepository luggageRepo;
  late MockTripLifecycleService lifecycle;
  late MockCoreAnalyticsService analytics;
  late MockSyncOrchestrator sync;
  late _FakeItemNotifier items;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    registerFallbackValue(_trip());
  });

  setUp(() {
    tripRepo = MockTripRepository();
    houseRepo = MockHouseRepository();
    luggageRepo = MockLuggageRepository();
    lifecycle = MockTripLifecycleService();
    analytics = MockCoreAnalyticsService();
    sync = MockSyncOrchestrator();
    items = _FakeItemNotifier([
      _houseItem('g1', 'Giacca impermeabile'),
      _houseItem('w1', 'K-Way blu'),
      _houseItem('e1', 'Caricatore USB-C', category: ItemCategory.elettronica),
    ]);

    when(
      () => lifecycle.transferItemsForCompletedTrips(any()),
    ).thenAnswer((_) async => <String>{});
    when(() => lifecycle.computeNextStatusChange(any())).thenReturn(null);
    when(() => sync.requestSync()).thenReturn(null);
    when(() => tripRepo.updateTrip(any())).thenAnswer((_) async {});
    when(() => houseRepo.getAllHouses()).thenAnswer((_) async => [_casa]);
    when(() => luggageRepo.getAllLuggages()).thenAnswer((_) async => []);
  });

  /// Il repository ricorda i viaggi salvati: dopo `updateTrip` la lista si
  /// ricarica con quello nuovo.
  Future<void> pumpDetail(WidgetTester tester, List<TripModel> trips) async {
    var stored = trips;
    when(() => tripRepo.getAllTrips()).thenAnswer((_) async => stored);
    when(() => tripRepo.updateTrip(any())).thenAnswer((call) async {
      final saved = call.positionalArguments.first as TripModel;
      stored = [for (final t in stored) t.id == saved.id ? saved : t];
    });
    tester.view.physicalSize = const Size(390, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final router = GoRouter(
      initialLocation: '/trips/trip-1',
      routes: [
        GoRoute(
          path: '/trips/:id',
          builder: (context, state) =>
              TripDetailScreen(tripId: state.pathParameters['id']!),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tripRepositoryProvider.overrideWithValue(tripRepo),
          ...noopSuitcaseEditsOverrides(),
          houseRepositoryProvider.overrideWithValue(houseRepo),
          luggageRepositoryProvider.overrideWithValue(luggageRepo),
          tripLifecycleServiceProvider.overrideWithValue(lifecycle),
          coreAnalyticsServiceProvider.overrideWithValue(analytics),
          syncOrchestratorProvider.overrideWithValue(sync),
          itemNotifierProvider('h1').overrideWith(() => items),
        ],
        child: EasyLocalization(
          supportedLocales: const [Locale('it', 'IT'), Locale('en', 'US')],
          path: 'assets/translations',
          assetLoader: MemoryAssetLoader(readAppTranslations()),
          fallbackLocale: const Locale('en', 'US'),
          startLocale: const Locale('it', 'IT'),
          saveLocale: false,
          child: Builder(
            builder: (context) => MaterialApp.router(
              theme: AppTheme.dark,
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              routerConfig: router,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  TripModel lastSaved() =>
      verify(() => tripRepo.updateTrip(captureAny())).captured.last
          as TripModel;

  Future<void> openGiacca(WidgetTester tester) async {
    await tester.tap(find.text('Giacca impermeabile'));
    await tester.pumpAndSettle();
  }

  testWidgets('rinominare cambia casa e valigia e toglie il segno', (
    tester,
  ) async {
    await pumpDetail(tester, [_trip()]);
    await openGiacca(tester);

    await tester.enterText(
      find.byKey(const Key('suggested_item_name')),
      'K-Way rosso',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('suggested_item_rename')));
    await tester.pumpAndSettle();

    expect(items.updated.single.id, 'g1');
    expect(items.updated.single.name, 'K-Way rosso');
    final saved = lastSaved();
    expect(saved.items.single.name, 'K-Way rosso');
    expect(saved.aiResult!.slots!.single.suggestedItemIds, isEmpty);
    expect(saved.aiResult!.slots!.single.addedItems, {'g1': 1});
    expect(find.text('K-Way rosso'), findsOneWidget);
  });

  testWidgets('se la valigia non si salva, il nome torna anche nella casa', (
    tester,
  ) async {
    await pumpDetail(tester, [_trip()]);
    when(() => tripRepo.updateTrip(any())).thenThrow(Exception('disco'));
    await openGiacca(tester);

    await tester.enterText(
      find.byKey(const Key('suggested_item_name')),
      'K-Way rosso',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('suggested_item_rename')));
    await tester.pumpAndSettle();

    expect(items.updated.map((i) => i.name), [
      'K-Way rosso',
      'Giacca impermeabile',
    ]);
    expect(find.text('Errore di salvataggio'), findsOneWidget);
  });

  testWidgets('un oggetto non suggerito non ha il nome da cambiare', (
    tester,
  ) async {
    final trip = _trip();
    final plain = trip.copyWith(
      aiResult: trip.aiResult!.withSlot(
        'u-giacca',
        (s) => s.copyWith(suggestedItemIds: const []),
      ),
    );
    await pumpDetail(tester, [plain]);
    await openGiacca(tester);

    expect(find.byKey(const Key('suggested_item_name')), findsNothing);
  });

  Future<void> chooseKway(WidgetTester tester) async {
    await tester.tap(find.text('Scegli dal tuo armadio'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wardrobe_swap_w1')));
    await tester.pumpAndSettle();
  }

  testWidgets("l'armadio mostra solo la stessa categoria", (tester) async {
    await pumpDetail(tester, [_trip()]);
    await openGiacca(tester);

    await tester.tap(find.text('Scegli dal tuo armadio'));
    await tester.pumpAndSettle();

    expect(find.text('K-Way blu'), findsOneWidget);
    expect(find.text('Caricatore USB-C'), findsNothing);
    expect(find.text('Usa questo'), findsOneWidget);
  });

  /// Il tempo dell'avviso con Annulla, e un po' di più.
  Future<void> waitUndoWindow(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'scegliere K-Way blu toglie il generico dalla casa quando l\'avviso va via',
    (tester) async {
      await pumpDetail(tester, [_trip()]);
      await openGiacca(tester);
      await chooseKway(tester);

      final swapped = lastSaved();
      expect(swapped.items.single.id, 'w1');
      expect(swapped.aiResult!.slots!.single.addedItems, {'w1': 1});
      expect(
        find.text('Hai tolto Giacca impermeabile dalla casa'),
        findsOneWidget,
      );
      // La casa si tocca solo quando Annulla non c'è più: una sync nel
      // frattempo cancellerebbe davvero l'oggetto.
      expect(items.deleted, isEmpty);

      await waitUndoWindow(tester);

      expect(items.deleted, ['g1']);
    },
  );

  testWidgets('Annulla rimette il generico e la casa non si tocca', (
    tester,
  ) async {
    await pumpDetail(tester, [_trip()]);
    await openGiacca(tester);
    await chooseKway(tester);

    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    await waitUndoWindow(tester);

    expect(items.deleted, isEmpty);
    expect(items.restored, isEmpty);
    final back = lastSaved();
    expect(back.items.single.id, 'g1');
    expect(back.aiResult!.slots!.single.suggestedItemIds, ['g1']);
    expect(back.aiResult!.slots!.single.addedItems, {'g1': 1});
  });

  testWidgets('Annulla non perde le modifiche fatte nel frattempo', (
    tester,
  ) async {
    await pumpDetail(tester, [_trip()]);
    await openGiacca(tester);
    await chooseKway(tester);

    final notifier = ProviderScope.containerOf(
      tester.element(find.byType(TripDetailScreen)),
    ).read(tripNotifierProvider.notifier);
    final latest = lastSaved();
    await notifier.updateTrip(
      latest.copyWith(
        items: [
          ...latest.items,
          TripItem(
            id: 'x1',
            name: 'Spazzolino',
            category: ItemCategory.varie,
            quantity: 1,
            originHouseId: 'h1',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();

    expect(lastSaved().items.map((i) => i.id), ['g1', 'x1']);
  });

  testWidgets('rinominare rifà la scheda AI del generico', (tester) async {
    items = _FakeItemNotifier([
      _houseItem(
        'g1',
        'Giacca impermeabile',
      ).copyWith(aiMetadata: '{"category":"giacca_impermeabile"}'),
    ]);
    await pumpDetail(tester, [_trip()]);
    await openGiacca(tester);

    await tester.enterText(
      find.byKey(const Key('suggested_item_name')),
      'Piumino nero',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('suggested_item_rename')));
    await tester.pumpAndSettle();

    expect(items.updated.single.name, 'Piumino nero');
    expect(items.updated.single.aiMetadata, isNull);
  });

  testWidgets('generico in un altro viaggio: resta nella casa', (tester) async {
    final copy = _trip().copyWith(id: 'trip-2', name: 'Lisbona (copia)');
    await pumpDetail(tester, [_trip(), copy]);
    await openGiacca(tester);
    await chooseKway(tester);

    expect(lastSaved().items.single.id, 'w1');
    await waitUndoWindow(tester);
    expect(items.deleted, isEmpty);
    expect(find.textContaining('Hai tolto'), findsNothing);
  });
}
