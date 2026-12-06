import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pack_log/core/analytics/core_analytics_service.dart';
import 'package:pack_log/core/monitoring/monitoring_service.dart';
import 'package:pack_log/features/ai_input/model/clothing_analysis_exception.dart';
import 'package:pack_log/features/ai_input/service/ai_clothing_analyzer_service.dart';

const _tShirt = {
  'name': 'T-Shirt',
  'category': 'Upper Body',
  'subCategory': 'T-Shirt',
  'baseColor': 'Bianco',
  'pattern': 'Solid',
  'coverage': 'Short-sleeve',
  'fit': 'Regular',
  'warmth': 2,
  'formality': 'Casual',
  'activityTags': ['Everyday'],
  'waterResistance': 0,
  'bulk': 1,
};

/// La risposta di `item-metadata`: un elemento per capo.
String _itemMetadataResponse(List<Map<String, dynamic>> metadata) =>
    jsonEncode({
      'items': [
        for (final m in metadata)
          {'metadata': m, 'app_category': 'vestiti', 'dubbi': []},
      ],
      'note_tecniche': [],
    });

File _fakeImageFile() {
  final f = File('${Directory.systemTemp.path}/test_img.png')
    ..writeAsBytesSync(Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]));
  return f;
}

class MockCoreAnalyticsService extends Mock implements CoreAnalyticsService {}

class MockAppMonitoringService extends Mock implements AppMonitoringService {}

AiClothingAnalyzerService _makeService(
  http.Client mockClient, {
  CoreAnalyticsService? analytics,
  AppMonitoringService? monitoring,
  String Function()? language,
  Future<Uint8List> Function(File)? readImageBytes,
}) => AiClothingAnalyzerService(
  proxyUrl: 'https://fake.supabase.co/functions/v1/item-metadata',
  anonKey: 'fake-anon-key',
  client: mockClient,
  jwtProvider: () => 'fake-jwt-token',
  language: language,
  readImageBytes: readImageBytes,
  analytics: analytics,
  monitoring: monitoring,
);

