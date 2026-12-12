import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../../shared/theme/theme.dart';
import '../../../../../shared/widgets/ds_field.dart';
import '../../../../../shared/widgets/ds_field_label.dart';
import '../../../../../shared/widgets/ds_icon_button.dart';

/// Il nome di un oggetto nato da un suggerimento di PackLog, da cambiare con
/// il proprio ("Calzini" → "Calzini neri da trekking"). [onRename] riceve il
/// nome pulito, solo se non è vuoto ed è diverso da [name].
class SuggestedItemName extends StatefulWidget {
  const SuggestedItemName({
    super.key,
    required this.name,
    required this.onRename,
  });

  final String name;
  final ValueChanged<String> onRename;

  @override
  State<SuggestedItemName> createState() => _SuggestedItemNameState();
}

class _SuggestedItemNameState extends State<SuggestedItemName> {
  late final _controller = TextEditingController(text: widget.name)
    ..addListener(() => setState(() {}));

  String get _name => _controller.text.trim();
  bool get _canRename => _name.isNotEmpty && _name != widget.name.trim();

  void _rename() {
    if (_canRename) widget.onRename(_name);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final muted = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.auto_awesome,
              size: context.iconSizeSm,
              color: cs.onSurfaceVariant,
            ),
            SizedBox(width: context.spacingXs),
            Text('trips.slots.suggested_badge'.tr(), style: muted),
          ],
        ),
        SizedBox(height: context.spacingMd),
        DsFieldLabel('trips.slots.rename_label'.tr()),
        Row(
          children: [
            Expanded(
              child: DsTextField(
                key: const Key('suggested_item_name'),
                controller: _controller,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _rename(),
              ),
            ),
            DsIconButton(
              key: const Key('suggested_item_rename'),
              icon: Icons.check,
              tooltip: 'common.save'.tr(),
              onPressed: _canRename ? _rename : null,
              flushEnd: true,
            ),
          ],
        ),
        SizedBox(height: context.spacingXs),
        Text('trips.slots.rename_hint'.tr(), style: muted),
      ],
    );
  }
}
