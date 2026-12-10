import '../../../core/sync/sync_run_state.dart';
import '../../../features/items/model/item_metadata_merge.dart';
import '../../../features/items/model/item_model.dart';

/// Una preparazione Maestro che non è andata: il messaggio va sullo schermo,
/// dove il flusso lo vede.
class MaestroErrore implements Exception {
  const MaestroErrore(this.messaggio);

  final String messaggio;

  @override
  String toString() => messaggio;
}

/// Aspetta che le modifiche locali siano sul server: `pack-trip` legge la
/// casa da lì. Finché [inSospeso] non è zero chiede un push ([avvia]), ma mai
/// mentre un sync sta già girando.
///
/// Senza rete si ferma subito; oltre [limite] si ferma con l'ultimo stato.
Future<void> aspettaServer({
  required SyncRunState Function() stato,
  required Future<int> Function() inSospeso,
  required void Function() avvia,
  Duration passo = const Duration(milliseconds: 500),
  Duration limite = const Duration(seconds: 60),
}) async {
  final fine = DateTime.now().add(limite);
  while (true) {
    final adesso = stato();
    if (adesso is SyncOffline) {
      throw const MaestroErrore('Nessuna rete: i dati non arrivano al server.');
    }
    if (adesso is! SyncRunning) {
      if (await inSospeso() == 0) return;
      if (DateTime.now().isAfter(fine)) {
        throw MaestroErrore('Il server non riceve i dati ($adesso).');
      }
      avvia();
    } else if (DateTime.now().isAfter(fine)) {
      throw const MaestroErrore('La sincronizzazione non finisce.');
    }
    await Future<void>.delayed(passo);
  }
}

/// Aspetta le schede che `item-metadata` scrive dal nome dei capi. Vero se
/// sono arrivate tutte entro [limite]; falso se no (la valigia si fa lo
/// stesso, con il tipo letto dal nome).
Future<bool> aspettaSchede({
  required Future<List<ItemModel>> Function() oggetti,
  Duration passo = const Duration(seconds: 1),
  Duration limite = const Duration(seconds: 60),
}) async {
  final fine = DateTime.now().add(limite);
  while (true) {
    final mancanti = (await oggetti()).where(
      (item) => needsAiMetadata(item.aiMetadata),
    );
    if (mancanti.isEmpty) return true;
    if (DateTime.now().isAfter(fine)) return false;
    await Future<void>.delayed(passo);
  }
}
