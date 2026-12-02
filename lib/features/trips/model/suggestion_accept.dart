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

/// Vero se [itemId] è nato da un suggerimento e ha ancora il nome della voce.
bool isSuggestedItem(AiPackingResult? result, String itemId) =>
    result?.slots?.any((slot) => slot.suggestedItemIds.contains(itemId)) ??
    false;

/// Il viaggio con l'oggetto [itemId] rinominato in [name]: resta nella sua
/// voce, ma non è più un suggerito (è roba dell'utente).
TripModel withRenamedItem(
  TripModel trip,
  String itemId,
  String name, {
  required DateTime now,
}) {
  final result = trip.aiResult;
  final slots = result?.slots;
  return trip.copyWith(
    items: [
      for (final item in trip.items)
        item.id == itemId ? item.copyWith(name: name) : item,
    ],
    aiResult: slots == null
        ? result
        : result!.copyWith(
            slots: [
              for (final slot in slots)
                slot.suggestedItemIds.contains(itemId)
                    ? slot.copyWith(
                        suggestedItemIds: [
                          for (final id in slot.suggestedItemIds)
                            if (id != itemId) id,
                        ],
                      )
                    : slot,
            ],
          ),
    updatedAt: now,
  );
}

/// Il viaggio con l'oggetto dell'armadio [replacement] al posto del generico
/// [genericId], nella stessa riga e nella stessa voce. [replacement] porta le
/// copie libere nell'armadio: in valigia ne vanno al massimo quante ne aveva
/// il generico. Le copie rimaste della voce non cambiano.
TripModel withSwappedItem(
  TripModel trip, {
  required String genericId,
  required TripItem replacement,
  required DateTime now,
}) {
  final generic = trip.items.where((i) => i.id == genericId).firstOrNull;
  if (generic == null) return trip;
  final quantity = min(replacement.quantity, generic.quantity);
  final result = trip.aiResult;
  final slots = result?.slots;
  return trip.copyWith(
    items: [
      for (final item in trip.items)
        item.id == genericId
            ? replacement.copyWith(quantity: quantity, isChecked: false)
            : item,
    ],
    aiResult: slots == null
        ? result
        : result!.copyWith(
            slots: [
              for (final slot in slots)
                slot.addedItems.containsKey(genericId)
                    ? slot.copyWith(
                        addedItems: {
                          for (final entry in slot.addedItems.entries)
                            if (entry.key != genericId) entry.key: entry.value,
                          replacement.id: quantity,
                        },
                        suggestedItemIds: [
                          for (final id in slot.suggestedItemIds)
                            if (id != genericId) id,
                        ],
                      )
                    : slot,
            ],
          ),
    updatedAt: now,
  );
}

/// Annulla di [withSwappedItem] sul viaggio di adesso ([trip]), non sulla
/// fotografia [before]: la riga del generico torna al posto del sostituto (o
/// dov'era), la voce lo ricorda di nuovo fra i suggeriti; il resto del
/// viaggio resta com'è.
TripModel withSwapUndone(
  TripModel trip, {
  required TripModel before,
  required String genericId,
  required String replacementId,
  required DateTime now,
}) {
  final genericIndex = before.items.indexWhere((i) => i.id == genericId);
  if (genericIndex < 0) return trip;
  final generic = before.items[genericIndex];

  var items = trip.items;
  if (items.any((i) => i.id == replacementId)) {
    items = [
      for (final item in items)
        if (item.id == replacementId) generic else item,
    ];
  } else if (!items.any((i) => i.id == genericId)) {
    items = [...items]
      ..insert(genericIndex.clamp(0, items.length).toInt(), generic);
  }

  final beforeSlots = {
    for (final slot in before.aiResult?.slots ?? const <AiSlot>[])
      slot.id: slot,
  };
  final result = trip.aiResult;
  final slots = result?.slots;
  return trip.copyWith(
    items: items,
    aiResult: slots == null
        ? result
        : result!.copyWith(
            slots: [
              for (final slot in slots)
                if (beforeSlots[slot.id] case final old?
                    when old.addedItems.containsKey(genericId))
                  slot.copyWith(
                    addedItems: {
                      for (final entry in slot.addedItems.entries)
                        if (entry.key != replacementId) entry.key: entry.value,
                      genericId: old.addedItems[genericId]!,
                    },
                    suggestedItemIds: [
                      ...slot.suggestedItemIds.where((id) => id != genericId),
                      if (old.suggestedItemIds.contains(genericId)) genericId,
                    ],
                  )
                else
                  slot,
            ],
          ),
    updatedAt: now,
  );
}
