import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guardia: ogni area toccabile è protetta dal doppio tocco. Righe e card
/// passano da `DsTapArea`, i bottoni dai componenti DS; un `InkWell`,
/// `InkResponse`, `GestureDetector` o `ListTile` scritto a mano sta solo in un file che
/// usa `TapGuard` o fra le eccezioni qui sotto, dove toccare due volte è voluto.
void main() {
  final rawTap = RegExp(
    r'(?<![A-Za-z0-9_])(InkWell|InkResponse|GestureDetector|ListTile)\(',
  );

  /// Scelte, interruttori e gesti: il secondo tocco è un'azione vera.
  const repeatAllowed = <String, String>{
    'lib/features/items/widgets/category_pill.dart': 'pillola di scelta',
    'lib/features/items/widgets/rapid_fire_copies_pill.dart':
        'ogni tocco cambia le copie',
    'lib/features/items/widgets/rapid_fire_input.dart': 'mette il fuoco',
    'lib/features/trips/view/widgets/pack/pack_parts.dart': 'spunta',
    'lib/features/trips/view/widgets/slots/trip_items_card.dart': 'spunta',
    'lib/features/trips/view/widgets/trip_calendar.dart': 'scelta del giorno',
    'lib/features/trips/view/widgets/postcard/postcard_pile.dart': 'trascina',
    'lib/shared/widgets/app_pill_tab.dart': 'scelta della scheda',
    'lib/shared/widgets/ds_choice_pill.dart': 'pillola di scelta',
    'lib/shared/widgets/ds_group_header.dart': 'apre e chiude',
    'lib/shared/widgets/ds_icon_picker.dart': 'scelta dell\'icona',
  };

  test('nessuna area toccabile senza protezione dal doppio tocco', () {
    final offenders = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (!path.endsWith('.dart') ||
          path.endsWith('.g.dart') ||
          path.endsWith('.freezed.dart') ||
          path.startsWith('lib/shared/dev/') ||
          repeatAllowed.containsKey(path)) {
        continue;
      }
      final source = entity.readAsStringSync();
      if (rawTap.hasMatch(source) && !source.contains('TapGuard(')) {
        offenders.add(path);
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'area toccabile senza TapGuard: usa DsTapArea o un componente DS in:\n'
          '${offenders.join('\n')}',
    );
  });
}
