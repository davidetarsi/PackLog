import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/items/providers/item_provider.dart';
import 'package:pack_log/features/items/widgets/rapid_fire_input.dart';
import 'package:pack_log/features/trips/model/ai_packing.dart';
import 'package:pack_log/features/trips/model/trip_model.dart';
import 'package:pack_log/features/trips/providers/trip_provider.dart';
import 'package:pack_log/features/trips/view/widgets/slots/slot_fill_sheet.dart';
import 'package:pack_log/shared/theme/app_theme.dart';
import 'package:pack_log/shared/theme/app_motion.dart';
import 'package:pack_log/shared/widgets/ds_button.dart';

import '../../../../../helpers/memory_asset_loader.dart';

/// Registra gli oggetti creati dal Rapid Fire, senza toccare il database.
/// Se [gate] c'è, il salvataggio resta in attesa finché non si completa.
Completer<void>? gate;
Completer<void>? fillGate;
Completer<void>? inventoryGate;
bool inventoryFails = false;

/// Se vero, `onFill` del foglio fallisce.
bool fillFails = false;
int? linkReceipt;

/// Cosa risponde `onAccept` del foglio, e quante volte è stato chiamato.
bool acceptResult = true;
int acceptCalls = 0;

class _RecordingItemNotifier extends ItemNotifier {
  _RecordingItemNotifier(this.items);
  final List<ItemModel> items;

  @override
  Future<List<ItemModel>> build(String houseId) async {
    if (inventoryFails) throw StateError('inventory failed');
    await inventoryGate?.future;
    return items;
  }

  @override
  Future<void> addItem(ItemModel model, {bool categoryChosen = false}) async {
    await gate?.future;
  }
}

class _RecordingTripNotifier extends TripNotifier {
  _RecordingTripNotifier(this.items);
  final List<TripItem> items;

  @override
  Future<List<TripModel>> build() async => [
    TripModel(
      id: 't1',
      name: 'Trip',
      items: items,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ];
}

AiSlot _slot({
  int copies = 3,
  AiSlotLevel level = AiSlotLevel.useful,
  bool toBuy = false,
}) => AiSlot(
  id: 'u-sneakers',
  type: 'sneakers',
  category: ItemCategory.vestiti,
  level: level,
  name: 'Sneakers',
  copies: copies,
  remaining: copies,
  addLabel: 'Aggiungi le tue',
  toBuy: toBuy,
);

void main() {
  final filled = <TripItem>[];
  var toBuyCalls = 0;
  var disableAnimations = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() {
    filled.clear();
    toBuyCalls = 0;
    disableAnimations = false;
    gate = null;
    fillGate = null;
    inventoryGate = null;
    inventoryFails = false;
    fillFails = false;
    linkReceipt = null;
    acceptResult = true;
    acceptCalls = 0;
  });

