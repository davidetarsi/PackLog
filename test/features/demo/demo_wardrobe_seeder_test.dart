import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pack_log/features/demo/demo_wardrobe_seeder.dart';
import 'package:pack_log/features/houses/model/house_model.dart';
import 'package:pack_log/features/houses/repositories/house_repository.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Repository finto in memoria: ricorda le case create e può fallire alla
/// n-esima creazione.
class _Houses extends Mock implements HouseRepository {
  final created = <(HouseModel, List<ItemModel>)>[];
  int? failOn;

  @override
  Future<List<HouseModel>> getAllHouses() async => [
    for (final (house, _) in created) house,
  ];

  @override
  Future<String> createHouseWithItems(
    HouseModel house,
    List<ItemModel> items,
  ) async {
    // Lascia passare un giro di eventi: due chiamate insieme si
    // sovrappongono davvero.
    await Future<void>.delayed(Duration.zero);
    if (failOn == created.length + 1) throw StateError('scrittura fallita');
    created.add((house, items));
    return house.id;
  }
}

String _wardrobe(List<String> names) => jsonEncode([
  for (final name in names)
    {
      'name': name,
      'quantity': 1,
      'ai_metadata': jsonEncode({'name': name, 'category': 'Upper Body'}),
    },
]);

void main() {
  late _Houses houses;
  late DemoWardrobeSeeder seeder;

  DemoWardrobeSeeder make() => DemoWardrobeSeeder(
    houses: houses,
    loadAsset: (asset) async => asset.contains('marco')
        ? _wardrobe(['White T-shirt', 'Navy chinos'])
        : _wardrobe(['Black bikini', 'Linen jumpsuit', 'Sunglasses']),
    prefs: SharedPreferences.getInstance(),
    now: () => DateTime(2026, 11, 24),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    houses = _Houses();
    seeder = make();
  });

  test('account vuoto: due case con i nomi giusti', () async {
    expect(await seeder.seedIfNeeded('u1'), isTrue);

    expect(houses.created.map((c) => c.$1.name), [
      "Marco's home (for men)",
      "Giulia's home (for women)",
    ]);
    expect(houses.created.map((c) => c.$2.length), [2, 3]);
    expect(houses.created.map((c) => c.$1.isPrimary), [true, false]);
    final shirt = houses.created.first.$2.first;
    expect(shirt.name, 'White T-shirt');
    expect(shirt.category, ItemCategory.vestiti);
    expect(shirt.houseId, houses.created.first.$1.id);
    expect(jsonDecode(shirt.aiMetadata!)['name'], 'White T-shirt');
  });

  test('case già presenti: nessun armadio', () async {
    await make().seedIfNeeded('altro-utente');
    final before = houses.created.length;

    expect(await seeder.seedIfNeeded('u1'), isFalse);
    expect(houses.created, hasLength(before));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('demo_wardrobe_seeded_u1'), isTrue);
  });

  test('seconda chiamata: niente di nuovo', () async {
    await seeder.seedIfNeeded('u1');
    expect(await seeder.seedIfNeeded('u1'), isFalse);
    expect(houses.created, hasLength(2));
  });

  test('due chiamate insieme: un solo armadio', () async {
    await Future.wait([seeder.seedIfNeeded('u1'), seeder.seedIfNeeded('u1')]);
    expect(houses.created, hasLength(2));
  });

  test('un altro utente sullo stesso telefono riceve il suo', () async {
    await seeder.seedIfNeeded('u1');
    houses.created.clear(); // il secondo account parte senza case

    expect(await seeder.seedIfNeeded('u2'), isTrue);
    expect(houses.created, hasLength(2));
  });

  test('errore nella seconda casa: sale e la chiave non si segna', () async {
    houses.failOn = 2;

    await expectLater(seeder.seedIfNeeded('u1'), throwsStateError);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('demo_wardrobe_seeded_u1'), isNull);
  });

  test('ogni casa passa dalla barriera di scrittura della sessione', () async {
    var commits = 0;
    await seeder.seedIfNeeded(
      'u1',
      commit: (write) async {
        commits++;
        await write();
      },
    );
    expect(commits, 2);
    expect(houses.created, hasLength(2));
  });

  test('barriera chiusa a metà: si ferma e non segna la chiave', () async {
    var commits = 0;
    await expectLater(
      seeder.seedIfNeeded(
        'u1',
        commit: (write) async {
          if (++commits == 2) throw StateError('sessione cambiata');
          await write();
        },
      ),
      throwsStateError,
    );
    expect(houses.created, hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('demo_wardrobe_seeded_u1'), isNull);
  });
}
