import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/features/kits/model/kit_model.dart';
import 'package:pack_log/features/luggages/model/luggage_model.dart';
import 'package:pack_log/features/trips/model/ai_packing.dart';
import 'package:pack_log/features/trips/model/pack_trip_request.dart';
import 'package:pack_log/features/trips/model/trip_weather.dart';

WeatherStopRequest _stop(
  String key,
  String name,
  DateTime from,
  int days, {
  double lat = 38.7,
  double lon = -9.1,
  String? houseId,
}) => WeatherStopRequest(
  stopKey: key,
  name: name,
  country: 'Portogallo',
  lat: lat,
  lon: lon,
  from: from,
  days: days,
  houseId: houseId,
);

final _onePlacePlan = TripWeatherRequest([
  _stop(kMainStopKey, 'Lisbona', DateTime(2026, 10, 30), 6),
]);

final _twoPlacesPlan = TripWeatherRequest([
  _stop(kMainStopKey, 'Lisbona', DateTime(2026, 10, 30), 3),
  _stop('leg1', 'Sintra', DateTime(2026, 11, 2), 3, lat: 38.8, lon: -9.4),
]);

// A, B, di nuovo A: il luogo A è una tappa sola del foglio.
final _abaPlan = TripWeatherRequest([
  _stop(kMainStopKey, 'Lisbona', DateTime(2026, 10, 30), 2),
  _stop('leg1', 'Sintra', DateTime(2026, 11, 1), 2, lat: 38.8, lon: -9.4),
  _stop(kMainStopKey, 'Lisbona', DateTime(2026, 11, 3), 2),
]);

