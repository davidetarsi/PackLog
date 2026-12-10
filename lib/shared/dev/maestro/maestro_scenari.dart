import '../../../features/houses/model/house_model.dart';
import '../../../features/items/model/item_model.dart';
import '../../../features/trips/model/ai_packing.dart';
import '../../../features/trips/model/trip_model.dart';
import '../../model/location_suggestion_model.dart';

/// Gli scenari che i flussi Maestro preparano con
/// `packlog-dev://app/maestro/prepara?scenario=<nome>` (solo build DEV).
///
/// Tutto ciò che uno scenario crea ha il nome che inizia con
/// [kPrefissoMaestro]: `packlog-dev://app/maestro/pulisci` toglie quello e
/// nient'altro (vedi [daPulire]).
const kPrefissoMaestro = 'Maestro · ';

const kScenariMaestro = [
  'casa',
  'valigia',
  'valigia_vuota',
  'casa_di_arrivo',
  'nomi_inglesi',
];

/// Cosa crea uno scenario: case, oggetti delle case e al più un viaggio.
class PianoMaestro {
  const PianoMaestro({
    required this.abitazioni,
    required this.oggetti,
    this.viaggio,
  });

  final List<HouseModel> abitazioni;
  final List<ItemModel> oggetti;
  final TripModel? viaggio;
}

/// I vestiti di una casa: nome e copie.
typedef _Armadio = List<(String, int)>;

const _armadioItaliano = <(String, int)>[
  ('T-shirt', 5),
  ('Jeans', 2),
  ('Felpa', 1),
  ('Calzini', 7),
  ('Mutande', 7),
  ('Pigiama', 1),
  ('Sneakers', 1),
];

/// Lo stesso armadio con i nomi in inglese.
const _armadioInglese = <(String, int)>[
  ('T-shirt', 5),
  ('Jeans', 2),
  ('Hoodie', 1),
  ('Socks', 7),
  ('Underwear', 7),
  ('Pyjamas', 1),
  ('Sneakers', 1),
];

/// Quello che c'è già nella casa di arrivo.
const _armadioArrivo = <(String, int)>[
  ('T-shirt', 3),
  ('Calzini', 4),
  ('Pigiama', 1),
];

LocationSuggestionModel _luogo(String citta, double lat, double lon) =>
    LocationSuggestionModel(
      placeId: 'maestro-$citta',
      displayName: '$citta, Italia',
      name: citta,
      city: citta,
      country: 'Italia',
      lat: lat,
      lon: lon,
    );

final _torino = _luogo('Torino', 45.0703, 7.6869);
final _milano = _luogo('Milano', 45.4642, 9.19);
final _roma = _luogo('Roma', 41.9028, 12.4964);

/// Il piano di [scenario], o `null` se lo scenario non esiste. [oggi] fissa
/// le date (partenza fra una settimana, tre notti), [nuovoId] gli id.
PianoMaestro? pianoMaestro(
  String scenario, {
  required DateTime oggi,
  required String Function() nuovoId,
}) {
  final giorno = DateTime(oggi.year, oggi.month, oggi.day);
  final oggetti = <ItemModel>[];

  HouseModel casa(
    String nome,
    LocationSuggestionModel luogo,
    _Armadio armadio,
  ) {
    final house = HouseModel(
      id: nuovoId(),
      name: '$kPrefissoMaestro$nome',
      location: luogo,
      createdAt: oggi,
      updatedAt: oggi,
    );
    for (final (nome, copie) in armadio) {
      oggetti.add(
        ItemModel(
          id: nuovoId(),
          houseId: house.id,
          name: nome,
          category: ItemCategory.vestiti,
          quantity: copie,
          createdAt: oggi,
          updatedAt: oggi,
        ),
      );
    }
    return house;
  }

  TripModel viaggio(HouseModel partenza, {HouseModel? arrivo}) => TripModel(
    id: nuovoId(),
    name: '${kPrefissoMaestro}Viaggio',
    departureDateTime: giorno.add(const Duration(days: 7, hours: 9)),
    returnDateTime: giorno.add(const Duration(days: 10, hours: 18)),
    destinationHouseId: arrivo?.id,
    destinationLocation: arrivo == null
        ? _roma
        : LocationSuggestionModel(placeId: '', displayName: arrivo.name),
    aiSetup: AiPackingSetup(houseId: partenza.id),
    createdAt: oggi,
    updatedAt: oggi,
  );

  switch (scenario) {
    case 'casa':
      final c = casa('Casa', _torino, _armadioItaliano);
      return PianoMaestro(abitazioni: [c], oggetti: oggetti);
    case 'valigia':
      final partenza = casa('Partenza', _torino, _armadioItaliano);
      return PianoMaestro(
        abitazioni: [partenza],
        oggetti: oggetti,
        viaggio: viaggio(partenza),
      );
    case 'valigia_vuota':
      final partenza = casa('Partenza', _torino, const []);
      return PianoMaestro(
        abitazioni: [partenza],
        oggetti: oggetti,
        viaggio: viaggio(partenza),
      );
    case 'casa_di_arrivo':
      final partenza = casa('Partenza', _torino, _armadioItaliano);
      final arrivo = casa('Arrivo', _milano, _armadioArrivo);
      return PianoMaestro(
        abitazioni: [partenza, arrivo],
        oggetti: oggetti,
        viaggio: viaggio(partenza, arrivo: arrivo),
      );
    case 'nomi_inglesi':
      final partenza = casa('Partenza', _torino, _armadioInglese);
      return PianoMaestro(
        abitazioni: [partenza],
        oggetti: oggetti,
        viaggio: viaggio(partenza),
      );
  }
  return null;
}

/// Gli id da togliere: case e viaggi il cui nome inizia con [kPrefissoMaestro].
({List<String> abitazioni, List<String> viaggi}) daPulire({
  required List<HouseModel> abitazioni,
  required List<TripModel> viaggi,
}) => (
  abitazioni: [
    for (final casa in abitazioni)
      if (casa.name.startsWith(kPrefissoMaestro)) casa.id,
  ],
  viaggi: [
    for (final viaggio in viaggi)
      if (viaggio.name.startsWith(kPrefissoMaestro)) viaggio.id,
  ],
);
