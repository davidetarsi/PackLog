import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/shared/model/location_suggestion_model.dart';
import 'package:pack_log/shared/theme/app_motion.dart';
import 'package:pack_log/shared/theme/app_theme.dart';
import 'package:pack_log/shared/widgets/circular_action_button.dart';
import 'package:pack_log/shared/widgets/ds_button.dart';
import 'package:pack_log/shared/widgets/ds_empty_state.dart';
import 'package:pack_log/shared/widgets/ds_field.dart';
import 'package:pack_log/shared/widgets/ds_floating_bar.dart';
import 'package:pack_log/shared/widgets/ds_icon_button.dart';
import 'package:pack_log/shared/widgets/ds_link_button.dart';
import 'package:pack_log/shared/widgets/ds_settings.dart';
import 'package:pack_log/shared/widgets/ds_tap_area.dart';
import 'package:pack_log/shared/widgets/ds_text_button.dart';
import 'package:pack_log/shared/widgets/location_result_row.dart';
import 'package:pack_log/shared/widgets/universal_item_tile.dart';

const _target = Key('bersaglio');

/// Ogni componente toccabile del design system, costruito con l'azione data.
final Map<String, Widget Function(VoidCallback onTap)> _components = {
  'DsButton': (onTap) =>
      DsButton(key: _target, label: 'Salva', onPressed: onTap),
  'DsTextButton': (onTap) =>
      DsTextButton(key: _target, label: 'Annulla', onPressed: onTap),
  'DsLinkButton': (onTap) =>
      DsLinkButton(key: _target, label: 'Vedi tutto', onPressed: onTap),
  'DsIconButton': (onTap) => DsIconButton(
    key: _target,
    icon: Icons.add,
    tooltip: 'Aggiungi',
    onPressed: onTap,
  ),
  'CircularActionButton': (onTap) =>
      CircularActionButton(key: _target, icon: Icons.add, onPressed: onTap),
  'DsBarItem': (onTap) =>
      DsBarItem(key: _target, icon: Icons.home, label: 'Case', onTap: onTap),
  'DsSettingsRow': (onTap) =>
      DsSettingsRow(key: _target, label: 'Lingua', onTap: onTap),
  'UniversalItemTile': (onTap) => UniversalItemTile(
    key: _target,
    title: const Text('Maglione'),
    onTap: onTap,
  ),
  'DsFieldBox': (onTap) => DsFieldBox(
    key: _target,
    icon: Icons.place,
    onTap: onTap,
    child: const Text('Milano'),
  ),
  'LocationResultRow': (onTap) => LocationResultRow(
    key: _target,
    place: LocationSuggestionModel(placeId: 'p', displayName: 'Lisbona'),
    onTap: onTap,
  ),
  'DsEmptyState': (onTap) => DsEmptyState(
    key: _target,
    icon: Icons.luggage,
    title: 'Nessun viaggio',
    onTap: onTap,
  ),
  'DsTapArea': (onTap) => DsTapArea(
    key: _target,
    onTap: onTap,
    child: const SizedBox(width: 120, height: 48),
  ),
};

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  for (final MapEntry(key: name, value: build) in _components.entries) {
    testWidgets('$name: due tocchi ravvicinati, un\'azione sola', (
      tester,
    ) async {
      var calls = 0;
      await _pump(tester, build(() => calls++));

      await tester.tap(find.byKey(_target));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(_target));
      expect(calls, 1);

      await tester.pump(AppMotion.tapCooldown);
      await tester.tap(find.byKey(_target));
      expect(calls, 2);
    });
  }
}
