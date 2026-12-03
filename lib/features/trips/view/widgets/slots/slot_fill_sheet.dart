import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../shared/helpers/search_match.dart';
import '../../../../../shared/theme/theme.dart';
import '../../../../../shared/widgets/ds_button.dart';
import '../../../../../shared/widgets/ds_form_sheet.dart';
import '../../../../../shared/widgets/ds_text_button.dart';
import '../../../../items/helpers/copies_parser.dart';
import '../../../../items/model/item_model.dart';
import '../../../../items/providers/item_provider.dart';
import '../../../../items/widgets/rapid_fire_input.dart';
import '../../../model/ai_packing.dart';
import '../../../model/trip_model.dart';
import '../../../providers/trip_provider.dart';
import 'slot_copies_label.dart';
import 'slot_written_row.dart';

/// Apre il foglio per riempire [slot] con i propri oggetti.
Future<void> showSlotFillSheet(
  BuildContext context, {
  required AiSlot slot,
  required String houseId,
  required String tripId,
  required Future<void> Function(TripItem item) onFill,
  required Future<int> Function(TripItem item) onLinkInventory,
  required VoidCallback onToBuy,
  required Future<bool> Function() onAccept,
}) => showDsSheet<void>(
  context,
  builder: (_) => SlotFillSheet(
    slot: slot,
    houseId: houseId,
    tripId: tripId,
    onFill: onFill,
    onLinkInventory: onLinkInventory,
    onToBuy: onToBuy,
    onAccept: onAccept,
  ),
);

class SlotFillSheet extends ConsumerStatefulWidget {
  const SlotFillSheet({
    super.key,
    required this.slot,
    required this.houseId,
    required this.tripId,
    required this.onFill,
    required this.onLinkInventory,
    required this.onToBuy,
    required this.onAccept,
  });

  final AiSlot slot;
  final String houseId;
  final String tripId;
  final Future<void> Function(TripItem item) onFill;
  final Future<int> Function(TripItem item) onLinkInventory;
  final VoidCallback onToBuy;

  /// "Accetta il suggerimento": `true` se la voce è stata chiusa e salvata.
  final Future<bool> Function() onAccept;

  @override
  ConsumerState<SlotFillSheet> createState() => _SlotFillSheetState();
}

class _SlotFillSheetState extends ConsumerState<SlotFillSheet> {
  final _written = <TripItem>[];
  final _fillingIds = <String>{};
  late int _remaining = widget.slot.remaining;
  Future<void> _fillQueue = Future<void>.value();
  String _rapidText = '';

  /// Fermo, oggetti in arrivo o suggerimento in salvataggio: le azioni
  /// partono solo da fermo, così due strade non riempiono la stessa voce.
  _SheetWork _work = const _Idle();

  bool get _saving => _work is! _Idle;

  int get _pendingFills => switch (_work) {
    _Writing(:final fills) => fills,
    _ => 0,
  };

  /// Il Rapid Fire comincia o finisce di creare un oggetto nella casa.
  void _onSubmittingChanged(bool creating) {
    if (!mounted) return;
    setState(() {
      _work = switch (_work) {
        _Writing(:final fills) when !creating && fills == 0 => const _Idle(),
        _Writing(:final fills) => _Writing(creating: creating, fills: fills),
        _Idle() when creating => const _Writing(creating: true, fills: 0),
        final work => work,
      };
    });
  }

  List<ItemModel> _availableItems(List<ItemModel> items, TripModel? trip) {
    return items.where((item) => _available(item, trip) > 0).toList();
  }

  int _available(ItemModel item, TripModel? trip) {
    final alreadyPacked = trip?.items
        .where((packed) => packed.id == item.id)
        .fold<int>(0, (total, packed) => total + packed.quantity);
    final writtenHere = _written
        .where((packed) => packed.id == item.id)
        .fold<int>(0, (total, packed) => total + packed.quantity);
    return (item.quantity ?? 1) -
        ((alreadyPacked ?? 0) > writtenHere
            ? (alreadyPacked ?? 0)
            : writtenHere);
  }

  Future<void> _onSaved(ItemModel item) async {
    await _fill(
      TripItem(
        id: item.id,
        name: item.name,
        category: item.category,
        quantity: item.quantity ?? 1,
        originHouseId: item.houseId,
      ),
    );
  }

