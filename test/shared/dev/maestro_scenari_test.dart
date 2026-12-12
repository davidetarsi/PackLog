import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/features/houses/model/house_model.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/trips/model/trip_model.dart';
import 'package:pack_log/shared/dev/maestro/maestro_scenari.dart';

void main() {
  final oggi = DateTime(2026, 12, 10, 15, 30);
  var n = 0;
  String id() => 'id-${n++}';

  PianoMaestro piano(String scenario) =>
      pianoMaestro(scenario, oggi: oggi, nuovoId: id)!;

  List<String> nomiDi(PianoMaestro p, HouseModel casa) => [
    for (final item in p.oggetti)
      if (item.houseId == casa.id) item.name,
  ];

  test('uno scenario sconosciuto non prepara niente', () {
    expect(pianoMaestro('boh', oggi: oggi, nuovoId: id), isNull);
  });

  test('tutto ciò che si crea ha il nome che la pulizia riconosce', () {
    for (final scenario in kScenariMaestro) {
      final p = piano(scenario);
      for (final casa in p.abitazioni) {
        expect(casa.name, startsWith(kPrefissoMaestro), reason: scenario);
        expect(casa.location?.lat, isNotNull, reason: scenario);
        expect(casa.location?.lon, isNotNull, reason: scenario);
      }
      if (p.viaggio != null) {
        expect(p.viaggio!.name, startsWith(kPrefissoMaestro));
      }
      for (final item in p.oggetti) {
        expect(p.abitazioni.map((c) => c.id), contains(item.houseId));
        // Senza scheda: la scrive item-metadata dal nome, come per chi scrive.
        expect(item.aiMetadata, isNull);
      }
    }
  });

  test('casa: una casa con vestiti, nessun viaggio', () {
    final p = piano('casa');
    expect(p.abitazioni, hasLength(1));
    expect(p.viaggio, isNull);
    expect(nomiDi(p, p.abitazioni.single), isNotEmpty);
  });

  test(
    'valigia: viaggio futuro da una casa con vestiti, la casa già scelta',
    () {
      final p = piano('valigia');
      final partenza = p.abitazioni.single;
      final viaggio = p.viaggio!;
      expect(nomiDi(p, partenza), contains('Pigiama'));
      expect(viaggio.aiSetup?.houseId, partenza.id);
      expect(viaggio.departureDateTime!.isAfter(oggi), isTrue);
      expect(
        viaggio.returnDateTime!.isAfter(viaggio.departureDateTime!),
        isTrue,
      );
      expect(viaggio.destinationHouseId, isNull);
      expect(viaggio.destinationLocation?.lat, isNotNull);
      expect(viaggio.legs, isEmpty);
    },
  );

  test('valigia_vuota: la casa di partenza non ha oggetti', () {
    final p = piano('valigia_vuota');
    expect(p.oggetti, isEmpty);
    expect(p.viaggio!.aiSetup?.houseId, p.abitazioni.single.id);
  });

  test('casa_di_arrivo: si dorme in una seconda casa che ha dei vestiti', () {
    final p = piano('casa_di_arrivo');
    expect(p.abitazioni, hasLength(2));
    final viaggio = p.viaggio!;
    final partenza = p.abitazioni.firstWhere(
      (c) => c.id == viaggio.aiSetup!.houseId,
    );
    final arrivo = p.abitazioni.firstWhere((c) => c.id != partenza.id);
    expect(viaggio.destinationHouseId, arrivo.id);
    expect(nomiDi(p, arrivo), contains('T-shirt'));
    expect(nomiDi(p, partenza), contains('T-shirt'));
  });

  test('nomi_inglesi: pigiama, calze e intimo scritti in inglese', () {
    final p = piano('nomi_inglesi');
    final nomi = nomiDi(p, p.abitazioni.single);
    expect(nomi, containsAll(['Pyjamas', 'Socks', 'Underwear']));
    expect(nomi, isNot(contains('Pigiama')));
    expect(p.oggetti.every((i) => i.category == ItemCategory.vestiti), isTrue);
  });

  group('daPulire', () {
    HouseModel casa(String id, String nome) =>
        HouseModel(id: id, name: nome, createdAt: oggi, updatedAt: oggi);
    TripModel viaggio(String id, String nome) =>
        TripModel(id: id, name: nome, createdAt: oggi, updatedAt: oggi);

    test('prende solo ciò che inizia con il prefisso', () {
      final scelta = daPulire(
        abitazioni: [
          casa('a', '${kPrefissoMaestro}Partenza'),
          casa('b', 'Casa Maestro'),
          casa('c', 'Maestro'),
          casa('d', 'Casa Milano'),
        ],
        viaggi: [
          viaggio('t1', '${kPrefissoMaestro}Viaggio'),
          viaggio('t2', 'Maestro di sci'),
        ],
      );
      expect(scelta.abitazioni, ['a']);
      expect(scelta.viaggi, ['t1']);
    });
  });
}
