import 'ai_packing.dart';
import 'trip_model.dart';

/// "Portalo comunque" su una riga di "Ce l'hai già a [casa]": la riga esce da
/// [AiPackingResult.alreadyThere] e torna in valigia. Con [item] (l'oggetto
/// della casa di partenza) le copie si aggiungono alla sua riga, o entra con
/// le sue, senza superare [maxCopies] (i pezzi che l'utente ne ha); con la
/// voce di "Cosa manca" ([AiAlreadyThere.slot]) la voce torna aperta.
TripModel withBroughtAnyway(
  TripModel trip,
  AiAlreadyThere entry, {
  TripItem? item,
  int? maxCopies,
  required DateTime now,
}) {
  final ai = trip.aiResult;
  if (ai == null || !ai.alreadyThere.contains(entry)) return trip;
  final remaining = [...ai.alreadyThere]..remove(entry);
  final slot = entry.slot;
  final items = [...trip.items];
  int capped(int quantity) =>
      maxCopies != null && quantity > maxCopies ? maxCopies : quantity;
  if (item != null) {
    final index = items.indexWhere((i) => i.id == item.id);
    if (index == -1) {
      items.add(
        item.copyWith(quantity: capped(entry.copies), isChecked: false),
      );
    } else {
      items[index] = items[index].copyWith(
        quantity: capped(items[index].quantity + entry.copies),
      );
    }
  }
  return trip.copyWith(
    items: items,
    updatedAt: now,
    aiResult: ai.copyWith(
      alreadyThere: remaining,
      slots: slot == null ? ai.slots : [...?ai.slots, slot],
    ),
  );
}
