/// Aspetta, con attese vere di 1 ms, che [condizione] diventi vera.
///
/// Al posto di un `Future.delayed` fisso: finisce appena il fatto accade e
/// non prima, e dà lo stesso margine di [limite] se la macchina è lenta.
/// Allo scadere esce senza errori: l'`expect` che segue riporta cosa manca.
Future<void> attendiFinche(
  Future<bool> Function() condizione, {
  Duration limite = const Duration(seconds: 1),
}) async {
  final cronometro = Stopwatch()..start();
  while (!await condizione() && cronometro.elapsed < limite) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}
