import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/analytics/core_analytics_service.dart';
import '../../../../../shared/constants/app_constants.dart';
import '../../../../../shared/theme/theme.dart';
import '../../../../../shared/widgets/ds_form_sheet.dart';
import '../../../../../shared/widgets/ds_text_button.dart';
import '../../../../../shared/widgets/quantity_stepper.dart';
import '../../../model/ai_packing.dart';
import '../../../model/trip_model.dart';
import '../../../../items/model/item_model.dart';
import 'suggested_item_name.dart';
import 'wardrobe_swap_list.dart';

/// La scheda di un capo della valigia generata: perché è lì, se va indossato
/// in partenza, quanti ne ha l'armadio, e "Togli dalla valigia".
///
/// [onQuantity] arriva a ogni cambio dei pezzi (almeno 1, massimo [available]).
/// Lo stepper c'è solo con due pezzi o più nell'armadio. [onRemove] chiude la
/// scheda e toglie l'oggetto. Non salva nulla: lo fa la pagina.
///
/// Con un perché dell'AI registra `ai_item_reason_opened`; [subCategory] è il
/// tipo del capo nella tassonomia (se manca, la categoria dell'app).
///
/// Con [suggested] (oggetto nato da un suggerimento) il nome si cambia: invio
/// o ✓ chiudono la scheda e passano il nome nuovo a [onRename]; se ci sono
/// [swapOptions], "Scegli dal tuo armadio" passa l'oggetto scelto a [onSwap].
Future<void> showAiPackItemSheet(
  BuildContext context, {
  required TripItem item,
  String? subCategory,
  required int available,
  AiReason? reason,
  bool inDeparture = false,
  required FutureOr<void> Function(int quantity) onQuantity,
  required VoidCallback onRemove,
  bool suggested = false,
  Future<void> Function(String name)? onRename,
  List<ItemModel> swapOptions = const [],
  Future<void> Function(ItemModel item)? onSwap,
}) {
  if (reason != null) {
    ProviderScope.containerOf(context, listen: false)
        .read(coreAnalyticsServiceProvider)
        .trackAiItemReasonOpened(
          reasonCode: reason.code,
          subCategory: subCategory ?? item.category.name,
        );
  }
  return showDsFormSheet<void>(
    context,
    builder: (_) => _AiPackItemSheet(
      item: item,
      available: available,
      reason: reason,
      inDeparture: inDeparture,
      onQuantity: onQuantity,
      onRemove: onRemove,
      onRename: suggested ? onRename : null,
      swapOptions: suggested ? swapOptions : const [],
      onSwap: suggested ? onSwap : null,
    ),
  );
}

class _AiPackItemSheet extends StatefulWidget {
  const _AiPackItemSheet({
    required this.item,
    required this.available,
    required this.reason,
    required this.inDeparture,
    required this.onQuantity,
    required this.onRemove,
    required this.onRename,
    required this.swapOptions,
    required this.onSwap,
  });

  final TripItem item;
  final int available;
  final AiReason? reason;
  final bool inDeparture;
  final FutureOr<void> Function(int quantity) onQuantity;
  final VoidCallback onRemove;
  final Future<void> Function(String name)? onRename;
  final List<ItemModel> swapOptions;
  final Future<void> Function(ItemModel item)? onSwap;

  @override
  State<_AiPackItemSheet> createState() => _AiPackItemSheetState();
}

class _AiPackItemSheetState extends State<_AiPackItemSheet> {
  /// Pezzi scelti, mostrati nello stepper mentre la scheda è aperta.
  late int _quantity = widget.item.quantity;
  late int _confirmedQuantity = widget.item.quantity;
  bool _saving = false;

  Future<void> _change(int quantity) async {
    if (_saving) return;
    setState(() {
      _quantity = quantity;
      _saving = true;
    });
    try {
      await widget.onQuantity(quantity);
      _confirmedQuantity = quantity;
    } catch (_) {
      if (mounted) setState(() => _quantity = _confirmedQuantity);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final reason = widget.reason;
    final available = widget.available;
    final haveText = 'trips.pack.ai.have_count'.tr(args: ['$available']);

    return DsFormSheet(
      title: widget.item.name,
      isBusy: _saving,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.onRename case final onRename?) ...[
            SuggestedItemName(
              name: widget.item.name,
              onRename: (name) {
                Navigator.of(context).pop();
                unawaited(onRename(name));
              },
            ),
            SizedBox(height: context.spacingMd),
          ],
          if (widget.onSwap case final onSwap?
              when widget.swapOptions.isNotEmpty) ...[
            WardrobeSwapList(
              options: widget.swapOptions,
              onChoose: (item) {
                Navigator.of(context).pop();
                unawaited(onSwap(item));
              },
            ),
            SizedBox(height: context.spacingMd),
          ],
          if (reason != null)
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(context.spacingMd),
              decoration: BoxDecoration(
                color: context.groupSurface,
                borderRadius: BorderRadius.circular(
                  AppConstants.cardBorderRadius,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'trips.pack.ai.why_title'.tr(),
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  SizedBox(height: context.spacingXs),
                  Text(reason.label, style: tt.titleMedium?.title),
                  SizedBox(height: context.spacingXs),
                  Text(reason.sentence, style: tt.bodyMedium),
                ],
              ),
            ),
          if (widget.inDeparture) ...[
            SizedBox(height: context.spacingMd),
            Text(
              'trips.pack.ai.in_departure_note'.tr(),
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          SizedBox(height: context.spacingMd),
          if (available > 1)
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('trips.pack.ai.quantity'.tr(), style: tt.bodyLarge),
                      Text(
                        haveText,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                QuantityStepper(
                  value: _quantity,
                  minValue: 1,
                  maxValue: available,
                  accentColor: cs.onSurface,
                  onChanged: _change,
                ),
              ],
            )
          else
            Text(
              haveText,
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          SizedBox(height: context.spacingMd),
          Align(
            alignment: Alignment.centerLeft,
            child: DsTextButton(
              key: const Key('ai_pack_item_remove'),
              onPressed: () {
                Navigator.of(context).pop();
                widget.onRemove();
              },
              label: 'trips.pack.ai.remove'.tr(),
            ),
          ),
        ],
      ),
    );
  }
}