void main() {
  group('AiClothingAnalyzerService', () {
    test('cancels after file read if operation ownership changed', () async {
      final readStarted = Completer<void>();
      final readBytes = Completer<Uint8List>();
      var stillValid = true;
      var requestCount = 0;
      final service = _makeService(
        MockClient((_) async {
          requestCount++;
          return http.Response(_itemMetadataResponse([_tShirt]), 200);
        }),
        readImageBytes: (_) {
          readStarted.complete();
          return readBytes.future;
        },
      );

      final analysis = service.processClothingItem(
        _fakeImageFile(),
        isStillValid: () => stillValid,
      );
      await readStarted.future;
      stillValid = false;
      readBytes.complete(Uint8List.fromList([1, 2, 3]));

      expect(await analysis, isEmpty);
      expect(requestCount, 0);
    });

    test('throws GptLimitExceededException on HTTP 429', () async {
      final service = _makeService(
        MockClient(
          (_) async =>
              http.Response('{"error":"Monthly GPT limit reached"}', 429),
        ),
      );

      await expectLater(
        service.processClothingItem(_fakeImageFile()),
        throwsA(isA<GptLimitExceededException>()),
      );
    });

    test('manda operation_id quando c\'è', () async {
      http.Request? captured;
      final service = _makeService(
        MockClient((req) async {
          captured = req;
          return http.Response(_itemMetadataResponse([_tShirt]), 200);
        }),
      );

      await service.processClothingItem(_fakeImageFile(), operationId: 'op-1');

      final body = jsonDecode(captured!.body) as Map<String, dynamic>;
      expect(body.keys, ['image_base64', 'lang', 'operation_id']);
      expect(body['operation_id'], 'op-1');
    });

    test(
      'HTTP 409 (la stessa foto è ancora in analisi): errore di rete',
      () async {
        final service = _makeService(
          MockClient(
            (_) async =>
                http.Response('{"error":"Operation in progress"}', 409),
          ),
        );

        await expectLater(
          service.processClothingItem(_fakeImageFile(), operationId: 'op-1'),
          throwsA(isA<AnalysisNetworkException>()),
        );
      },
    );

    for (final (status, errore) in [
      (410, 'Operation expired'),
      (422, 'Operation id reused for another request'),
    ]) {
      test('HTTP $status "$errore": AnalysisStaleOperationException', () async {
        final service = _makeService(
          MockClient(
            (_) async => http.Response(jsonEncode({'error': errore}), status),
          ),
        );

        await expectLater(
          service.processClothingItem(_fakeImageFile(), operationId: 'op-1'),
          throwsA(isA<AnalysisStaleOperationException>()),
        );
      });
    }

    test('throws VisionAnalysisException on HTTP 500', () async {
      final service = _makeService(
        MockClient((_) async => http.Response('{"error":"internal"}', 500)),
      );

      await expectLater(
        service.processClothingItem(_fakeImageFile()),
        throwsA(isA<VisionAnalysisException>()),
      );
    });

    test(
      'throws VisionAnalysisException on HTTP 503 (OpenAI upstream rate limit)',
      () async {
        final service = _makeService(
          MockClient(
            (_) async => http.Response('{"error":"Service unavailable"}', 503),
          ),
        );

        await expectLater(
          service.processClothingItem(_fakeImageFile()),
          throwsA(isA<VisionAnalysisException>()),
        );
      },
    );

    test(
      'throws AnalysisNotAuthenticatedException when jwtProvider returns null',
      () async {
        final service = AiClothingAnalyzerService(
          proxyUrl: 'https://fake.supabase.co/functions/v1/item-metadata',
          anonKey: 'fake-anon-key',
          jwtProvider: () => null,
        );

        await expectLater(
          service.processClothingItem(_fakeImageFile()),
          throwsA(isA<AnalysisNotAuthenticatedException>()),
        );
      },
    );

    group('processClothingItem — success and parsing', () {
      test('returns the ClothingItem list from item-metadata', () async {
        final service = _makeService(
          MockClient(
            (_) async => http.Response(_itemMetadataResponse([_tShirt]), 200),
          ),
        );

        final items = await service.processClothingItem(_fakeImageFile());

        expect(items, hasLength(1));
        expect(items.first.name, 'T-Shirt');
        expect(items.first.category, 'Upper Body');
        expect(items.first.subCategory, 'T-Shirt');
        expect(items.first.baseColor, 'Bianco');
        expect(items.first.warmth, 2);
        expect(items.first.activityTags, ['Everyday']);
        expect(items.first.appCategory, 'vestiti');
        // I campi che la UI non mostra restano per items.ai_metadata.
        expect(items.first.toJson()['waterResistance'], 0);
        expect(items.first.toJson()['bulk'], 1);
      });

      test('returns empty list when no item was recognised', () async {
        // Anche una risposta del modello che non era JSON arriva come [].
        final service = _makeService(
          MockClient(
            (_) async => http.Response(_itemMetadataResponse([]), 200),
          ),
        );

        final items = await service.processClothingItem(_fakeImageFile());
        expect(items, isEmpty);
      });

      test(
        'throws ResponseParsingException on a body that is not JSON',
        () async {
          final service = _makeService(
            MockClient((_) async => http.Response('[broken json', 200)),
          );

          await expectLater(
            service.processClothingItem(_fakeImageFile()),
            throwsA(isA<ResponseParsingException>()),
          );
        },
      );

      test('throws ResponseParsingException when items is missing', () async {
        final service = _makeService(
          MockClient((_) async => http.Response(jsonEncode({}), 200)),
        );

        await expectLater(
          service.processClothingItem(_fakeImageFile()),
          throwsA(isA<ResponseParsingException>()),
        );
      });
    });

    group('Body sent to proxy', () {
      test(
        'envia SOLO image_base64 e lang, niente model/messages/max_tokens/prompt',
        () async {
          http.Request? capturedRequest;
          final service = _makeService(
            MockClient((req) async {
              capturedRequest = req;
              return http.Response(_itemMetadataResponse([_tShirt]), 200);
            }),
          );

          await service.processClothingItem(_fakeImageFile());

          expect(capturedRequest, isNotNull);
          final body =
              jsonDecode(capturedRequest!.body) as Map<String, dynamic>;
          // Solo image_base64 e la lingua. Tutto il resto è server-side.
          expect(body.keys, ['image_base64', 'lang']);
          expect(body['lang'], 'it');
          expect(body['image_base64'], isA<String>());
          expect((body['image_base64'] as String).isNotEmpty, true);
          // Difese esplicite contro regressioni: se qualcuno reintroduce
          // questi campi, l'utente potrebbe iniettarli e bypassare il
          // controllo server-side.
          expect(body.containsKey('model'), false);
          expect(body.containsKey('messages'), false);
          expect(body.containsKey('max_tokens'), false);
          expect(body.containsKey('temperature'), false);
        },
      );

      test(
        'manda la lingua dell\'app: il nome dei capi torna in quella',
        () async {
          http.Request? capturedRequest;
          final service = _makeService(
            MockClient((req) async {
              capturedRequest = req;
              return http.Response(_itemMetadataResponse([_tShirt]), 200);
            }),
            language: () => 'en',
          );

          await service.processClothingItem(_fakeImageFile());

          final body =
              jsonDecode(capturedRequest!.body) as Map<String, dynamic>;
          expect(body['lang'], 'en');
        },
      );
    });

    group('processClothingItem — auth and network', () {
      test('throws AnalysisNotAuthenticatedException on empty JWT', () async {
        final service = AiClothingAnalyzerService(
          proxyUrl: 'https://fake.supabase.co/functions/v1/item-metadata',
          anonKey: 'fake-anon-key',
          jwtProvider: () => '',
        );

        await expectLater(
          service.processClothingItem(_fakeImageFile()),
          throwsA(isA<AnalysisNotAuthenticatedException>()),
        );
      });

      test('throws AnalysisNetworkException on socket/network error', () async {
        final service = _makeService(
          MockClient(
            (_) async => throw const SocketException('Network unreachable'),
          ),
        );

        await expectLater(
          service.processClothingItem(_fakeImageFile()),
          throwsA(isA<AnalysisNetworkException>()),
        );
      });
    });

    group('Analytics tracking', () {
      late MockCoreAnalyticsService mockAnalytics;
      late MockAppMonitoringService mockMonitoring;

      final validResponse = _itemMetadataResponse([_tShirt]);

      setUp(() {
        mockAnalytics = MockCoreAnalyticsService();
        mockMonitoring = MockAppMonitoringService();
        when(() => mockAnalytics.trackAiInputSubmitted()).thenReturn(null);
        when(
          () => mockAnalytics.trackAiInputCompleted(
            itemCount: any(named: 'itemCount'),
          ),
        ).thenReturn(null);
        when(
          () => mockAnalytics.trackAiInputFailed(
            errorType: any(named: 'errorType'),
          ),
        ).thenReturn(null);
        when(
          () => mockMonitoring.captureException(
            any(),
            stackTrace: any(named: 'stackTrace'),
            tags: any(named: 'tags'),
          ),
        ).thenReturn(null);
      });

      test(
        'processClothingItem fires submitted + completed on success',
        () async {
          final service = _makeService(
            MockClient((_) async => http.Response(validResponse, 200)),
            analytics: mockAnalytics,
          );

          await service.processClothingItem(_fakeImageFile());

          verify(() => mockAnalytics.trackAiInputSubmitted()).called(1);
          verify(
            () => mockAnalytics.trackAiInputCompleted(itemCount: 1),
          ).called(1);
          verifyNever(
            () => mockAnalytics.trackAiInputFailed(
              errorType: any(named: 'errorType'),
            ),
          );
        },
      );

      test(
        '429: ai_limit_reached oltre a ai_input_failed, niente Sentry',
        () async {
          final service = _makeService(
            MockClient((_) async => http.Response('{}', 429)),
            analytics: mockAnalytics,
            monitoring: mockMonitoring,
          );

          await expectLater(
            service.processClothingItem(_fakeImageFile()),
            throwsA(isA<GptLimitExceededException>()),
          );

          verify(
            () => mockAnalytics.trackAiLimitReached(feature: 'scan'),
          ).called(1);
          verify(
            () => mockAnalytics.trackAiInputFailed(
              errorType: 'GptLimitExceededException',
            ),
          ).called(1);
          verifyNever(
            () => mockMonitoring.captureException(
              any(),
              stackTrace: any(named: 'stackTrace'),
              tags: any(named: 'tags'),
            ),
          );
        },
      );

      test(
        'processClothingItem fires submitted + failed on error, then rethrows',
        () async {
          final service = _makeService(
            MockClient((_) async => http.Response('{}', 500)),
            analytics: mockAnalytics,
            monitoring: mockMonitoring,
          );

          await expectLater(
            service.processClothingItem(_fakeImageFile()),
            throwsA(isA<VisionAnalysisException>()),
          );

          verify(() => mockAnalytics.trackAiInputSubmitted()).called(1);
          verify(
            () => mockAnalytics.trackAiInputFailed(
              errorType: 'VisionAnalysisException',
            ),
          ).called(1);
          verify(
            () => mockMonitoring.captureException(
              any(),
              stackTrace: any(named: 'stackTrace'),
              tags: any(named: 'tags'),
            ),
          ).called(1);
        },
      );
    });
  });
}
