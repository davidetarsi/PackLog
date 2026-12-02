import 'dart:async';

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
import 'package:pack_log/features/trips/view/widgets/slots/slot_fill_sheet.dart';
import 'package:pack_log/shared/theme/app_motion.dart';
import 'package:pack_log/shared/widgets/ds_button.dart';
import 'package:pack_log/shared/widgets/ds_dialog.dart';

import '../../../helpers/memory_asset_loader.dart';
import '../../../helpers/mock_suitcase_edits.dart';

class MockTripRepository extends Mock implements TripRepository {}

class MockHouseRepository extends Mock implements HouseRepository {}

class MockLuggageRepository extends Mock implements LuggageRepository {}

class MockTripLifecycleService extends Mock implements TripLifecycleService {}

class MockCoreAnalyticsService extends Mock implements CoreAnalyticsService {}

class MockSyncOrchestrator extends Mock implements SyncOrchestrator {}

/// La casa senza database: registra cosa si crea e cosa si toglie.
class _FakeItemNotifier extends ItemNotifier {
  final tried = <String>[];
  final added = <ItemModel>[];
  final deleted = <String>[];

  /// Il numero (da 1) dell'`addItem` che lancia, una volta sola.
  int? failOnAdd;

  /// Se c'è, ogni `addItem` aspetta che si completi.
  Completer<void>? gate;

  /// Chiamato dopo ogni oggetto creato, con quanti ne sono stati creati.
  Future<void> Function(int added)? afterAdd;

  @override
  Future<List<ItemModel>> build(String houseId) async => const [];

  @override
  Future<void> addItem(ItemModel model, {bool categoryChosen = false}) async {
    tried.add(model.id);
    await gate?.future;
    if (failOnAdd == added.length + 1) {
      failOnAdd = null;
      throw Exception('add failed');
    }
    added.add(model);
    await afterAdd?.call(added.length);
    state = AsyncData([...state.valueOrNull ?? const <ItemModel>[], model]);
  }

  @override
  Future<void> deleteItem(String id, String houseId) async {
    deleted.add(id);
    state = AsyncData([
      for (final item in state.valueOrNull ?? const <ItemModel>[])
        if (item.id != id) item,
    ]);
  }
}

