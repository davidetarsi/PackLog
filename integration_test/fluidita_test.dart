/// Prova di fluidità sul telefono: tre flussi dell'app con dati di prova,
/// senza login e senza rete, ciascuno registrato nella timeline con il suo
/// `reportKey` (vedi `fluidita/flussi.dart`).
///
/// Si lancia con `flutter drive` in profile (`README_fluidita.md`); i numeri
/// li scrive `test_driver/perf_driver.dart` in `build/fluidita/`.
///
/// Gli stessi flussi girano come test di widget in
/// `test/fluidita/flussi_fluidita_test.dart`, che ne verifica i finder.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'fluidita/app_di_prova.dart';
import 'fluidita/flussi.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // I fotogrammi li chiedono l'app e il motore, come fuori dal test: i
  // `pump` del test aspettano e basta, senza disegnare fotogrammi in più.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;

  setUpAll(preparaAppDiProva);

  for (final flusso in flussiFluidita) {
    testWidgets(flusso.nome, (tester) async {
      // Il testo arriva dalla tastiera simulata del test e quella vera resta
      // giù. Senza, in profile l'app scarta il testo di `enterText`: non
      // porta l'id della connessione con la tastiera.
      tester.testTextInput.register();
      final app = await AppDiProva.avvia(
        tester,
        dati: flusso.dati,
        overrides: flusso.overrides(),
      );
      try {
        await flusso.percorso(
          app,
          (chiave, azione) => binding.traceAction(azione, reportKey: chiave),
        );
      } finally {
        await app.chiudi();
        tester.testTextInput.unregister();
      }
    });
  }
}
