import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pack_log/core/analytics/analytics_service.dart';
import 'package:pack_log/core/consent/consent_provider.dart';
import 'package:pack_log/core/consent/consent_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tgram_analytics/tgram_analytics.dart';

import '../../../screenshots/support/harness.dart';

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

  List<String> get eventNames => [
    for (final b in bodies)
      if (b['event_name'] != null) b['event_name'] as String,
  ];

  Map<String, dynamic> proprieta(String nome) {
    final evento = bodies.lastWhere((b) => b['event_name'] == nome);
    return (evento['properties'] as Map).cast<String, dynamic>();
  }
}

/// Analytics vere che annotano, nell'ordine, ogni evento e ogni
/// `forgetOnBackends` insieme allo stato del gate in quel momento.
class _RecordingAnalytics extends AppAnalyticsService {
  _RecordingAnalytics(ConsentService consent)
    : super(null, tgramSessionId: 's1', consent: consent);

  final calls = <String>[];

  @override
  Future<void> logEvent(String eventName, {Map<String, dynamic>? properties}) {
    if (eventName.startsWith('analytics_')) {
      calls.add('$eventName gate=${mayTransmit ? 'aperto' : 'chiuso'}');
    }
    return super.logEvent(eventName, properties: properties);
  }

  @override
  void forgetOnBackends() {
    calls.add('forget gate=${mayTransmit ? 'aperto' : 'chiuso'}');
    super.forgetOnBackends();
  }
}

/// L'interruttore «Statistiche d'uso» del Profilo: l'ordine fra evento,
/// consenso e dissociazione dell'identità lo decide la schermata, quindi va
/// provato sulla schermata e non ricopiato a mano.
void main() {
  late _RecordingClient client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    useSystemSqlite();
  });

  setUp(() {
    TGA.reset();
    client = _RecordingClient();
    TGA.init('proj_test', 'http://localhost', client: client);
  });
  tearDown(TGA.reset);

  testWidgets('spegnere e riaccendere: ordine degli eventi e user_id', (
    tester,
  ) async {
    final consent = ConsentService();
    final analytics = _RecordingAnalytics(consent);

    final app = await ScreenshotApp.start(
      tester,
      theme: ShotTheme.light,
      setup: AppSetup(
        extraOverrides: [
          consentServiceProvider.overrideWithValue(consent),
          analyticsServiceProvider.overrideWithValue(analytics),
        ],
      ),
    );
    // Dopo lo start, che azzera le preferenze finte: consenso dato,
    // statistiche accese, utente identificato.
    await tester.runAsync(() async {
      await consent.load();
      await consent.record(policyVersion: 'test');
    });
    analytics.identifyUser('user-1');

    await app.push('/profile');
    final row = find.text('settings.analytics_title'.tr());
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await app.settle();
    expect(consent.analyticsEnabled, isTrue);

    // Primo tocco: spegne.
    await app.tap(row);
    expect(consent.analyticsEnabled, isFalse);
    expect(analytics.calls, [
      'analytics_opt_out gate=aperto',
      'forget gate=chiuso',
    ]);

    // Secondo tocco: riaccende.
    await app.tap(row);
    expect(consent.analyticsEnabled, isTrue);
    expect(analytics.calls, [
      'analytics_opt_out gate=aperto',
      'forget gate=chiuso',
      'analytics_opt_in gate=aperto',
    ]);

    await tester.runAsync(TGA.flush);
    await app.settle(frames: 2);
    final nomi = client.eventNames
        .where((n) => n.startsWith('analytics_'))
        .toList();
    expect(nomi, ['analytics_opt_out', 'analytics_opt_in']);
    expect(client.proprieta('analytics_opt_out')['user_id'], 'user-1');
    // Dopo il forget l'identità torna sulla sessione col primo evento.
    expect(client.proprieta('analytics_opt_in')['user_id'], 'user-1');

    await app.finish();
  });
}