  Future<void> _fill(TripItem item, {bool linkInventory = false}) {
    if (mounted) {
      setState(() {
        _work = switch (_work) {
          _Writing(:final creating, :final fills) => _Writing(
            creating: creating,
            fills: fills + 1,
          ),
          _ => const _Writing(creating: false, fills: 1),
        };
      });
    }
    final operation = _fillQueue.then(
      (_) => _performFill(item, linkInventory: linkInventory),
    );
    _fillQueue = operation.catchError((Object _, StackTrace _) {});
    return operation;
  }

  Future<void> _performFill(TripItem item, {bool linkInventory = false}) async {
    try {
      final actualQuantity = linkInventory
          ? await widget.onLinkInventory(item)
          : await _createAndFill(item);
      if (!mounted || actualQuantity <= 0) return;
      setState(() {
        final index = _written.indexWhere((written) => written.id == item.id);
        final saved = item.copyWith(quantity: actualQuantity);
        if (index == -1) {
          _written.add(saved);
        } else {
          _written[index] = _written[index].copyWith(
            quantity: _written[index].quantity + actualQuantity,
          );
        }
        _remaining = (_remaining - actualQuantity).clamp(0, _remaining);
      });
    } catch (_) {
      // Il chiamante mostra l'errore con il messenger catturato all'apertura.
    } finally {
      if (mounted) {
        setState(() {
          _work = switch (_work) {
            _Writing(:final creating, :final fills)
                when creating || fills > 1 =>
              _Writing(creating: creating, fills: fills - 1),
            _Writing() => const _Idle(),
            final work => work,
          };
        });
      }
    }
  }

  Future<int> _createAndFill(TripItem item) async {
    await widget.onFill(item);
    return item.quantity;
  }

  void _onRapidTextChanged(String value) {
    _rapidText = value;
    setState(() {});
  }

  void _toBuy() {
    Navigator.of(context).pop();
    widget.onToBuy();
  }

