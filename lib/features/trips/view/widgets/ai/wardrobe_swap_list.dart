import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../../shared/theme/theme.dart';
import '../../../../../shared/widgets/ds_text_button.dart';
import '../../../../items/model/item_model.dart';

/// "Scegli dal tuo armadio" nella scheda di un suggerito: si apre e mostra
/// gli oggetti della casa che possono prenderne il posto. "Usa questo" passa
/// l'oggetto scelto a [onChoose].
class WardrobeSwapList extends StatefulWidget {
  const WardrobeSwapList({
    super.key,
    required this.options,
    required this.onChoose,
  });

  final List<ItemModel> options;
  final ValueChanged<ItemModel> onChoose;

  @override
  State<WardrobeSwapList> createState() => _WardrobeSwapListState();
}

class _WardrobeSwapListState extends State<WardrobeSwapList> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DsTextButton(
          key: const Key('wardrobe_swap_toggle'),
          label: 'trips.slots.choose_wardrobe'.tr(),
          flushStart: true,
          icon: _open ? Icons.expand_less : Icons.expand_more,
          iconAtEnd: true,
          onPressed: () => setState(() => _open = !_open),
        ),
        if (_open)
          for (final item in widget.options)
            Padding(
              padding: EdgeInsets.symmetric(vertical: context.spacingXs),
              child: Row(
                children: [
                  Expanded(child: Text(item.name, style: tt.bodyLarge)),
                  DsTextButton(
                    key: Key('wardrobe_swap_${item.id}'),
                    label: 'trips.slots.use_this'.tr(),
                    onPressed: () => widget.onChoose(item),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
