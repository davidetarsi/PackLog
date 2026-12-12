import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pack_log/core/analytics/analytics_service.dart';
import 'package:pack_log/core/analytics/analytics_start.dart';
import 'package:pack_log/core/auth/auth_state.dart';
import 'package:pack_log/core/consent/consent_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tgram_analytics/tgram_analytics.dart';

/// Client HTTP finto: tiene i corpi delle richieste che tgram invierebbe.
class _RecordingClient extends http.BaseClient {
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    bodies.add(
      jsonDecode(await request.finalize().bytesToString())
          as Map<String, dynamic>,
    );
    return http.StreamedResponse(Stream.value(<int>[]), 200);
  }

  /// Le proprietà dell'evento [nome] (l'ultimo con quel nome).
  Map<String, dynamic> proprieta(String nome) {
    final evento = bodies.lastWhere((b) => b['event_name'] == nome);
    return (evento['properties'] as Map).cast<String, dynamic>();
  }
}

/// Ogni evento dell'utente arriva a tgram con `user_id`, `platform` e
/// `locale` (le proprietà della sessione), in qualunque ordine l'app chiami
/// identify ed eventi; dopo il logout, più niente.
void main() {
  late _RecordingClient client;

  setUp(() {
    TGA.reset();
    client = _RecordingClient();
    TGA.init('proj_test', 'http://localhost', client: client);
  });
  tearDown(TGA.reset);

  Future<void> invia() => TGA.flush();

  test('un evento dopo l\'identify ha user_id, platform e locale', () async {
    final service = AppAnalyticsService(null, tgramSessionId: 's1');
    service.identifyUser('user-1');
    await service.logEvent('login_completed', properties: {'method': 'google'});
    await invia();

    final p = client.proprieta('login_completed');
    expect(p['user_id'], 'user-1');
    expect(p['platform'], isNotNull);
    expect(p['locale'], isNotNull);
    expect(p['method'], 'google');
  });

  test(
    'versione dell\'app nota dopo l\'identify: gli eventi dopo la hanno',
    () async {
      final service = AppAnalyticsService(null, tgramSessionId: 's1');
      service.identifyUser('user-1');
      await service.logEvent('prima');
      service.appVersion = '1.4.1';
      await service.logEvent('dopo');
      await invia();

      expect(client.proprieta('dopo')['app_version'], '1.4.1');
      expect(client.proprieta('dopo')['user_id'], 'user-1');
    },
  );

  test(
    'logout: l\'evento logout ha ancora l\'utente, quelli dopo no',
    () async {
      final service = AppAnalyticsService(null, tgramSessionId: 's1');
      service.identifyUser('user-1');
      await service.logEvent('logout');
      service.clearUser();
      await service.logEvent('login_screen_viewed');
      await invia();

      expect(client.proprieta('logout')['user_id'], 'user-1');
      expect(
        client.proprieta('login_screen_viewed'),
        isNot(contains('user_id')),
      );
    },
  );

  group('statistiche spente dal profilo e poi riaccese', () {
    late ConsentService consent;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      consent = ConsentService();
      await consent.reset();
      await consent.load();
      await consent.record(policyVersion: 'test');
    });

    test('gli eventi dopo la riaccensione hanno di nuovo user_id', () async {
      final service = AppAnalyticsService(
        null,
        tgramSessionId: 's1',
        consent: consent,
      );
      service.identifyUser('user-1');
      await service.logEvent('analytics_opt_out');

      // Come fa il profilo: spegnendo si toglie l'identità dai backend.
      await consent.setAnalyticsEnabled(false);
      service.forgetOnBackends();
      await service.logEvent('scartato');

      await consent.setAnalyticsEnabled(true);
      await service.logEvent('analytics_opt_in');
      await invia();

      expect(
        client.bodies.where((b) => b['event_name'] == 'scartato'),
        isEmpty,
      );
      expect(client.proprieta('analytics_opt_in')['user_id'], 'user-1');
    });

    test('spente all\'avvio: l\'identify non si perde', () async {
      await consent.setAnalyticsEnabled(false);
      final service = AppAnalyticsService(
        null,
        tgramSessionId: 's1',
        consent: consent,
      );
      service.identifyUser('user-1');

      await consent.setAnalyticsEnabled(true);
      await service.logEvent('analytics_opt_in');
      await invia();

      expect(client.proprieta('analytics_opt_in')['user_id'], 'user-1');
    });
  });

  group('avvio dell\'app', () {
    test('con la sessione salvata app_opened ha già l\'utente', () async {
      final service = AppAnalyticsService(null, tgramSessionId: 's1');
      await openAnalyticsSession(
        service,
        const AuthState.authenticated(userId: 'user-1', email: 'u@x.test'),
      );
      await invia();

      final p = client.proprieta('app_opened');
      expect(p['user_id'], 'user-1');
      expect(p['trigger'], 'cold_start');
    });

    test('senza sessione app_opened resta anonimo', () async {
      final service = AppAnalyticsService(null, tgramSessionId: 's1');
      await openAnalyticsSession(service, const AuthState.unauthenticated());
      await invia();

      expect(client.proprieta('app_opened'), isNot(contains('user_id')));
    });
  });
}
