import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/sync/sync_provider.dart';
import '../../../features/houses/providers/house_provider.dart';
import '../../../features/houses/repositories/house_repository.dart';
import '../../../features/items/providers/item_provider.dart';
import '../../../features/items/repositories/item_repository.dart';
import '../../../features/trips/providers/trip_provider.dart';
import '../../../features/trips/repositories/trip_repository.dart';
import 'maestro_attese.dart';
import 'maestro_scenari.dart';

/// Crea lo [scenario] passando dai notifier, come se lo facesse l'utente:
/// le schede dei capi arrivano da `item-metadata` e tutto va sul server.
/// Prima toglie ciò che resta di un giro precedente. Ritorna l'id del
/// viaggio, se lo scenario ne ha uno.
Future<String?> preparaMaestro(ProviderContainer c, String scenario) async {
  final piano = pianoMaestro(
    scenario,
    oggi: DateTime.now(),
    nuovoId: const Uuid().v4,
  );
  if (piano == null) throw MaestroErrore('Scenario sconosciuto: $scenario');

  await _togli(c);
  for (final casa in piano.abitazioni) {
    await c.read(houseNotifierProvider.notifier).addHouse(casa);
  }
  for (final item in piano.oggetti) {
    await c.read(itemNotifierProvider(item.houseId).notifier).addItem(item);
  }
  final viaggio = piano.viaggio;
  if (viaggio != null) {
    await c.read(tripNotifierProvider.notifier).addTrip(viaggio);
  }

  final items = c.read(itemRepositoryProvider);
  await aspettaSchede(
    oggetti: () async => [
      for (final casa in piano.abitazioni)
        ...await items.getItemsByHouseId(casa.id),
    ],
  );
  await _sulServer(c);
  return viaggio?.id;
}

/// Toglie case e viaggi Maestro (vedi [daPulire]) e aspetta il server.
Future<void> pulisciMaestro(ProviderContainer c) async {
  await _togli(c);
  await _sulServer(c);
}

Future<void> _togli(ProviderContainer c) async {
  final scelta = daPulire(
    abitazioni: await c.read(houseRepositoryProvider).getAllHouses(),
    viaggi: await c.read(tripRepositoryProvider).getAllTrips(),
  );
  // Prima i viaggi: puntano alle case.
  for (final id in scelta.viaggi) {
    await c.read(tripNotifierProvider.notifier).deleteTrip(id);
  }
  for (final id in scelta.abitazioni) {
    await c.read(houseNotifierProvider.notifier).deleteHouse(id);
  }
}

Future<void> _sulServer(ProviderContainer c) {
  final orchestrator = c.read(syncOrchestratorProvider);
  return aspettaServer(
    stato: () => orchestrator.state,
    inSospeso: c.read(syncServiceProvider).countPendingChanges,
    avvia: orchestrator.requestForcedSync,
  );
}
