import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../../shared/widgets/ds_group_header.dart';
import '../../../../../shared/widgets/ds_settings.dart';
import '../../../../../shared/widgets/ds_text_button.dart';
import '../../../model/ai_packing.dart';
import '../../../model/already_there.dart';

/// "Ce l'hai già a [casa]": ciò che la valigia AI ha lasciato nelle case
/// lungo il viaggio, un gruppo per casa, con "Portalo comunque" su ogni riga.
class AlreadyThereSection extends StatelessWidget {
  const AlreadyThereSection({
    super.key,
    required this.entries,
    required this.names,
    required this.onBringAnyway,
  });

  final List<AiAlreadyThere> entries;

  /// Nome degli oggetti della casa di partenza (id → nome), per le righe che
  /// vengono da un oggetto tolto dalla valigia.
  final Map<String, String> names;

  final Future<void> Function(AiAlreadyThere entry) onBringAnyway;

  @override
  Widget build(BuildContext context) {
    final byHouse = <String, List<AiAlreadyThere>>{};
    for (final entry in entries) {
      byHouse.putIfAbsent(entry.houseId, () => []).add(entry);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final house in byHouse.values) ...[
          DsGroupHeader(
            label: 'trips.already_there.title'.tr(
              args: [house.first.houseName],
            ),
          ),
          DsSettingsGroup(
            children: [
              for (final (index, entry) in house.indexed)
                DsSettingsRow(
                  // Una riga per oggetto di partenza o voce: il tipo da solo
                  // si ripete (tre T-shirt diverse).
                  key: Key(
                    'already_there_${entry.houseId}_'
                    '${entry.itemId ?? entry.slot?.id ?? entry.type}_$index',
                  ),
                  label: _label(entry),
                  trailing: DsTextButton(
                    label: 'trips.already_there.bring'.tr(),
                    onPressed: () => onBringAnyway(entry),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  String _label(AiAlreadyThere entry) {
    final name =
        entry.slot?.name ??
        names[entry.itemId] ??
        alreadyThereTypeLabel(entry.type);
    return entry.copies > 1 ? '$name ×${entry.copies}' : name;
  }
}
