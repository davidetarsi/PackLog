import 'package:amplitude_flutter/amplitude.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/bootstrap.dart';
import 'package:pack_log/core/analytics/analytics_service.dart';
import 'package:pack_log/shared/config/app_config.dart';
import 'package:tgram_analytics/tgram_analytics.dart';

/// Finto Amplitude: registra le chiamate, non fa rete.
class _FakeAmplitude implements Amplitude {
  final calls = <String>[];

  @override
  Future<void> logEvent(
    String eventType, {
    Map<String, dynamic>? eventProperties,
    Map<String, dynamic>? userProperties,
    Map<String, dynamic>? groups,
    bool? outOfSession,
    int? timestamp,
    Map<String, dynamic>? apiProperties,
    bool? sendToDestination,
  }) async {
    calls.add('logEvent:$eventType');
  }

  @override
  Future<void> setUserId(String? userId, {bool? startNewSession}) async {
    calls.add('setUserId:$userId');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add('other:${invocation.memberName}');
    return Future<void>.value();
  }
}

/// Client HTTP finto: conta le richieste che tgram proverebbe a inviare.
class _RecordingClient extends http.BaseClient {
  final bodies = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    bodies.add(await request.finalize().bytesToString());
    return http.StreamedResponse(Stream.value(<int>[]), 200);
  }
}

/// Interruttore `amplitudeEnabled`: spento, Amplitude non riceve niente
/// (né init, né eventi, né identità, né reset); tgram resta com'è.
void main() {
  setUp(TGA.reset);
  tearDown(TGA.reset);

  test('di default l\'interruttore è spento', () {
    expect(AppConfig.amplitudeEnabled, isFalse);
  });

  group('AppAnalyticsService con interruttore spento', () {
    test('nessuna chiamata ad Amplitude', () async {
      final amp = _FakeAmplitude();
      final service = AppAnalyticsService(amp, amplitudeEnabled: false);

      await service.logEvent('house_created', properties: {'a': 1});
      await service.logPageview('home');
      service.identifyUser('user-1');
      service.clearUser();

      expect(amp.calls, isEmpty);
    });

    test('tgram viene comunque chiamato', () async {
      final client = _RecordingClient();
      TGA.init('proj_test', 'http://localhost', client: client);
      final amp = _FakeAmplitude();
      final service = AppAnalyticsService(
        amp,
        tgramSessionId: 's1',
        amplitudeEnabled: false,
      );

      await service.logEvent('evento_tgram');
      await TGA.flush();

      expect(amp.calls, isEmpty);
      expect(client.bodies.join(), contains('evento_tgram'));
    });
  });

  group('AppAnalyticsService con interruttore acceso', () {
    test('Amplitude riceve eventi, identità e reset', () async {
      final amp = _FakeAmplitude();
      final service = AppAnalyticsService(amp, amplitudeEnabled: true);

      await service.logEvent('house_created');
      await service.logPageview('home');
      service.identifyUser('user-1');
      service.clearUser();

      expect(amp.calls, [
        'logEvent:house_created',
        'logEvent:screen_view',
        'setUserId:user-1',
        'setUserId:null',
      ]);
    });
  });

  group('shouldInitAmplitude', () {
    test('spento: mai, anche con chiave valida', () {
      expect(shouldInitAmplitude(enabled: false, apiKey: 'abc'), isFalse);
    });
    test('acceso con chiave valida: sì', () {
      expect(shouldInitAmplitude(enabled: true, apiKey: 'abc'), isTrue);
    });
    test('acceso ma chiave mancante o vuota: no', () {
      expect(
        shouldInitAmplitude(enabled: true, apiKey: 'MISSING_AMPLITUDE_API_KEY'),
        isFalse,
      );
      expect(shouldInitAmplitude(enabled: true, apiKey: ''), isFalse);
    });
  });
}