  /// Chiude il foglio solo se la voce è stata salvata; altrimenti l'errore
  /// lo dice il chiamante e il foglio resta.
  Future<void> _accept() async {
    setState(() => _work = const _Accepting());
    final saved = await widget.onAccept();
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() => _work = const _Idle());
    }
  }

  /// Collega un oggetto della casa alla voce, con le copie ancora libere.
  Future<void> _link(ItemModel item, int remaining) async {
    final freshItem = ref
        .read(itemNotifierProvider(widget.houseId))
        .valueOrNull
        ?.where((candidate) => candidate.id == item.id)
        .firstOrNull;
    final freshTrip = ref
        .read(tripNotifierProvider)
        .valueOrNull
        ?.where((candidate) => candidate.id == widget.tripId)
        .firstOrNull;
    if (freshItem == null) return;
    setState(() => _fillingIds.add(item.id));
    try {
      await _fill(
        TripItem(
          id: freshItem.id,
          name: freshItem.name,
          category: freshItem.category,
          quantity: math.min(_available(freshItem, freshTrip), remaining),
          originHouseId: freshItem.houseId,
        ),
        linkInventory: true,
      );
    } finally {
      if (mounted) setState(() => _fillingIds.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final slot = widget.slot;
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final inventory = ref.watch(itemNotifierProvider(widget.houseId));
    final trip = ref
        .watch(tripNotifierProvider)
        .valueOrNull
        ?.where((candidate) => candidate.id == widget.tripId)
        .firstOrNull;
    final liveSlot = trip?.aiResult?.slots
        ?.where((candidate) => candidate.id == slot.id)
        .firstOrNull;
    final currentSlot = liveSlot ?? slot;
    final addedItems = currentSlot.addedItems;
    final written = addedItems.isEmpty
        ? _written
        : [
            for (final item in trip?.items ?? <TripItem>[])
              if ((addedItems[item.id] ?? 0) > 0)
                item.copyWith(
                  quantity: addedItems[item.id]! < item.quantity
                      ? addedItems[item.id]!
                      : item.quantity,
                ),
          ];
    final remaining = liveSlot?.remaining ?? _remaining;
    final done = remaining == 0 && _pendingFills == 0;
    final copies = slotCopiesLabel(
      slot.copyWith(remaining: remaining),
      always: true,
    )!;
    final availableItems = _availableItems(
      inventory.valueOrNull ?? const <ItemModel>[],
      trip,
    );
    final allItems = inventory.valueOrNull ?? const <ItemModel>[];
    // Il nome scritto nel Rapid Fire, senza le copie, cerca anche nell'armadio.
    final query = (parseCopies(_rapidText)?.name ?? _rapidText).trim();
    final matches = query.length < 2
        ? const <ItemModel>[]
        : availableItems
              .where((item) => matchesSearch(item.name, query))
              .toList();
    final duplicateName =
        inventory.hasValue &&
        allItems.any(
          (item) =>
              normalizeForSearch(item.name) ==
              normalizeForSearch(parseCopies(_rapidText)?.name ?? _rapidText),
        );

    return DsFormSheet(
      title: done ? slot.name : '${slot.name} $copies',
      footer: Padding(
        padding: EdgeInsets.all(context.spacingMd),
        child: done
            ? DsButton(
                key: const Key('slot_sheet_done'),
                label: 'trips.slots.close'.tr(),
                onPressed: () => Navigator.of(context).pop(),
                expand: true,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Niente arancio: l'accento del foglio è la freccia del
                  // Rapid Fire.
                  DsButton(
                    key: const Key('slot_sheet_accept'),
                    variant: DsButtonVariant.neutral,
                    icon: Icons.auto_awesome,
                    label: 'trips.slots.accept'.tr(),
                    expand: true,
                    onPressed: _saving ? null : _accept,
                  ),
                  if (!slot.toBuy) ...[
                    SizedBox(height: context.spacingSm),
                    DsButton(
                      key: const Key('slot_sheet_to_buy'),
                      variant: DsButtonVariant.neutral,
                      label: 'trips.slots.mark_to_buy'.tr(),
                      expand: true,
                      onPressed: _saving ? null : _toBuy,
                    ),
                  ],
                ],
              ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            done ? 'trips.slots.completed'.tr() : 'trips.slots.fill_hint'.tr(),
            style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (!done) ...[
            SizedBox(height: context.spacingMd),
            // Senza tastiera all'apertura: chi accetta il suggerimento vede
            // subito i bottoni.
            RapidFireInput(
              key: ValueKey('slot_sheet_input_${slot.id}'),
              houseId: widget.houseId,
              hintText: 'trips.slots.rapid_fire_hint'.tr(),
              enabled: !_saving,
              onTextChanged: _onRapidTextChanged,
              onItemSaved: _onSaved,
              onSubmittingChanged: _onSubmittingChanged,
            ),
          ],
          if (!done && duplicateName)
            Padding(
              padding: EdgeInsets.only(top: context.spacingSm),
              child: Text(
                'trips.slots.duplicate_name'.tr(),
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          if (!done &&
              query.length >= 2 &&
              !inventory.hasValue &&
              inventory.hasError)
            Padding(
              padding: EdgeInsets.only(top: context.spacingSm),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'errors.load_failed'.tr(),
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  DsTextButton(
                    label: 'common.retry'.tr(),
                    onPressed: () =>
                        ref.invalidate(itemNotifierProvider(widget.houseId)),
                  ),
                ],
              ),
            ),
          if (!done && matches.isNotEmpty) ...[
            SizedBox(height: context.spacingMd),
            Text('trips.slots.from_wardrobe'.tr(), style: tt.titleSmall),
            for (final item in matches)
              Padding(
                padding: EdgeInsets.symmetric(vertical: context.spacingXs),
                child: Row(
                  children: [
                    Expanded(child: Text(item.name, style: tt.bodyLarge)),
                    Text(
                      '×${_available(item, trip)}',
                      style: tt.labelLarge?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    SizedBox(width: context.spacingSm),
                    DsTextButton(
                      label: 'trips.slots.add'.tr(),
                      onPressed: _saving || _fillingIds.contains(item.id)
                          ? null
                          : () => _link(item, remaining),
                    ),
                  ],
                ),
              ),
          ],
          if (written.isNotEmpty) ...[
            SizedBox(height: context.spacingMd),
            Text('trips.slots.added_title'.tr(), style: tt.titleSmall),
            for (final item in written)
              SlotWrittenRow(key: ValueKey(item.id), item: item),
          ],
        ],
      ),
    );
  }
}

/// Cosa sta scrivendo il foglio. Accetta, Segna da comprare, Aggiungi e il
/// Rapid Fire partono solo da [_Idle].
sealed class _SheetWork {
  const _SheetWork();
}

final class _Idle extends _SheetWork {
  const _Idle();
}

/// Oggetti in arrivo: il Rapid Fire che crea l'oggetto nella casa
/// ([creating]) e le scritture in valigia in coda ([fills]). Si torna fermi
/// quando non resta né l'uno né le altre.
final class _Writing extends _SheetWork {
  const _Writing({required this.creating, required this.fills});

  final bool creating;
  final int fills;
}

/// "Accetta il suggerimento" sta salvando.
final class _Accepting extends _SheetWork {
  const _Accepting();
}
