/// I flussi della prova di fluidità (`integration_test/fluidita_test.dart`)
/// girati come test di widget: stessi dati, stessi finder, stessi tocchi.
/// Qui non si misura niente; si verifica che ogni flusso arrivi in fondo e
/// passi una volta sola dal suo tratto misurato, così sul telefono non
/// manca un finder.
library;

import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/fluidita/app_di_prova.dart';
import '../../integration_test/fluidita/flussi.dart';
import '../screenshots/support/fonts.dart';
import '../screenshots/support/harness.dart';

void main() {
  setUpAll(() async {
    await preparaAppDiProva();
    // Con i quadratini di Ahem le righe hanno altre larghezze che sul telefono.
    await loadRealFonts();
  });

  for (final flusso in flussiFluidita) {
    testWidgets(flusso.nome, (tester) async {
      // Lo schermo di un telefono (Pixel 7), come negli screenshot.
      tester.view.physicalSize = kScreenSize * kPixelRatio;
      tester.view.devicePixelRatio = kPixelRatio;
      addTearDown(tester.view.reset);

      final misurati = <String>[];
      final app = await AppDiProva.avvia(
        tester,
        dati: flusso.dati,
        overrides: flusso.overrides(),
      );
      try {
        await flusso.percorso(app, (chiave, azione) async {
          misurati.add(chiave);
          await azione();
        });
      } finally {
        await app.chiudi();
      }
      expect(misurati, [flusso.chiave]);
    });
  }
}