LuggageModel _luggage({
  LuggageSize size = LuggageSize.cabinBaggage,
  String name = 'Trolley',
  int? liters,
}) => LuggageModel(
  id: 'l1',
  name: name,
  sizeType: size,
  volumeLiters: liters,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  final cabin = _luggage();

  group('packTripBody', () {
    test('kit nel corpo: id, attivita, mezzi e oggetti con le copie', () {
      final kit = KitModel(
        id: 'k1',
        houseId: 'h1',
        name: 'Sci',
        activities: const ['ski'],
        transports: const ['car'],
        items: const [
          KitItem(id: 'r1', kitId: 'k1', itemId: 'i1', copies: 2),
          KitItem(id: 'r2', kitId: 'k1', itemId: 'i2'),
        ],
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );

      final body = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: 'h1',
        language: 'it',
        kits: [kit],
      );

      expect(body['kit'], [
        {
          'id': 'k1',
          'attivita': ['ski'],
          'mezzi': ['car'],
          'oggetti': [
            {'item_id': 'i1', 'copie': 2},
            {'item_id': 'i2', 'copie': 1},
          ],
        },
      ]);
    });

    test('kit: le copie oltre 99 si portano a 99', () {
      final kit = KitModel(
        id: 'k1',
        houseId: 'h1',
        name: 'Scorte',
        items: const [
          KitItem(id: 'r1', kitId: 'k1', itemId: 'i1', copies: 150),
          KitItem(id: 'r2', kitId: 'k1', itemId: 'i2', copies: 99),
        ],
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );

      final body = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: 'h1',
        language: 'it',
        kits: [kit],
      );

      expect(body['kit'], [
        {
          'id': 'k1',
          'attivita': <String>[],
          'mezzi': <String>[],
          'oggetti': [
            {'item_id': 'i1', 'copie': 99},
            {'item_id': 'i2', 'copie': 99},
          ],
        },
      ]);
    });

    test('kit: al massimo 50 kit e 50 oggetti per kit, i primi', () {
      final kits = [
        for (var k = 0; k < 55; k++)
          KitModel(
            id: 'k$k',
            houseId: 'h1',
            name: 'Kit $k',
            items: [
              for (var i = 0; i < 60; i++)
                KitItem(id: 'r$k-$i', kitId: 'k$k', itemId: 'i$i'),
            ],
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
      ];

      final body = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: 'h1',
        language: 'it',
        kits: kits,
      );

      final sent = body['kit'] as List;
      expect(sent, hasLength(50));
      expect((sent.first as Map)['id'], 'k0');
      expect((sent.last as Map)['id'], 'k49');
      final items = (sent.first as Map)['oggetti'] as List;
      expect(items, hasLength(50));
      expect((items.last as Map)['item_id'], 'i49');
    });

    test('senza kit niente campo kit', () {
      final body = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: 'h1',
        language: 'it',
      );
      expect(body.containsKey('kit'), isFalse);
    });

    test('packTripBody mette mezzi', () {
      final body = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: 'h1',
        language: 'it',
        transports: const ['plane', 'train'],
      );
      expect((body['trip'] as Map)['mezzi'], ['plane', 'train']);
    });

    test('senza mezzi niente campo', () {
      final body = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: 'h1',
        language: 'it',
      );
      expect((body['trip'] as Map).containsKey('mezzi'), isFalse);
    });

    test('la lingua: italiano o inglese, le altre diventano inglese', () {
      String? lang(String language) => packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: 'h1',
        language: language,
      )['lang'];
      expect(lang('it'), 'it');
      expect(lang('en'), 'en');
      expect(lang('de'), 'en');
    });

    test('una tappa sola: destinazione e campi di viaggio, mai tappe', () {
      final body = packTripBody(
        plan: _onePlacePlan,
        setup: AiPackingSetup(
          stops: {
            kMainStopKey: const AiStopAnswers(
              activities: ['diving', 'sea'],
              stay: 'hotel',
              washer: true,
            ),
          },
        ),
        houseId: 'h1',
        language: 'it',
        luggage: cabin,
      );
      expect(body['house_id'], 'h1');
      expect(body['lang'], 'it');
      expect(body['posti'], isTrue);
      final trip = body['trip'] as Map<String, dynamic>;
      expect(trip.containsKey('tappe'), isFalse);
      expect(trip['data_inizio'], '2026-10-30');
      expect(trip['giorni'], 6);
      expect(trip['destinazione'], {
        'nome': 'Lisbona',
        'paese': 'Portogallo',
        'lat': 38.7,
        'lon': -9.1,
      });
      // Id del catalogo: la funzione li traduce nei testi del generatore.
      expect(trip['attivita'], ['diving', 'sea']);
      expect(trip['alloggio'], 'hotel');
      expect(trip['lavatrice'], true);
      expect(trip['bagaglio'], 'trolley cabina');
    });

    test('una tappa senza risposte: niente alloggio, lavatrice spenta', () {
      final body = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: 'h1',
        language: 'it',
      );
      final trip = body['trip'] as Map<String, dynamic>;
      expect(trip.containsKey('alloggio'), isFalse);
      expect(trip.containsKey('bagaglio'), isFalse);
      expect(trip['attivita'], isEmpty);
      expect(trip['lavatrice'], false);
    });

    test('due tappe: risposte per tappa', () {
      final body = packTripBody(
        plan: _twoPlacesPlan,
        setup: const AiPackingSetup(
          stops: {
            kMainStopKey: AiStopAnswers(
              activities: ['sea'],
              stay: 'hotel',
              washer: false,
            ),
            'leg1': AiStopAnswers(
              activities: ['city'],
              stay: 'apartment',
              washer: true,
            ),
          },
        ),
        houseId: 'h1',
        language: 'it',
        luggage: cabin,
      );
      final trip = body['trip'] as Map<String, dynamic>;
      expect(trip['data_inizio'], '2026-10-30');
      expect(trip.containsKey('destinazione'), isFalse);
      expect(trip.containsKey('giorni'), isFalse);
      expect(trip.containsKey('alloggio'), isFalse);
      expect(trip['bagaglio'], 'trolley cabina');
      final tappe = trip['tappe'] as List;
      expect(tappe, hasLength(2));
      expect(tappe[0], {
        'nome': 'Lisbona',
        'paese': 'Portogallo',
        'lat': 38.7,
        'lon': -9.1,
        'giorni': 3,
        'attivita': ['sea'],
        'alloggio': 'hotel',
        'lavatrice': false,
      });
      expect(tappe[1]['attivita'], ['city']);
      expect(tappe[1]['alloggio'], 'apartment');
      expect(tappe[1]['lavatrice'], true);
    });

    test('stesso luogo in due periodi: una voce per periodo, con la sua '
        'risposta', () {
      final body = packTripBody(
        plan: _abaPlan,
        setup: const AiPackingSetup(
          stops: {
            kMainStopKey: AiStopAnswers(activities: ['city'], stay: 'hotel'),
          },
        ),
        houseId: 'h1',
        language: 'it',
      );
      final tappe = (body['trip'] as Map<String, dynamic>)['tappe'] as List;
      expect(tappe.map((t) => (t as Map)['giorni']), [2, 2, 2]);
      expect(tappe[2]['attivita'], ['city']);
      expect(tappe[2]['alloggio'], 'hotel');
    });

    test('la chiave di una tappa sola resta la meta, non una tappa', () {
      expect(aiStopsOf(_onePlacePlan).map((s) => s.key), [kMainStopKey]);
    });

    test('attivita senza doppioni, nell\'ordine delle risposte', () {
      final body = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(
          stops: {
            kMainStopKey: AiStopAnswers(
              activities: ['diving', 'sea', 'diving'],
              stay: 'hotel',
            ),
          },
        ),
        houseId: 'h1',
        language: 'it',
      );
      final trip = body['trip'] as Map<String, dynamic>;
      expect(trip['attivita'], ['diving', 'sea']);
    });

    test(
      'attività e alloggi come id, anche quelli disattivati nel catalogo',
      () {
        final body = packTripBody(
          plan: _onePlacePlan,
          setup: const AiPackingSetup(
            stops: {
              kMainStopKey: AiStopAnswers(
                activities: ['city', 'evenings', 'formal_dinner'],
                stay: 'friends',
              ),
            },
          ),
          houseId: 'h1',
          language: 'it',
        );
        final trip = body['trip'] as Map<String, dynamic>;
        expect(trip['attivita'], ['city', 'evenings', 'formal_dinner']);
        expect(trip['alloggio'], 'friends');
      },
    );
  });

  group('aiStopsOf', () {
    test('una voce per chiave, nell\'ordine di comparsa, giorni sommati', () {
      final stops = aiStopsOf(_abaPlan);
      expect(stops.map((s) => s.key), [kMainStopKey, 'leg1']);
      expect(stops.map((s) => s.name), ['Lisbona', 'Sintra']);
      expect(stops.map((s) => s.days), [4, 2]);
    });
  });

  group('luggageDescription', () {
    test('zaino: litri della taglia', () {
      expect(
        luggageDescription(_luggage(size: LuggageSize.smallBackpack)),
        'zaino da 20 litri',
      );
    });

    test('taglie standard in parole', () {
      expect(
        luggageDescription(_luggage(size: LuggageSize.cabinBaggage)),
        'trolley cabina',
      );
      expect(
        luggageDescription(_luggage(size: LuggageSize.holdBaggage)),
        'valigia grande',
      );
    });

    test('personalizzato: nome e litri, o solo nome', () {
      expect(
        luggageDescription(
          _luggage(size: LuggageSize.custom, name: 'Borsa rossa', liters: 35),
        ),
        'Borsa rossa da 35 litri',
      );
      expect(
        luggageDescription(
          _luggage(size: LuggageSize.custom, name: 'Borsa rossa'),
        ),
        'Borsa rossa',
      );
    });

    test('tagliato a 80 caratteri', () {
      final text = luggageDescription(
        _luggage(size: LuggageSize.custom, name: 'a' * 200),
      );
      expect(text, isNotNull);
      expect(text!.length, lessThanOrEqualTo(80));
    });

    test('senza bagaglio: null', () {
      expect(luggageDescription(null), isNull);
    });
  });

  group('caseLungo', () {
    const genitori = 'h-genitori', milano = 'h-milano';
    const mie = {genitori: 'Casa dei genitori', milano: 'Milano'};
    final d = DateTime(2026, 12, 20);

    test('viaggio verso i genitori: la casa dalla prima tappa', () {
      final plan = TripWeatherRequest([
        _stop(kMainStopKey, 'Genitori', d, 10, houseId: genitori),
      ]);
      expect(caseLungo(plan: plan, packingHouseId: milano, myHouses: mie), [
        {'house_id': genitori, 'nome': 'Casa dei genitori', 'dalla_tappa': 0},
      ]);
    });

    test('si parte dai genitori: la casa di partenza non conta', () {
      final plan = TripWeatherRequest([
        _stop(kMainStopKey, 'Genitori', d, 10, houseId: genitori),
      ]);
      expect(
        caseLungo(plan: plan, packingHouseId: genitori, myHouses: mie),
        isEmpty,
      );
    });

    test('Roma e poi genitori: dalla tappa 1', () {
      final plan = TripWeatherRequest([
        _stop(kMainStopKey, 'Roma', d, 2),
        _stop(
          'leg1',
          'Genitori',
          d.add(const Duration(days: 2)),
          8,
          houseId: genitori,
        ),
      ]);
      expect(caseLungo(plan: plan, packingHouseId: milano, myHouses: mie), [
        {'house_id': genitori, 'nome': 'Casa dei genitori', 'dalla_tappa': 1},
      ]);
    });

    test('genitori, montagna, genitori: una voce sola, dalla prima tappa', () {
      final plan = TripWeatherRequest([
        _stop(kMainStopKey, 'Genitori', d, 5, houseId: genitori),
        _stop('leg1', 'Cortina', d.add(const Duration(days: 5)), 3),
        _stop(
          kMainStopKey,
          'Genitori',
          d.add(const Duration(days: 8)),
          4,
          houseId: genitori,
        ),
      ]);
      expect(caseLungo(plan: plan, packingHouseId: milano, myHouses: mie), [
        {'house_id': genitori, 'nome': 'Casa dei genitori', 'dalla_tappa': 0},
      ]);
    });

    test('una casa che non e\' tra le mie non conta', () {
      final plan = TripWeatherRequest([
        _stop(kMainStopKey, 'Amici', d, 3, houseId: 'h-altri'),
      ]);
      expect(
        caseLungo(plan: plan, packingHouseId: milano, myHouses: mie),
        isEmpty,
      );
    });

    test('il nome della casa si taglia come i nomi delle tappe', () {
      final lungo = 'Casa ' * 30;
      final plan = TripWeatherRequest([
        _stop(kMainStopKey, 'Genitori', d, 10, houseId: genitori),
      ]);
      final case_ = caseLungo(
        plan: plan,
        packingHouseId: milano,
        myHouses: {genitori: lungo},
      );
      expect((case_.single['nome']! as String).length, lessThanOrEqualTo(80));
    });

    test('packTripBody: case_lungo solo se ci sono case', () {
      final senza = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: milano,
        language: 'it',
      );
      expect(senza.containsKey('case_lungo'), isFalse);
      final case_ = [
        {'house_id': genitori, 'nome': 'Casa dei genitori', 'dalla_tappa': 0},
      ];
      final con = packTripBody(
        plan: _onePlacePlan,
        setup: const AiPackingSetup(),
        houseId: milano,
        language: 'it',
        caseLungo: case_,
      );
      expect(con['case_lungo'], case_);
    });
  });
}
