import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/core/catalog/catalog.dart';
import 'package:pack_log/core/catalog/catalog_store.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/trips/model/ai_packing.dart';
import 'package:pack_log/features/trips/view/widgets/ai/already_there_section.dart';
import 'package:pack_log/shared/theme/app_motion.dart';
import 'package:pack_log/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../helpers/catalogo_di_prova.dart';
import '../../../../../helpers/memory_asset_loader.dart';

const _maglie = AiAlreadyThere(
  houseId: 'hg',
  houseName: 'Casa dei genitori',
  type: 'capo:T-Shirt',
  copies: 2,
  itemId: 'i1',
);
const _giacca = AiAlreadyThere(
  houseId: 'hm',
  houseName: 'Casa al mare',
  type: 'capo:Ski Jacket',
  copies: 1,
  slot: AiSlot(
    id: 'u-giacca',
    type: 'Ski Jacket',
    category: ItemCategory.vestiti,
    level: AiSlotLevel.useful,
    name: 'Giacca da sci',
    copies: 1,
    remaining: 1,
    addLabel: 'Aggiungi',
  ),
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => caricaCatalogoDelRepo());
  tearDown(() => CatalogStore.set(Catalog.vuoto));

  Future<List<AiAlreadyThere>> pump(
    WidgetTester tester, {
    List<AiAlreadyThere> entries = const [_maglie, _giacca],
  }) async {
    final presi = <AiAlreadyThere>[];
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('it', 'IT'), Locale('en', 'US')],
        path: 'assets/translations',
        assetLoader: MemoryAssetLoader(readAppTranslations()),
        fallbackLocale: const Locale('en', 'US'),
        startLocale: const Locale('it', 'IT'),
        saveLocale: false,
        child: Builder(
          builder: (context) => MaterialApp(
            theme: AppTheme.light,
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: Scaffold(
              body: SingleChildScrollView(
                child: AlreadyThereSection(
                  entries: entries,
                  names: const {'i1': 'T-shirt bianca', 'i2': 'T-shirt nera'},
                  onBringAnyway: (e) async => presi.add(e),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return presi;
  }

  testWidgets('un gruppo per casa, con nome, copie e Portalo comunque', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text("Ce l'hai già a Casa dei genitori"), findsOneWidget);
    expect(find.text("Ce l'hai già a Casa al mare"), findsOneWidget);
    expect(find.text('T-shirt bianca ×2'), findsOneWidget);
    expect(find.text('Giacca da sci'), findsOneWidget);
    expect(find.text('Portalo comunque'), findsNWidgets(2));
  });

  testWidgets('Portalo comunque: un tocco solo anche con il doppio tocco', (
    tester,
  ) async {
    final presi = await pump(tester);
    final bottone = find.text('Portalo comunque').first;
    await tester.tap(bottone);
    await tester.tap(bottone);
    await tester.pump(AppMotion.tapCooldown);
    expect(presi, [_maglie]);
  });

  testWidgets('due T-shirt diverse nella stessa casa: due righe', (
    tester,
  ) async {
    await pump(
      tester,
      entries: [
        _maglie,
        _maglie.copyWith(itemId: 'i2', copies: 1),
      ],
    );
    expect(tester.takeException(), isNull);
    expect(find.text('T-shirt bianca ×2'), findsOneWidget);
    expect(find.text('T-shirt nera'), findsOneWidget);
  });

  testWidgets("senza nome noto: il tipo del catalogo, non la chiave grezza", (
    tester,
  ) async {
    await pump(
      tester,
      entries: [
        // L'oggetto non è più nella casa di partenza: il nome non c'è.
        _maglie.copyWith(itemId: 'i9'),
        _giacca.copyWith(slot: null),
      ],
    );
    expect(find.text('T-shirt ×2'), findsOneWidget);
    expect(find.text('Giacca da sci'), findsOneWidget);
    expect(find.textContaining('capo:'), findsNothing);
  });

  testWidgets("tipo che il catalogo non ha: la parte dopo i due punti", (
    tester,
  ) async {
    await pump(
      tester,
      entries: [
        _maglie.copyWith(type: 'ess:igiene', itemId: null, copies: 1),
        _maglie.copyWith(type: 'capo:Gilet nuovo', itemId: null, copies: 1),
      ],
    );
    expect(find.text('Igiene'), findsOneWidget);
    expect(find.text('Gilet nuovo'), findsOneWidget);
    expect(find.textContaining(':'), findsNothing);
  });
}
