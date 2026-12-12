import '../../items/model/clothing_labels.dart';
import 'ai_packing.dart';
import 'trip_model.dart';

/// Il nome di una riga di "Ce l'hai già a [casa]" che non ne ha uno suo: la
/// chiave del tipo ("capo:T-Shirt", "ess:igiene") in parole. I capi con
/// l'etichetta del catalogo nella lingua attiva; il resto, e i capi che il
/// catalogo non conosce, con la parte dopo i due punti.
String alreadyThereTypeLabel(String type) {
  final separator = type.indexOf(':');
  final key = separator == -1 ? '' : type.substring(separator + 1);
  if (key.isEmpty) return type;
  if (type.startsWith('capo:')) return clothingTypeLabel(key);
  return '${key[0].toUpperCase()}${key.substring(1)}';
}

/// "Portalo comunque" su una riga di "Ce l'hai già a [casa]": la riga esce da
/// [AiPackingResult.alreadyThere] e torna in valigia. Con [item] (l'oggetto
/// della casa di partenza) le copie si aggiungono alla sua riga, o entra con
/// le sue, senza superare [maxCopies] (i pezzi che l'utente ne ha), e una riga
/// già spuntata che riceve copie in più torna da spuntare; con la voce di
/// "Cosa manca" ([AiAlreadyThere.slot]) la voce torna aperta.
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
      final row = items[index];
      final quantity = capped(row.quantity + entry.copies);
      // Le copie in più non sono ancora in valigia: la riga torna da spuntare.
      items[index] = row.copyWith(
        quantity: quantity,
        isChecked: quantity > row.quantity ? false : row.isChecked,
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
