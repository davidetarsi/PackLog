import 'dart:math';

import '../../items/model/item_model.dart';
import 'ai_packing.dart';
import 'trip_model.dart';

/// Le voci che "Aggiungi tutti" accetta: proposte ancora aperte, non tolte e
/// non da comprare, nell'ordine del risultato.
List<AiSlot> acceptableSlots(AiPackingResult result) => [
  for (final slot in result.slots ?? const <AiSlot>[])
    if (slot.isSuggested) slot,
];

/// L'oggetto della casa che nasce accettando [slot]: il nome della voce per
/// le copie ancora da mettere. La scheda AI la chiede `addItem`, come per il
/// Rapid Fire.
ItemModel suggestedItemFor(
  AiSlot slot, {
  required String id,
  required String houseId,
  required DateTime now,
}) => ItemModel(
  id: id,
  houseId: houseId,
  name: slot.name,
  category: slot.category,
  quantity: slot.remaining,
  createdAt: now,
  updatedAt: now,
);

/// Il viaggio con gli oggetti di [itemsBySlotId] in valigia, ognuno nella sua
/// voce: se l'oggetto c'è già le quantità si sommano (come `fillAiSlot`), la
/// voce scala le copie e ricorda l'oggetto fra i suggeriti. Un oggetto nuovo
/// tiene la spunta della proposta. Voci sconosciute: ignorate.
TripModel withAcceptedSuggestions(
  TripModel trip,
  Map<String, TripItem> itemsBySlotId, {
  required DateTime now,
}) {
  final result = trip.aiResult;
  final slots = result?.slots;
  if (result == null || slots == null) return trip;

  final byId = {for (final slot in slots) slot.id: slot};
  final accepted = {
    for (final entry in itemsBySlotId.entries)
      if (byId.containsKey(entry.key)) entry.key: entry.value,
  };

  var items = trip.items;
  for (final MapEntry(key: slotId, value: item) in accepted.entries) {
    final alreadyThere = items.any((i) => i.id == item.id);
    items = alreadyThere
        ? [
            for (final i in items)
              i.id == item.id
                  ? i.copyWith(
                      quantity: i.quantity + item.quantity,
                      isChecked: false,
                    )
                  : i,
          ]
        // Una proposta già spuntata è già in valigia: l'oggetto nasce preso.
        : [...items, item.copyWith(isChecked: byId[slotId]!.checked)];
  }

  return trip.copyWith(
    items: items,
    aiResult: result.copyWith(
      slots: [
        for (final slot in slots)
          if (accepted[slot.id] case final item?)
            slot.copyWith(
              remaining: max(0, slot.remaining - item.quantity),
              addedItems: {
                ...slot.addedItems,
                item.id: (slot.addedItems[item.id] ?? 0) + item.quantity,
              },
              suggestedItemIds: [...slot.suggestedItemIds, item.id],
            )
          else
            slot,
      ],
    ),
    updatedAt: now,
  );
}