final _casa = HouseModel(
  id: 'h1',
  name: 'Casa',
  isPrimary: true,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

AiSlot _slot(
  String id,
  String name, {
  AiSlotLevel level = AiSlotLevel.useful,
  int copies = 1,
  bool toBuy = false,
}) => AiSlot(
  id: id,
  type: id,
  category: ItemCategory.vestiti,
  level: level,
  name: name,
  copies: copies,
  remaining: copies,
  addLabel: 'Aggiungi la tua',
  toBuy: toBuy,
);

/// Due importanti e tre utili aperti, più un importante da comprare.
List<AiSlot> get _slots => [
  _slot('imp-giacca', 'Giacca impermeabile', level: AiSlotLevel.important),
  _slot('imp-scarpe', 'Scarpe da trekking', level: AiSlotLevel.important),
  _slot('u-calzini', 'Calzini', copies: 5),
  _slot('u-magliette', 'Magliette', copies: 3),
  _slot('u-felpa', 'Felpa'),
  _slot('imp-sciarpa', 'Sciarpa', level: AiSlotLevel.important, toBuy: true),
];

TripModel _trip({List<AiSlot>? slots}) => TripModel(
  id: 'trip-1',
  name: 'Lisbona',
  aiResult: AiPackingResult(
    generatedAt: DateTime(2026, 11),
    houseId: 'h1',
    slots: slots ?? _slots,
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
    items = _FakeItemNotifier();

    when(
      () => lifecycle.transferItemsForCompletedTrips(any()),
    ).thenAnswer((_) async => <String>{});
    when(() => lifecycle.computeNextStatusChange(any())).thenReturn(null);
    when(() => sync.requestSync()).thenReturn(null);
    when(() => tripRepo.updateTrip(any())).thenAnswer((_) async {});
    when(() => houseRepo.getAllHouses()).thenAnswer((_) async => [_casa]);
    when(() => luggageRepo.getAllLuggages()).thenAnswer((_) async => []);
  });

  /// Con [deepLink] la pagina "Cosa manca" è l'unica della pila; altrimenti
  /// sta sopra il dettaglio del viaggio.
  Future<GoRouter> pumpNeeds(
    WidgetTester tester,
    TripModel trip, {
    bool deepLink = false,
    String? fromToBuy,
  }) async {
    when(() => tripRepo.getAllTrips()).thenAnswer((_) async => [trip]);
    tester.view.physicalSize = const Size(390, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final router = GoRouter(
      initialLocation: fromToBuy != null
          ? '/to-buy'
          : deepLink
          ? '/trips/trip-1/needs'
          : '/trips/trip-1',
      routes: [
        GoRoute(
          path: '/trips',
          builder: (_, _) => const Scaffold(body: Text('Viaggi')),
        ),
        GoRoute(
          path: '/to-buy',
          builder: (_, _) => const Scaffold(body: Text('Lista da comprare')),
        ),
        GoRoute(
          path: '/trips/:id/needs',
          builder: (context, state) => TripDetailScreen(
            tripId: state.pathParameters['id']!,
            showNeeds: true,
            initialSlotId: state.uri.queryParameters['slot'],
          ),
        ),
        GoRoute(
          path: '/trips/:id',
          builder: (context, state) => TripDetailScreen(
            tripId: state.pathParameters['id']!,
            initialSlotId: state.uri.queryParameters['slot'],
          ),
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
    if (fromToBuy != null) {
      // "Presa" nella lista da comprare: il viaggio con il foglio della voce.
      unawaited(router.push('/trips/trip-1?slot=$fromToBuy'));
      await tester.pumpAndSettle();
    } else if (!deepLink) {
      unawaited(router.push('/trips/trip-1/needs'));
      await tester.pumpAndSettle();
    }
    return router;
  }

  /// La pagina in cima: dopo un `push` l'uri del router resta quello sotto.
  String topLocation(GoRouter router) =>
      router.routerDelegate.currentConfiguration.last.matchedLocation;

  Finder dialogButton(String label) =>
      find.descendant(of: find.byType(DsDialog), matching: find.text(label));

  /// Come `pumpAndSettle`, ma finisce anche mentre la CTA gira (salvataggio
  /// in corso o errore aperto sopra).
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> addAll(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('needs_add_all')));
    await tester.pumpAndSettle();
    await tester.tap(dialogButton('Aggiungi'));
    await settle(tester);
  }

  testWidgets('la CTA conta le voci proposte, non quelle da comprare', (
    tester,
  ) async {
    await pumpNeeds(tester, _trip());

    expect(find.text('Aggiungi tutti (5)'), findsOneWidget);
  });

  testWidgets('Annulla nel dialog non cambia niente', (tester) async {
    await pumpNeeds(tester, _trip());

    await tester.tap(find.byKey(const Key('needs_add_all')));
    await tester.pumpAndSettle();
    expect(
      find.text('Aggiungi 5 oggetti suggeriti da PackLog?'),
      findsOneWidget,
    );
    await tester.tap(dialogButton('Annulla'));
    await tester.pumpAndSettle();

    expect(items.added, isEmpty);
    verifyNever(() => tripRepo.updateTrip(any()));
  });

  testWidgets('Aggiungi crea gli oggetti nella casa e torna al dettaglio', (
    tester,
  ) async {
    final router = await pumpNeeds(tester, _trip());

    await addAll(tester);

    expect(items.added.map((i) => i.name), [
      'Giacca impermeabile',
      'Scarpe da trekking',
      'Calzini',
      'Magliette',
      'Felpa',
    ]);
    expect(items.added.map((i) => i.quantity), [1, 1, 5, 3, 1]);
    final saved =
        verify(() => tripRepo.updateTrip(captureAny())).captured.single
            as TripModel;
    expect(saved.items.map((i) => i.id), items.added.map((i) => i.id));
    expect(saved.aiResult!.slots!.where((s) => s.isSuggested), isEmpty);
    expect(topLocation(router), '/trips/trip-1');
    expect(find.byKey(const Key('needs_add_all')), findsNothing);
    expect(
      find.text('5 oggetti aggiunti alla tua casa e alla valigia'),
      findsOneWidget,
    );
  });

  testWidgets("senza voci proposte la CTA non c'è", (tester) async {
    await pumpNeeds(tester, _trip(slots: [_slot('s', 'Sciarpa', toBuy: true)]));

    expect(find.byKey(const Key('needs_add_all')), findsNothing);
  });

  testWidgets('se un oggetto non si crea, quelli creati si tolgono', (
    tester,
  ) async {
    items.failOnAdd = 3;
    await pumpNeeds(tester, _trip());

    await addAll(tester);

    expect(items.added, hasLength(2));
    expect(items.deleted, items.tried);
    verifyNever(() => tripRepo.updateTrip(any()));
    expect(
      find.textContaining('Impossibile aggiungere gli oggetti suggeriti'),
      findsOneWidget,
    );

    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('needs_add_all')), findsOneWidget);
  });

  testWidgets('una voce tolta mentre il dialog è aperto si salta', (
    tester,
  ) async {
    await pumpNeeds(tester, _trip());

    await tester.tap(find.byKey(const Key('needs_add_all')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TripDetailScreen).last),
    );
    await container
        .read(tripNotifierProvider.notifier)
        .updateAiSlot('trip-1', 'u-felpa', (s) => s.copyWith(removed: true));
    await tester.tap(dialogButton('Aggiungi'));
    await tester.pumpAndSettle();

    expect(items.added.map((i) => i.name), isNot(contains('Felpa')));
    expect(items.added, hasLength(4));
  });

  testWidgets('aperta da link diretto torna al viaggio sopra i Viaggi', (
    tester,
  ) async {
    final router = await pumpNeeds(tester, _trip(), deepLink: true);

    await addAll(tester);

    expect(topLocation(router), '/trips/trip-1');
    expect(find.byType(TripDetailScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Viaggi'), findsOneWidget);
  });

  testWidgets('Riprova ripete il salvataggio dopo un errore', (tester) async {
    items.failOnAdd = 3;
    final router = await pumpNeeds(tester, _trip());

    await addAll(tester);
    await tester.tap(find.text('Riprova'));
    await tester.pumpAndSettle();

    expect(items.added, hasLength(7));
    final saved =
        verify(() => tripRepo.updateTrip(captureAny())).captured.single
            as TripModel;
    expect(saved.items, hasLength(5));
    expect(topLocation(router), '/trips/trip-1');
  });

  testWidgets('Aggiungi tutti resta fermo finché il salvataggio non finisce', (
    tester,
  ) async {
    await pumpNeeds(tester, _trip());
    items.gate = Completer<void>();

    await addAll(tester);
    final cta = find.byKey(const Key('needs_add_all'));
    expect(tester.widget<DsButton>(cta).isLoading, isTrue);
    await tester.pump(AppMotion.tapCooldown);
    await tester.tap(cta);
    await tester.pump();
    expect(find.byType(DsDialog), findsNothing);

    items.gate!.complete();
    await tester.pumpAndSettle();
    expect(items.added, hasLength(5));
  });

  testWidgets('un foglio aperto durante il salvataggio non si chiude al posto '
      'della pagina', (tester) async {
    await pumpNeeds(tester, _trip());
    items.gate = Completer<void>();

    await addAll(tester);
    await tester.tap(find.byKey(const Key('slot_row_u-felpa')));
    await settle(tester);
    expect(find.byType(SlotFillSheet), findsOneWidget);

    items.gate!.complete();
    await tester.pumpAndSettle();

    expect(find.byType(SlotFillSheet), findsOneWidget);
    expect(items.added, hasLength(5));
  });

  testWidgets('se il viaggio sparisce a metà, gli oggetti creati si tolgono', (
    tester,
  ) async {
    await pumpNeeds(tester, _trip());
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TripDetailScreen).last),
    );
    items.afterAdd = (n) async {
      if (n != 2) return;
      when(() => tripRepo.getAllTrips()).thenAnswer((_) async => []);
      await container.read(tripNotifierProvider.notifier).refresh();
    };

    await addAll(tester);

    expect(items.deleted, items.tried);
    verifyNever(() => tripRepo.updateTrip(any()));
    expect(
      find.textContaining('Impossibile aggiungere gli oggetti suggeriti'),
      findsOneWidget,
    );
  });

  testWidgets('una voce riempita da un altro foglio mentre il dialog è aperto '
      'si salta', (tester) async {
    await pumpNeeds(tester, _trip());

    await tester.tap(find.byKey(const Key('needs_add_all')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TripDetailScreen).last),
    );
    await container
        .read(tripNotifierProvider.notifier)
        .fillAiSlot(
          'trip-1',
          'u-felpa',
          TripItem(
            id: 'mia-felpa',
            name: 'Felpa grigia',
            category: ItemCategory.vestiti,
            quantity: 1,
            originHouseId: 'h1',
          ),
        );
    await tester.tap(dialogButton('Aggiungi'));
    await tester.pumpAndSettle();

    expect(items.added.map((i) => i.name), isNot(contains('Felpa')));
    expect(items.added, hasLength(4));
  });

  testWidgets(
    'dalla lista da comprare torna al viaggio, e Indietro alla lista',
    (tester) async {
      final router = await pumpNeeds(tester, _trip(), fromToBuy: 'imp-sciarpa');
      await tester.tap(find.byKey(const Key('sheet_close')));
      await tester.pumpAndSettle();

      await addAll(tester);

      expect(topLocation(router), '/trips/trip-1');
      expect(find.byKey(const Key('needs_add_all')), findsNothing);
      expect(find.byKey(const Key('trip_detail_cta')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Lista da comprare'), findsOneWidget);
    },
  );

  testWidgets("Accetta il suggerimento che non salva toglie l'oggetto creato", (
    tester,
  ) async {
    when(() => tripRepo.updateTrip(any())).thenThrow(Exception('disco'));
    await pumpNeeds(tester, _trip());
    await tester.tap(find.byKey(const Key('slot_row_u-felpa')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('slot_sheet_accept')));
    await tester.pumpAndSettle();

    expect(items.deleted, items.tried);
    expect(items.tried, hasLength(1));
    expect(find.byType(SlotFillSheet), findsOneWidget);
  });
}
