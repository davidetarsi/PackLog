import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/features/demo/demo_wardrobe.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseDemoWardrobe', () {
    test('scarta le voci incomplete, quantità almeno 1', () {
      final items = parseDemoWardrobe(
        jsonEncode([
          {'name': 'White T-shirt', 'quantity': 2, 'ai_metadata': '{}'},
          {'name': 'Black boxers', 'quantity': 0, 'ai_metadata': '{}'},
          {'name': 'Senza scheda', 'quantity': 1},
        ]),
      );
      expect(items.map((i) => i.name), ['White T-shirt', 'Black boxers']);
      expect(items.map((i) => i.quantity), [2, 1]);
    });
  });

  group('gli asset veri', () {
    const categories = {
      'Upper Body',
      'Lower Body',
      'Full Body',
      'Outerwear',
      'Shoes',
      'Accessory',
      'Essentials',
      'Not Clothing',
    };

    for (final (wardrobe, count) in [
      (kDemoWardrobes[0], 139),
      (kDemoWardrobes[1], 127),
    ]) {
      test('${wardrobe.name}: $count capi con la scheda giusta', () async {
        final items = parseDemoWardrobe(
          await rootBundle.loadString(wardrobe.asset),
        );
        expect(items, hasLength(count));
        for (final item in items) {
          final meta = jsonDecode(item.aiMetadata) as Map<String, dynamic>;
          expect(categories, contains(meta['category']), reason: item.name);
          expect(meta['name'], item.name);
        }
      });
    }

    // Quantità vere: con un solo paio di boxer la valigia di Lisbona ne mette
    // uno e avvisa che ne servono sei (24 novembre 2026).
    for (final (wardrobe, expected) in [
      (
        kDemoWardrobes[0],
        {
          'Black boxers': 7,
          'White undershirt': 7,
          'White ankle socks': 7,
          'White T-shirt': 3,
          'Navy slim jeans': 2,
        },
      ),
      (
        kDemoWardrobes[1],
        {
          'Cotton briefs': 7,
          'Black bra': 2,
          'Black 40-denier tights': 3,
          'White T-shirt': 3,
        },
      ),
    ]) {
      test('${wardrobe.name}: intimo e capi di base in più copie', () async {
        final items = parseDemoWardrobe(
          await rootBundle.loadString(wardrobe.asset),
        );
        final byName = {for (final i in items) i.name: i.quantity};
        for (final MapEntry(:key, :value) in expected.entries) {
          expect(byName[key], value, reason: key);
        }
      });
    }

    test('i nomi delle case', () {
      expect(kDemoWardrobes.map((w) => w.name), [
        "Marco's home (for men)",
        "Giulia's home (for women)",
      ]);
    });
  });
}
