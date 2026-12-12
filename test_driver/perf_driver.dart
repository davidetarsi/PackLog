/// Driver della prova di fluidità (`integration_test/fluidita_test.dart`).
///
/// Gira sul computer: riceve dal telefono una timeline per flusso
/// (`reportKey`) e per ognuna scrive in `build/fluidita/<data-ora>/`
/// la timeline (`<flusso>.timeline.json`, si apre in chrome://tracing o
/// Perfetto) e il suo riassunto (`<flusso>.timeline_summary.json`). In più
/// `riassunto.tsv` con i numeri che contano, una riga per flusso.
///
/// Vedi `integration_test/README_fluidita.md`.
library;

import 'dart:io';

import 'package:flutter_driver/flutter_driver.dart';
import 'package:integration_test/integration_test_driver.dart';

/// Le colonne di `riassunto.tsv`: chiave del riassunto e nome breve.
const _colonne = <String, String>{
  'frame_count': 'fotogrammi',
  'average_frame_build_time_millis': 'build medio ms',
  '90th_percentile_frame_build_time_millis': 'build 90° ms',
  '99th_percentile_frame_build_time_millis': 'build 99° ms',
  'worst_frame_build_time_millis': 'build peggiore ms',
  'missed_frame_build_budget_count': 'build oltre 16 ms',
  'average_frame_rasterizer_time_millis': 'raster medio ms',
  '90th_percentile_frame_rasterizer_time_millis': 'raster 90° ms',
  '99th_percentile_frame_rasterizer_time_millis': 'raster 99° ms',
  'worst_frame_rasterizer_time_millis': 'raster peggiore ms',
  'missed_frame_rasterizer_budget_count': 'raster oltre 16 ms',
};

Future<void> main() => integrationDriver(
  // Se un flusso fallisce, gli altri hanno comunque i loro numeri.
  writeResponseOnFailure: true,
  responseDataCallback: (data) => scriviRisultati(
    data,
    cartella: '$testOutputsDirectory/fluidita/${_adesso()}',
  ),
);

/// Per ogni flusso di [data] (`reportKey` → timeline) scrive in [cartella]
/// timeline e riassunto, poi `riassunto.tsv` con una riga per flusso.
Future<void> scriviRisultati(
  Map<String, dynamic>? data, {
  required String cartella,
}) async {
  if (data == null || data.isEmpty) {
    stderr.writeln('Nessuna timeline ricevuta dal telefono.');
    return;
  }
  await Directory(cartella).create(recursive: true);
  final righe = <String>['flusso\t${_colonne.values.join('\t')}'];
  for (final MapEntry(key: flusso, :value) in data.entries) {
    final timeline = Timeline.fromJson(value as Map<String, dynamic>);
    final riassunto = TimelineSummary.summarize(timeline);
    try {
      await riassunto.writeTimelineToFile(
        flusso,
        destinationDirectory: cartella,
        pretty: true,
      );
      final numeri = riassunto.summaryJson;
      righe.add(
        [flusso, for (final k in _colonne.keys) _numero(numeri[k])].join('\t'),
      );
    } catch (e) {
      // Senza fotogrammi il riassunto non si calcola; la timeline è già
      // scritta e si può aprire lo stesso.
      final motivo = '$e'.split('\n').first;
      righe.add('$flusso\triassunto non calcolabile: $motivo');
    }
  }
  final tsv = '${righe.join('\n')}\n';
  await File('$cartella/riassunto.tsv').writeAsString(tsv);
  stdout
    ..writeln()
    ..writeln('Risultati in $cartella')
    ..writeln(tsv);
}

String _numero(Object? valore) => switch (valore) {
  double v => v.toStringAsFixed(2),
  null => '',
  _ => '$valore',
};

/// `2026-12-05_18-30-02`: una cartella per esecuzione, in ordine di tempo.
String _adesso() {
  final t = DateTime.now();
  String due(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${due(t.month)}-${due(t.day)}_'
      '${due(t.hour)}-${due(t.minute)}-${due(t.second)}';
}
