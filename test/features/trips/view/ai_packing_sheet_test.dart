import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pack_log/features/houses/model/house_model.dart';
import 'package:pack_log/features/houses/providers/house_provider.dart';
import 'package:pack_log/features/luggages/model/luggage_model.dart';
import 'package:pack_log/features/luggages/providers/luggage_provider.dart';
import 'package:pack_log/features/trips/model/ai_packing.dart';
import 'package:pack_log/features/trips/model/trip_model.dart';
import 'package:pack_log/features/trips/model/trip_weather.dart';
import 'package:pack_log/features/trips/providers/trip_weather_provider.dart';
import 'package:pack_log/shared/widgets/ds_choice_pill.dart';
import 'package:pack_log/features/trips/view/widgets/ai/ai_packing_sheet.dart';
import 'package:pack_log/shared/theme/app_motion.dart';
import 'package:pack_log/shared/theme/app_theme.dart';
import 'package:pack_log/shared/widgets/ds_button.dart';
import 'package:pack_log/shared/widgets/ds_field.dart';

import '../../../helpers/memory_asset_loader.dart';
import '../../../helpers/catalogo_di_prova.dart';

class _Houses extends HouseNotifier {
  _Houses(this.houses, this.added);
  final List<HouseModel> houses;

  /// Le case create dal foglio.
  final List<HouseModel> added;

  @override
  Future<List<HouseModel>> build() async => houses;

  @override
  Future<void> addHouse(HouseModel model) async {
    added.add(model);
    state = AsyncData([...houses, model]);
  }
}

class _Luggages extends LuggageNotifier {
  _Luggages(this.luggages);
  final List<LuggageModel> luggages;

  @override
  Future<List<LuggageModel>> build() async => luggages;
}

class _Weather extends TripWeatherNotifier {
  @override
  Future<TripWeatherState> build(String tripId) async =>
      const TripWeatherNotAvailable(WeatherUnavailable.past);
}

