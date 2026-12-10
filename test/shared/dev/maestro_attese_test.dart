import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/core/sync/sync_run_state.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/shared/dev/maestro/maestro_attese.dart';

void main() {
  const passo = Duration(milliseconds: 1);
  const limite = Duration(milliseconds: 200);

  group('aspettaServer', () {
    test('chiede il push finché restano modifiche, poi esce', () async {
      var inSospeso = 3;
      var richieste = 0;
      await aspettaServer(
        stato: () => const SyncIdle(),
        inSospeso: () async => inSospeso,
        avvia: () {
          richieste++;
          inSospeso--;
        },
        passo: passo,
        limite: limite,
      );
      expect(inSospeso, 0);
      expect(richieste, 3);
    });

    test('mentre un sync gira non ne chiede un altro', () async {
      var giri = 0;
      var richieste = 0;
      await aspettaServer(
        stato: () => giri++ < 3
            ? const SyncRunning(
                operation: SyncOperationKind.push,
                operationId: 1,
                sessionEpoch: 1,
              )
            : const SyncIdle(),
        inSospeso: () async => 0,
        avvia: () => richieste++,
        passo: passo,
        limite: limite,
      );
      expect(richieste, 0);
    });

    test('senza rete si ferma subito con un errore', () async {
      await expectLater(
        aspettaServer(
          stato: () => const SyncOffline(),
          inSospeso: () async => 1,
          avvia: () {},
          passo: passo,
          limite: limite,
        ),
        throwsA(isA<MaestroErrore>()),
      );
    });

    test('se le modifiche non partono entro il limite, errore', () async {
      await expectLater(
        aspettaServer(
          stato: () => const SyncFailed(SyncFailureCode.service),
          inSospeso: () async => 1,
          avvia: () {},
          passo: passo,
          limite: limite,
        ),
        throwsA(isA<MaestroErrore>()),
      );
    });
  });

  group('aspettaSchede', () {
    ItemModel capo(String? scheda) => ItemModel(
      id: 'x',
      houseId: 'h',
      name: 'Socks',
      category: ItemCategory.vestiti,
      aiMetadata: scheda,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

    test('vero quando tutti i capi hanno la scheda', () async {
      var giro = 0;
      final fatto = await aspettaSchede(
        oggetti: () async => [capo(giro++ < 2 ? null : '{"name":"Socks"}')],
        passo: passo,
        limite: limite,
      );
      expect(fatto, isTrue);
      expect(giro, 3);
    });

    test('falso se una scheda non arriva entro il limite', () async {
      final fatto = await aspettaSchede(
        oggetti: () async => [capo(null)],
        passo: passo,
        limite: limite,
      );
      expect(fatto, isFalse);
    });
  });
}
