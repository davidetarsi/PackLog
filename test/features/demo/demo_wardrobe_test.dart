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

    test('i nomi delle case', () {
      expect(kDemoWardrobes.map((w) => w.name), [
        "Marco's home (for men)",
        "Giulia's home (for women)",
      ]);
    });
  });
}