final _milano = HouseModel(
  id: 'h1',
  name: 'Casa Milano',
  isPrimary: true,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

final _zaino = LuggageModel(
  id: 'l1',
  name: 'Zaino blu',
  sizeType: LuggageSize.smallBackpack,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

TripModel _trip({List<LuggageModel> luggages = const []}) => TripModel(
  id: 'trip-1',
  name: 'Islanda',
  luggages: luggages,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

/// Un piano con le tappe [stops] (chiave, nome, giorni) in fila dal 3 nov.
TripWeatherRequest _plan(
  List<(String, String, int)> stops, {
  Map<String, String> houseIds = const {},
}) {
  var from = DateTime(2026, 11, 3);
  return TripWeatherRequest([
    for (final (key, name, days) in stops)
      () {
        final stop = WeatherStopRequest(
          stopKey: key,
          name: name,
          country: 'Paese',
          lat: 64,
          lon: -21,
          from: from,
          days: days,
          houseId: houseIds[key],
        );
        from = from.add(Duration(days: days));
        return stop;
      }(),
  ]);
}

final _oneStop = _plan([('main', 'Reykjavik', 5)]);
final _twoStops = _plan([('main', 'Islanda', 4), ('olanda', 'Olanda', 4)]);

class _Result {
  bool called = false;
  AiPackingSetup? setup;

  /// Le case che il foglio ha creato.
  final List<HouseModel> added = [];
}

Future<void> _pump(
  WidgetTester tester, {
  required TripWeatherRequest plan,
  required _Result result,
  List<HouseModel> houses = const [],
  List<LuggageModel> luggages = const [],
  List<LuggageModel> tripLuggages = const [],
}) async {
  tester.view.physicalSize = const Size(390, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        houseNotifierProvider.overrideWith(() => _Houses(houses, result.added)),
        luggageNotifierProvider.overrideWith(() => _Luggages(luggages)),
        tripWeatherNotifierProvider('trip-1').overrideWith(_Weather.new),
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
            theme: AppTheme.light,
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () async {
                      final setup = await showAiPackingSheet(
                        context,
                        trip: _trip(luggages: tripLuggages),
                        plan: plan,
                      );
                      result
                        ..called = true
                        ..setup = setup;
                    },
                    child: const Text('apri'),
                  ),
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

Future<void> _tap(WidgetTester tester, String label) async {
  final finder = find.text(label).first;
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

/// Attività e alloggio della tappa mostrata, perché "Prepara" non avvisi.
Future<void> _fill(WidgetTester tester) async {
  await _tap(tester, 'Città e musei');
  await _tap(tester, 'Hotel');
}

/// I DsButton primary del foglio. La regola "un solo arancio" si misura su
/// questi: i neutral sono ammessi.
List<DsButton> _primaryButtons(WidgetTester tester) => tester
    .widgetList<DsButton>(find.byType(DsButton))
    .where((b) => b.variant == DsButtonVariant.primary)
    .toList();

TextStyle _textStyle(WidgetTester tester, String label) =>
    tester.widget<Text>(find.text(label)).style!;

/// Nessun testo, icona, sfondo o interruttore del foglio è arancio. Con
/// [skipDsButton] si escludono i discendenti del bottone in fondo.
void _expectNoPrimaryOutside(
  WidgetTester tester,
  Color primary, {
  bool skipDsButton = false,
}) {
  bool insideButton(Element element) {
    if (!skipDsButton) return false;
    var found = false;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is DsButton) found = true;
      return !found;
    });
    return found;
  }

  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    if (insideButton(find.byWidget(text).evaluate().single)) continue;
    expect(text.style?.color, isNot(primary), reason: 'testo "${text.data}"');
  }
  for (final icon in tester.widgetList<Icon>(find.byType(Icon))) {
    if (insideButton(find.byWidget(icon).evaluate().single)) continue;
    expect(icon.color, isNot(primary), reason: 'icona arancio');
  }
  for (final box in tester.widgetList<Container>(find.byType(Container))) {
    final decoration = box.decoration;
    if (decoration is! BoxDecoration) continue;
    if (insideButton(find.byWidget(box).evaluate().single)) continue;
    expect(decoration.color, isNot(primary), reason: 'sfondo arancio');
    expect(decoration.border?.top.color, isNot(primary), reason: 'bordo');
  }
  for (final switchWidget in tester.widgetList<Switch>(find.byType(Switch))) {
    expect(switchWidget.activeTrackColor, isNot(primary));
    expect(switchWidget.activeThumbColor, isNot(primary));
  }
}

void main() {
  // Attività e alloggi vengono dal catalogo (come in produzione).
  setUp(() => caricaCatalogoDelRepo());
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  group('foglio Valigia con AI', () {
    testWidgets('con una tappa sola niente stepper', (tester) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
        tripLuggages: [_zaino],
      );

      expect(find.textContaining('Tappa 1 di'), findsNothing);
      expect(find.text('Cosa farai?'), findsOneWidget);
      expect(find.text('Avanti: Reykjavik'), findsNothing);
    });

    testWidgets('con una tappa, Immersioni e snorkeling dà diving', (
      tester,
    ) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
        tripLuggages: [_zaino],
      );

      await _tap(tester, 'Immersioni e snorkeling');
      await _tap(tester, 'Hotel');
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.called, isTrue);
      expect(result.setup!.houseId, 'h1');
      expect(result.setup!.luggageId, 'l1');
      expect(result.setup!.stops['main']!.activities, ['diving']);
    });

    testWidgets(
      'il bagaglio preselezionato è il primo del viaggio, non il primo dell elenco',
      (tester) async {
        final trolley = LuggageModel(
          id: 'l2',
          name: 'Trolley',
          sizeType: LuggageSize.smallBackpack,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        );
        final result = _Result();
        await _pump(
          tester,
          plan: _oneStop,
          result: result,
          houses: [_milano],
          // Elenco dell'utente: zaino prima. Viaggio: trolley prima.
          luggages: [_zaino, trolley],
          tripLuggages: [trolley, _zaino],
        );

        await _fill(tester);
        await _tap(tester, 'Prepara la valigia');
        await tester.pumpAndSettle();

        expect(result.setup!.luggageId, 'l2');
      },
    );

    testWidgets('senza bagagli sul viaggio non si preseleziona niente', (
      tester,
    ) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      await _fill(tester);
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.setup!.luggageId, isNull);
      expect(result.setup!.houseId, 'h1');
    });

    testWidgets('con due tappe la seconda parte vuota', (tester) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _twoStops,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      expect(find.text('Tappa 1 di 2 · Islanda'), findsOneWidget);
      await _tap(tester, 'Città e musei');
      await _tap(tester, 'Hotel');
      await _tap(tester, 'Avanti: Olanda');

      expect(find.text('Tappa 2 di 2 · Olanda'), findsOneWidget);
      expect(find.text('Uguale a Islanda'), findsOneWidget);
    });

    testWidgets('Uguale a copia le risposte e scompare', (tester) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _twoStops,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      await _tap(tester, 'Città e musei');
      await _tap(tester, 'Hotel');
      await _tap(tester, 'Avanti: Olanda');
      await _tap(tester, 'Uguale a Islanda');

      expect(find.text('Uguale a Islanda'), findsNothing);
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.called, isTrue);
      expect(result.setup!.stops['olanda']!.activities, ['city']);
      expect(result.setup!.stops['olanda']!.stay, 'hotel');
    });

    testWidgets(
      'con una tappa vuota Prepara avvisa a ogni tocco e non chiude',
      (tester) async {
        final result = _Result();
        await _pump(
          tester,
          plan: _twoStops,
          result: result,
          houses: [_milano],
          luggages: [_zaino],
        );

        await _fill(tester);
        await _tap(tester, 'Avanti: Olanda');
        await _tap(tester, 'Prepara la valigia');

        expect(result.called, isFalse);
        expect(find.textContaining('è ancora da compilare'), findsOneWidget);
        expect(find.text('Compila la tappa'), findsOneWidget);

        // Il secondo tocco non salta l'avviso.
        await _tap(tester, 'Prepara la valigia');
        await tester.pumpAndSettle();

        expect(result.called, isFalse);
        expect(find.textContaining('è ancora da compilare'), findsOneWidget);

        // Completata la tappa, il foglio si chiude.
        await _tap(tester, 'Uguale a Islanda');
        await _tap(tester, 'Prepara la valigia');
        await tester.pumpAndSettle();

        expect(result.called, isTrue);
        expect(result.setup!.stops['main']!.activities, ['city']);
        expect(result.setup!.stops['olanda']!.activities, ['city']);
      },
    );

    testWidgets('con una tappa sola senza attività avvisa e non chiude', (
      tester,
    ) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      await _tap(tester, 'Hotel');
      await _tap(tester, 'Prepara la valigia');
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.called, isFalse);
      expect(find.byKey(const Key('ai_incomplete_warning')), findsOneWidget);
      expect(find.text('Prepara la valigia'), findsOneWidget);

      await _tap(tester, 'Città e musei');
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.called, isTrue);
    });

    testWidgets('con una tappa sola senza alloggio avvisa e non chiude', (
      tester,
    ) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      await _tap(tester, 'Città e musei');
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.called, isFalse);
      expect(find.byKey(const Key('ai_incomplete_warning')), findsOneWidget);
    });

    testWidgets('con una tappa sola l\'avviso dice cosa manca, senza Compila '
        'la tappa', (tester) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      await _tap(tester, 'Prepara la valigia');
      expect(
        find.text('Scegli cosa farai e dove dormi per preparare la valigia.'),
        findsOneWidget,
      );
      expect(find.text('Compila la tappa'), findsNothing);

      await _tap(tester, 'Città e musei');
      // Un secondo "Prepara" entro la pausa del tocco singolo va ignorato.
      await tester.pump(AppMotion.tapCooldown);
      await _tap(tester, 'Prepara la valigia');
      expect(
        find.text('Scegli dove dormi per preparare la valigia.'),
        findsOneWidget,
      );
      expect(find.text('Compila la tappa'), findsNothing);

      await _tap(tester, 'Città e musei');
      await _tap(tester, 'Hotel');
      await tester.pump(AppMotion.tapCooldown);
      await _tap(tester, 'Prepara la valigia');
      expect(
        find.text('Scegli almeno una cosa che farai per preparare la valigia.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'una tappa che è una casa dell\'utente parte con Appartamento',
      (tester) async {
        final result = _Result();
        await _pump(
          tester,
          plan: _plan([('main', 'Reykjavik', 5)], houseIds: {'main': 'h1'}),
          result: result,
          houses: [_milano],
          luggages: [_zaino],
        );

        expect(
          tester
              .widget<DsChoicePill>(
                find.widgetWithText(DsChoicePill, 'Appartamento'),
              )
              .selected,
          isTrue,
        );

        await _tap(tester, 'Città e musei');
        await _tap(tester, 'Prepara la valigia');
        await tester.pumpAndSettle();

        expect(result.called, isTrue);
        expect(result.setup!.stops['main']!.stay, 'apartment');
      },
    );

    testWidgets('l\'alloggio preselezionato si può cambiare', (tester) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _plan([('main', 'Reykjavik', 5)], houseIds: {'main': 'h1'}),
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      await _tap(tester, 'Hotel');
      await _tap(tester, 'Città e musei');
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.setup!.stops['main']!.stay, 'hotel');
    });

    testWidgets('una tappa senza casa non preseleziona l\'alloggio', (
      tester,
    ) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      expect(
        tester
            .widget<DsChoicePill>(
              find.widgetWithText(DsChoicePill, 'Appartamento'),
            )
            .selected,
        isFalse,
      );
    });

    testWidgets('la tappa con casa conserva Uguale a anche con l\'alloggio '
        'preselezionato', (tester) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _plan(
          [('main', 'Islanda', 4), ('olanda', 'Olanda', 4)],
          houseIds: {'olanda': 'h1'},
        ),
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      await _fill(tester);
      await _tap(tester, 'Avanti: Olanda');

      expect(find.text('Uguale a Islanda'), findsOneWidget);
    });

    testWidgets('Compila la tappa porta alla tappa vuota', (tester) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _twoStops,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      await _tap(tester, 'Città e musei');
      await _tap(tester, 'Hotel');
      await _tap(tester, 'Avanti: Olanda');
      await _tap(tester, 'Indietro');
      expect(find.text('Tappa 1 di 2 · Islanda'), findsOneWidget);
      await _tap(tester, 'Avanti: Olanda');
      await _tap(tester, 'Prepara la valigia');
      await _tap(tester, 'Compila la tappa');

      expect(find.text('Tappa 2 di 2 · Olanda'), findsOneWidget);
      expect(find.textContaining('è ancora da compilare'), findsNothing);
      expect(result.called, isFalse);
    });

    testWidgets(
      'Indietro tiene le pillole della tappa 1; la tappa 2 vuota avvisa e '
      'offre Uguale a',
      (tester) async {
        final result = _Result();
        await _pump(
          tester,
          plan: _twoStops,
          result: result,
          houses: [_milano],
          luggages: [_zaino],
        );

        await _tap(tester, 'Città e musei');
        await _tap(tester, 'Hotel');
        await _tap(tester, 'Avanti: Olanda');
        await _tap(tester, 'Indietro');

        expect(find.text('Tappa 1 di 2 · Islanda'), findsOneWidget);
        expect(
          tester
              .widget<DsChoicePill>(
                find.widgetWithText(DsChoicePill, 'Città e musei'),
              )
              .selected,
          isTrue,
        );
        expect(
          tester
              .widget<DsChoicePill>(find.widgetWithText(DsChoicePill, 'Hotel'))
              .selected,
          isTrue,
        );

        await _tap(tester, 'Avanti: Olanda');
        await _tap(tester, 'Prepara la valigia');

        expect(result.called, isFalse);
        expect(
          find.textContaining('Olanda è ancora da compilare'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('ai_incomplete_warning')),
            matching: find.text('Uguale a Islanda'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('senza case c\'è il campo Casa e Prepara la crea', (
      tester,
    ) async {
      final result = _Result();
      await _pump(tester, plan: _oneStop, result: result, luggages: [_zaino]);

      expect(find.text('Casa di partenza'), findsOneWidget);
      expect(find.text('Da quale casa prendi i vestiti'), findsNothing);
      expect(
        tester
            .widget<DsTextField>(find.byKey(const Key('ai_house_name')))
            .controller!
            .text,
        'Casa',
      );

      await _fill(tester);
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.called, isTrue);
      expect(result.added, hasLength(1));
      expect(result.added.single.name, 'Casa');
      expect(result.setup!.houseId, result.added.single.id);
      expect(result.setup!.houseId, isNotEmpty);
    });

    testWidgets('la casa creata prende il nome scritto; vuoto, Casa', (
      tester,
    ) async {
      final result = _Result();
      await _pump(tester, plan: _oneStop, result: result, luggages: [_zaino]);

      await tester.enterText(
        find.byKey(const Key('ai_house_name')),
        'Bilocale',
      );
      await _fill(tester);
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.added.single.name, 'Bilocale');

      final empty = _Result();
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, plan: _oneStop, result: empty, luggages: [_zaino]);
      await tester.enterText(find.byKey(const Key('ai_house_name')), '  ');
      await _fill(tester);
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(empty.added.single.name, 'Casa');
    });

    testWidgets('senza case e con la tappa incompleta non crea la casa', (
      tester,
    ) async {
      final result = _Result();
      await _pump(tester, plan: _oneStop, result: result, luggages: [_zaino]);

      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.called, isFalse);
      expect(result.added, isEmpty);
      expect(find.byKey(const Key('ai_incomplete_warning')), findsOneWidget);
    });

    testWidgets('con una casa si sceglie come prima, senza il campo', (
      tester,
    ) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
      );

      expect(find.text('Da quale casa prendi i vestiti'), findsOneWidget);
      expect(find.text('Casa di partenza'), findsNothing);
      expect(find.byKey(const Key('ai_house_name')), findsNothing);

      await _fill(tester);
      await _tap(tester, 'Prepara la valigia');
      await tester.pumpAndSettle();

      expect(result.added, isEmpty);
      expect(result.setup!.houseId, 'h1');
    });

    testWidgets('il solo arancio è Prepara la valigia', (tester) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _twoStops,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
        tripLuggages: [_zaino],
      );
      final primary = Theme.of(
        tester.element(find.byType(Scaffold)),
      ).colorScheme.primary;

      // Primo passo: nessun DsButton primary nel foglio, e Avanti non è
      // arancio. Avanti è neutral, quindi un DsButton è ammesso.
      expect(_primaryButtons(tester), isEmpty);
      expect(find.text('Avanti: Olanda'), findsOneWidget);
      _expectNoPrimaryOutside(tester, primary);
      expect(_textStyle(tester, 'Avanti: Olanda').color, isNot(primary));

      // Ultimo passo: un solo DsButton primary, "Prepara la valigia". I
      // neutral sono ammessi accanto.
      await _tap(tester, 'Avanti: Olanda');
      final primaries = _primaryButtons(tester);
      expect(primaries, hasLength(1));
      expect(primaries.single.label, 'Prepara la valigia');
      expect(find.text('Prepara la valigia'), findsOneWidget);
      _expectNoPrimaryOutside(tester, primary, skipDsButton: true);
    });

    testWidgets('con una tappa l unico DsButton è Prepara la valigia', (
      tester,
    ) async {
      final result = _Result();
      await _pump(
        tester,
        plan: _oneStop,
        result: result,
        houses: [_milano],
        luggages: [_zaino],
        tripLuggages: [_zaino],
      );
      final primary = Theme.of(
        tester.element(find.byType(Scaffold)),
      ).colorScheme.primary;

      expect(find.byType(DsButton), findsOneWidget);
      expect(find.text('Prepara la valigia'), findsOneWidget);
      _expectNoPrimaryOutside(tester, primary, skipDsButton: true);
    });
  });
}
