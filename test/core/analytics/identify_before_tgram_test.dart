import 'package:http/http.dart' as http;
import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/core/analytics/analytics_service.dart';
import 'package:tgram_analytics/tgram_analytics.dart';

/// Client HTTP finto: tiene i corpi delle richieste che tgram invierebbe.
class _RecordingClient extends http.BaseClient {
  final bodies = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    bodies.add(await request.finalize().bytesToString());
    return http.StreamedResponse(Stream.value(<int>[]), 200);
  }
}

/// Un avvio con l'utente già loggato può identificare prima che tgram parta:
/// l'ID va tenuto e applicato appena tgram è pronto, altrimenti gli eventi di
/// quella sessione restano senza `user_id` e la cancellazione dell'account
/// non li trova.
void main() {
  setUp(TGA.reset);
  tearDown(TGA.reset);

  test(
    'identify prima dell\'init: l\'ID arriva a tgram quando è pronto',
    () async {
      final service = AppAnalyticsService(null, tgramSessionId: 's1');
      service.identifyUser('user-1');

      final client = _RecordingClient();
      TGA.init('proj_test', 'http://localhost', client: client);
      service.onTgramReady();
      await service.logEvent('dopo_init');
      await TGA.flush();

      final evento = client.bodies.firstWhere((b) => b.contains('dopo_init'));
      expect(evento, contains('user-1'));
    },
  );

  test('identify e poi clearUser prima dell\'init: nessun ID', () async {
    final service = AppAnalyticsService(null, tgramSessionId: 's1');
    service.identifyUser('user-1');
    service.clearUser();

    final client = _RecordingClient();
    TGA.init('proj_test', 'http://localhost', client: client);
    service.onTgramReady();
    await service.logEvent('dopo_init');
    await TGA.flush();

    expect(client.bodies.join(), isNot(contains('user-1')));
  });
}