  Future<void> pumpSheet(
    WidgetTester tester,
    AiSlot slot, {
    List<TripItem> tripItems = const [],
    int inventoryQuantity = 3,
  }) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tripNotifierProvider.overrideWith(
            () => _RecordingTripNotifier(tripItems),
          ),
          itemNotifierProvider('h1').overrideWith(
            () => _RecordingItemNotifier([
              ItemModel(
                id: 'inventory-tee',
                houseId: 'h1',
                name: 'T-shirt bianca',
                category: ItemCategory.vestiti,
                quantity: inventoryQuantity,
                createdAt: DateTime(2026),
                updatedAt: DateTime(2026),
              ),
            ]),
          ),
        ],
        child: EasyLocalization(
          supportedLocales: const [Locale('it', 'IT'), Locale('en', 'US')],
          path: 'assets/translations',
          assetLoader: MemoryAssetLoader(readAppTranslations()),
          fallbackLocale: const Locale('en', 'US'),
          startLocale: const Locale('it', 'IT'),
          saveLocale: false,
          child: Builder(
            builder: (context) => MaterialApp(
              theme: AppTheme.dark,
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: disableAnimations),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => unawaited(
                      showSlotFillSheet(
                        context,
                        slot: slot,
                        houseId: 'h1',
                        tripId: 't1',
                        onFill: (item) async {
                          await fillGate?.future;
                          if (fillFails) throw StateError('boom');
                          filled.add(item);
                        },
                        onLinkInventory: (item) async {
                          filled.add(item);
                          return linkReceipt ?? item.quantity;
                        },
                        onToBuy: () => toBuyCalls++,
                        onAccept: () async {
                          acceptCalls++;
                          return acceptResult;
                        },
                      ),
                    ),
                    child: const Text('apri'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await tester.pump();
  }

  final sheet = find.byType(SlotFillSheet);

  testWidgets('si apre con nome, copie, aiuto e le due azioni in fondo', (
    tester,
  ) async {
    await pumpSheet(tester, _slot());

    expect(sheet, findsOneWidget);
    expect(find.text('Sneakers ×3'), findsOneWidget);
    expect(
      find.text(
        'Hai già qualcosa di simile? Scrivilo qui: lo salviamo nella tua casa e in questo viaggio.',
      ),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Accetta il suggerimento'), findsOneWidget);
    expect(find.text('Segna da comprare'), findsOneWidget);
    expect(find.text('Da comprare'), findsNothing);
    expect(find.text('T-shirt bianca'), findsNothing);
  });

  testWidgets('il foglio si apre senza tastiera', (tester) async {
    await pumpSheet(tester, _slot());

    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets("scrivendo compaiono gli oggetti dell'armadio", (tester) async {
    await pumpSheet(tester, _slot());
    await tester.enterText(find.byType(TextField).first, '2 t-sh');
    await tester.pumpAndSettle();

    expect(find.text('Dal tuo armadio'), findsOneWidget);
    expect(find.text('T-shirt bianca'), findsOneWidget);
    expect(find.text('×3'), findsOneWidget);
    expect(find.text('Aggiungi'), findsOneWidget);
    expect(find.byKey(const Key('slot_inventory_search')), findsNothing);
    expect(find.byKey(const Key('slot_open_inventory_search')), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'Sneakers');
    await tester.pumpAndSettle();
    expect(find.text('Dal tuo armadio'), findsNothing);
  });

  testWidgets("l'armadio compare quando la casa è caricata", (tester) async {
    inventoryGate = Completer<void>();
    await pumpSheet(tester, _slot());
    await tester.enterText(find.byType(TextField).first, 'T-shirt bianca');
    await tester.pump();

    expect(find.text('Dal tuo armadio'), findsNothing);

    inventoryGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Dal tuo armadio'), findsOneWidget);
  });

  testWidgets('errore della casa offre riprova e poi mostra gli oggetti', (
    tester,
  ) async {
    inventoryFails = true;
    await pumpSheet(tester, _slot());
    await tester.enterText(find.byType(TextField).first, 'T-shirt bianca');
    await tester.pumpAndSettle();

    expect(find.text('Dal tuo armadio'), findsNothing);
    expect(find.text('Riprova'), findsOneWidget);

    inventoryFails = false;
    await tester.ensureVisible(find.text('Riprova'));
    await tester.tap(find.text('Riprova'));
    await tester.pumpAndSettle();
    expect(find.text('Dal tuo armadio'), findsOneWidget);
  });

  testWidgets(
    'tastiera, viewport stretto e testo grande non coprono il foglio',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripNotifierProvider.overrideWith(
              () => _RecordingTripNotifier(const []),
            ),
            itemNotifierProvider('h1').overrideWith(
              () => _RecordingItemNotifier([
                ItemModel(
                  id: 'inventory-tee',
                  houseId: 'h1',
                  name: 'T-shirt bianca',
                  category: ItemCategory.vestiti,
                  quantity: 3,
                  createdAt: DateTime(2026),
                  updatedAt: DateTime(2026),
                ),
              ]),
            ),
          ],
          child: EasyLocalization(
            supportedLocales: const [Locale('it', 'IT'), Locale('en', 'US')],
            path: 'assets/translations',
            assetLoader: MemoryAssetLoader(readAppTranslations()),
            fallbackLocale: const Locale('en', 'US'),
            startLocale: const Locale('it', 'IT'),
            saveLocale: false,
            child: Builder(
              builder: (context) => MaterialApp(
                theme: AppTheme.dark,
                locale: context.locale,
                supportedLocales: context.supportedLocales,
                localizationsDelegates: context.localizationDelegates,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(1.6)),
                  child: child!,
                ),
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => unawaited(
                        showSlotFillSheet(
                          context,
                          slot: _slot(copies: 1),
                          houseId: 'h1',
                          tripId: 't1',
                          onFill: (item) async => filled.add(item),
                          onLinkInventory: (item) async {
                            filled.add(item);
                            return item.quantity;
                          },
                          onToBuy: () {},
                          onAccept: () async => true,
                        ),
                      ),
                      child: const Text('apri'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'T-shirt bianca');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      expect(find.text('Aggiungi').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();

      final close = find.byKey(const Key('slot_sheet_done'));
      expect(close, findsOneWidget);
      await tester.ensureVisible(close);
      expect(close.hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.close).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(filled.single.id, 'inventory-tee');
    },
  );

  testWidgets("l'armadio riconosce copie in coda", (tester) async {
    await pumpSheet(tester, _slot());
    await tester.enterText(find.byType(TextField).first, 'T-shirt bianca, 2');
    await tester.pumpAndSettle();

    expect(find.text('Dal tuo armadio'), findsOneWidget);
    expect(find.text('×3'), findsOneWidget);
  });

  testWidgets(
    'completamento resta esplicito con un draft Rapid Fire non inviato',
    (tester) async {
      await pumpSheet(tester, _slot(copies: 1));
      await tester.enterText(find.byType(TextField).first, 'T-shirt bianca');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();

      expect(
        find.text('Hai aggiunto tutte le copie richieste.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('slot_sheet_done')), findsOneWidget);
      expect(find.text('Sneakers ×0'), findsNothing);
      expect(find.byType(RapidFireInput), findsNothing);
      expect(filled.single.id, 'inventory-tee');
    },
  );

  testWidgets('avvisa sul nome duplicato ma il Rapid Fire crea un nuovo ID', (
    tester,
  ) async {
    await pumpSheet(tester, _slot());
    await tester.enterText(find.byType(TextField).first, '2 T-shirt bianca');
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Attenzione, nell’inventario c’è già un oggetto con questo nome.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await tester.pumpAndSettle();

    expect(filled.single.name, 'T-shirt bianca');
    expect(filled.single.quantity, 2);
    expect(filled.single.id, isNot('inventory-tee'));
  });

  testWidgets(
    'collega lo stesso ID, preserva categoria e non riusa copie già nel viaggio',
    (tester) async {
      await pumpSheet(
        tester,
        _slot(copies: 3),
        tripItems: [
          TripItem(
            id: 'inventory-tee',
            name: 'T-shirt bianca',
            category: ItemCategory.vestiti,
            quantity: 2,
            originHouseId: 'h1',
          ),
        ],
      );
      await tester.enterText(find.byType(TextField).first, 'T-shirt bianca');
      await tester.pumpAndSettle();

      expect(find.text('×1'), findsOneWidget);
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();

      expect(filled.single.id, 'inventory-tee');
      expect(filled.single.category, ItemCategory.vestiti);
      expect(filled.single.originHouseId, 'h1');
      expect(filled.single.quantity, 1);
      expect(find.byKey(const ValueKey('inventory-tee')), findsOneWidget);
      expect(find.text('×1'), findsOneWidget);
    },
  );

  testWidgets('usa solo le copie confermate dal salvataggio', (tester) async {
    linkReceipt = 1;
    await pumpSheet(tester, _slot(copies: 3));
    await tester.enterText(find.byType(TextField).first, 'T-shirt bianca');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aggiungi'));
    await tester.pumpAndSettle();

    expect(filled.single.quantity, 3);
    expect(find.text('×3'), findsNothing);
    expect(find.text('Sneakers ×2'), findsOneWidget);
  });

  testWidgets(
    'nome già tutto allocato avvisa il duplicato ma non offre risultati',
    (tester) async {
      await pumpSheet(
        tester,
        _slot(),
        tripItems: [
          TripItem(
            id: 'inventory-tee',
            name: 'T-shirt bianca',
            category: ItemCategory.vestiti,
            quantity: 3,
            originHouseId: 'h1',
          ),
        ],
      );
      await tester.enterText(find.byType(TextField).first, 'T-shirt bianca');
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Attenzione, nell’inventario c’è già un oggetto con questo nome.',
        ),
        findsOneWidget,
      );
      expect(find.text('Dal tuo armadio'), findsNothing);
      expect(find.text('Aggiungi'), findsNothing);
      expect(find.byType(RapidFireInput), findsOneWidget);
    },
  );

  testWidgets('un invio mostra l\'oggetto e fa scendere ×3 a ×2', (
    tester,
  ) async {
    await pumpSheet(tester, _slot());

    await send(tester, 'Sneakers bianche');
    await tester.pumpAndSettle();

    expect(find.text('Sneakers bianche'), findsOneWidget);
    expect(find.text('Sneakers ×2'), findsOneWidget);
    expect(filled.single.name, 'Sneakers bianche');
    expect(sheet, findsOneWidget);
  });

  testWidgets('residuo 3 e due copie aggiunte lasciano residuo 1', (
    tester,
  ) async {
    await pumpSheet(tester, _slot(copies: 3));

    await send(tester, '2 Sneakers bianche');
    await tester.pumpAndSettle();

    expect(find.text('Sneakers ×1'), findsOneWidget);
    expect(filled.single.quantity, 2);
    expect(sheet, findsOneWidget);
  });

  testWidgets('a copie finite mostra conferma e CTA chiudi senza timer', (
    tester,
  ) async {
    await pumpSheet(tester, _slot(copies: 1));

    await send(tester, 'Sneakers bianche');
    await tester.pumpAndSettle();

    expect(find.text('Sneakers bianche'), findsOneWidget);
    expect(find.text('Hai aggiunto tutte le copie richieste.'), findsOneWidget);
    expect(find.text('Chiudi'), findsOneWidget);
    expect(find.text('Accetta il suggerimento'), findsNothing);
    expect(find.text('Segna da comprare'), findsNothing);
    expect(sheet, findsOneWidget);
    await tester.tap(find.byKey(const Key('slot_sheet_done')));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(filled, hasLength(1));
  });

  testWidgets('un invio multiplo oltre le copie salva tutte le copie reali', (
    tester,
  ) async {
    await pumpSheet(tester, _slot(copies: 2));

    await send(tester, '3 sneakers nere');
    await tester.pumpAndSettle();

    expect(sheet, findsOneWidget);
    expect(find.text('Hai aggiunto tutte le copie richieste.'), findsOneWidget);
    expect(filled.single.quantity, 3);
  });

  testWidgets('chiuso a mano, gli oggetti già scritti restano salvati', (
    tester,
  ) async {
    await pumpSheet(tester, _slot());
    await send(tester, 'Sneakers bianche');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sheet_close')));
    await tester.pumpAndSettle();

    expect(sheet, findsNothing);
    expect(filled, hasLength(1));
    expect(toBuyCalls, 0);
  });

  testWidgets('chiuso mentre l\'invio è in corso, l\'oggetto si salva', (
    tester,
  ) async {
    await pumpSheet(tester, _slot());
    gate = Completer<void>();

    await send(tester, 'Sneakers bianche');
    await tester.tap(find.byKey(const Key('sheet_close')));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(filled, isEmpty);

    gate!.complete();
    await tester.pumpAndSettle();

    expect(filled.single.name, 'Sneakers bianche');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    "mentre il Rapid Fire crea l'oggetto, Aggiungi dall'armadio è fermo",
    (tester) async {
      await pumpSheet(tester, _slot(copies: 1));
      gate = Completer<void>();

      // Il nome c'è nell'armadio: "Aggiungi" resta in vista mentre si crea.
      await send(tester, 'T-shirt bianca');
      await tester.tap(find.text('Aggiungi'));
      await tester.pump();
      expect(filled, isEmpty);

      gate!.complete();
      await tester.pumpAndSettle();

      expect(filled.single.name, 'T-shirt bianca');
      expect(filled.single.id, isNot('inventory-tee'));
      expect(
        find.text('Hai aggiunto tutte le copie richieste.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "mentre il Rapid Fire crea l'oggetto, Accetta e Segna da comprare sono "
    'fermi',
    (tester) async {
      await pumpSheet(tester, _slot());
      gate = Completer<void>();

      await send(tester, 'Felpa blu');
      for (final key in ['slot_sheet_accept', 'slot_sheet_to_buy']) {
        expect(
          tester.widget<DsButton>(find.byKey(Key(key))).onPressed,
          isNull,
          reason: key,
        );
      }

      gate!.complete();
      await tester.pumpAndSettle();
      expect(filled.single.name, 'Felpa blu');
      for (final key in ['slot_sheet_accept', 'slot_sheet_to_buy']) {
        expect(
          tester.widget<DsButton>(find.byKey(Key(key))).onPressed,
          isNotNull,
          reason: key,
        );
      }
    },
  );

  testWidgets('"Segna da comprare" chiude il foglio e segna il posto', (
    tester,
  ) async {
    await pumpSheet(tester, _slot());

    await tester.tap(find.byKey(const Key('slot_sheet_to_buy')));
    await tester.pumpAndSettle();

    expect(sheet, findsNothing);
    expect(toBuyCalls, 1);
  });

  testWidgets('Segna da comprare non c\'è per una voce già da comprare', (
    tester,
  ) async {
    await pumpSheet(tester, _slot(toBuy: true));

    expect(find.text('Segna da comprare'), findsNothing);
    expect(find.text('Accetta il suggerimento'), findsOneWidget);
  });

  testWidgets('Accetta il suggerimento chiama onAccept e chiude', (
    tester,
  ) async {
    await pumpSheet(tester, _slot());

    await tester.tap(find.byKey(const Key('slot_sheet_accept')));
    await tester.pumpAndSettle();

    expect(acceptCalls, 1);
    expect(sheet, findsNothing);
  });

  testWidgets('onAccept che fallisce lascia il foglio aperto', (tester) async {
    acceptResult = false;
    await pumpSheet(tester, _slot());

    await tester.tap(find.byKey(const Key('slot_sheet_accept')));
    await tester.pumpAndSettle();

    expect(acceptCalls, 1);
    expect(sheet, findsOneWidget);
    await tester.pump(AppMotion.tapCooldown);
    await tester.tap(find.byKey(const Key('slot_sheet_accept')));
    await tester.pumpAndSettle();
    expect(acceptCalls, 2);
  });

  testWidgets('i bottoni in fondo sono neutri', (tester) async {
    await pumpSheet(tester, _slot());

    for (final key in ['slot_sheet_accept', 'slot_sheet_to_buy']) {
      expect(
        tester.widget<DsButton>(find.byKey(Key(key))).variant,
        DsButtonVariant.neutral,
      );
    }
  });

  testWidgets('onFill che fallisce: la riga non resta e il campo è attivo', (
    tester,
  ) async {
    fillFails = true;
    await pumpSheet(tester, _slot(copies: 1));

    await send(tester, 'Sneakers bianche');
    await tester.pumpAndSettle();

    expect(find.text('Sneakers bianche'), findsNothing);
    expect(find.text('Sneakers ×1'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    expect(sheet, findsOneWidget);
  });
  testWidgets('riaprendo mostra gli oggetti collegati alla richiesta', (
    tester,
  ) async {
    final slot = _slot().copyWith(
      remaining: 2,
      addedItems: {'inventory-tee': 1},
    );
    await pumpSheet(
      tester,
      slot,
      tripItems: [
        TripItem(
          id: 'inventory-tee',
          name: 'T-shirt bianca',
          category: ItemCategory.vestiti,
          quantity: 1,
          originHouseId: 'h1',
        ),
        TripItem(
          id: 'unrelated',
          name: 'Jeans',
          category: ItemCategory.vestiti,
          quantity: 1,
          originHouseId: 'h1',
        ),
      ],
    );
    expect(find.text('T-shirt bianca'), findsOneWidget);
    expect(find.text('Jeans'), findsNothing);
  });
}
