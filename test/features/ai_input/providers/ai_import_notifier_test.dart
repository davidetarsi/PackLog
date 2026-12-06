import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pack_log/core/analytics/core_analytics_service.dart';
import 'package:pack_log/core/monitoring/monitoring_service.dart';
import 'package:pack_log/core/sync/sync_orchestrator.dart';
import 'package:pack_log/core/sync/sync_provider.dart';
import 'package:pack_log/core/sync/sync_session.dart';
import 'package:pack_log/features/ai_input/model/ai_import_state.dart';
import 'package:pack_log/features/ai_input/model/clothing_analysis_exception.dart';
import 'package:pack_log/features/ai_input/model/clothing_analysis_result.dart';
import 'package:pack_log/features/ai_input/providers/ai_clothing_analyzer_service_provider.dart';
import 'package:pack_log/features/ai_input/providers/ai_import_notifier.dart';
import 'package:pack_log/features/ai_input/service/ai_clothing_analyzer_service.dart';
import 'package:pack_log/features/houses/model/house_model.dart';
import 'package:pack_log/features/houses/repositories/house_repository.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/items/repositories/item_repository.dart';
import 'package:pack_log/features/tour/model/onboarding_state.dart';
import 'package:pack_log/features/tour/providers/post_login_onboarding_provider.dart';
import 'package:pack_log/features/tour/repositories/i_onboarding_repository.dart';
import 'package:pack_log/features/tour/repositories/shared_prefs_onboarding_repository.dart';
import 'package:pack_log/features/ai_input/model/ai_failure_reason.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../helpers/prepared_sync_orchestrator.dart';

// ── Mocks ─────────────────────────────────────────────────────────────────────

class MockAiClothingAnalyzerService extends Mock
    implements AiClothingAnalyzerService {}

class MockItemRepository extends Mock implements ItemRepository {}

class MockHouseRepository extends Mock implements HouseRepository {}

class MockSyncOrchestrator extends PreparedSyncOrchestrator {}

class _SyncSessionContextFake extends Fake implements SyncSessionContext {}

class MockOnboardingRepository extends Mock implements IOnboardingRepository {}

class MockCoreAnalyticsService extends Mock implements CoreAnalyticsService {}

class MockAppMonitoringService extends Mock implements AppMonitoringService {}

// ── Helpers ───────────────────────────────────────────────────────────────────

File _fakeFile() {
  return File('${Directory.systemTemp.path}/test_ai_img.png')
    ..writeAsBytesSync(Uint8List.fromList([137, 80, 78, 71]));
}

ClothingAnalysisResult _fakeResult({String name = 'T-Shirt'}) =>
    ClothingAnalysisResult(
      name: name,
      category: 'Upper Body',
      subCategory: 'T-Shirt',
      baseColor: 'Bianco',
      pattern: 'Solid',
      coverage: 'Short-sleeve',
      fit: 'Regular',
      warmth: 2,
      formality: 'Casual',
      activityTags: const ['Everyday'],
    );

void _stubServiceSuccess(
  MockAiClothingAnalyzerService service,
  List<ClothingAnalysisResult> results,
) {
  when(
    () => service.processClothingItem(
      any(),
      isStillValid: any(named: 'isStillValid'),
      operationId: any(named: 'operationId'),
    ),
  ).thenAnswer((_) async => results);
}

ProviderContainer _makeContainer({
  MockAiClothingAnalyzerService? service,
  MockItemRepository? itemRepo,
  MockHouseRepository? houseRepo,
  SyncOrchestrator? syncOrchestrator,
  MockOnboardingRepository? onboardingRepo,
  MockCoreAnalyticsService? analytics,
  MockAppMonitoringService? monitoring,
}) {
  return ProviderContainer(
    overrides: [
      if (service != null)
        aiClothingAnalyzerServiceProvider.overrideWithValue(service),
      if (itemRepo != null) itemRepositoryProvider.overrideWithValue(itemRepo),
      if (houseRepo != null)
        houseRepositoryProvider.overrideWithValue(houseRepo),
      syncOrchestratorProvider.overrideWith((_) {
        return syncOrchestrator ?? MockSyncOrchestrator();
      }),
      if (onboardingRepo != null)
        onboardingRepositoryProvider.overrideWithValue(onboardingRepo),
      if (analytics != null)
        coreAnalyticsServiceProvider.overrideWithValue(analytics),
      if (monitoring != null)
        monitoringServiceProvider.overrideWithValue(monitoring),
    ],
  );
}

void _setupOnboardingMock(
  MockOnboardingRepository repo, {
  OnboardingStep step = OnboardingStep.aiIntro,
  bool hasExistingHouses = false,
}) {
  when(() => repo.loadStep()).thenAnswer((_) async => step);
  when(() => repo.loadSkippedAi()).thenAnswer((_) async => false);
  when(
    () => repo.loadHasExistingHouses(),
  ).thenAnswer((_) async => hasExistingHouses);
  when(() => repo.loadDefaultHouseId()).thenAnswer((_) async => null);
  when(() => repo.saveStep(any())).thenAnswer((_) async {});
  when(() => repo.saveSkippedAi(any())).thenAnswer((_) async {});
  when(() => repo.saveHasExistingHouses(any())).thenAnswer((_) async {});
  when(() => repo.saveDefaultHouseId(any())).thenAnswer((_) async {});
}

/// Puts a single PhotoGroup into state by running processFiles with a mocked service.
Future<void> _seedOneGroup(
  ProviderContainer container,
  MockAiClothingAnalyzerService service, {
  List<ClothingAnalysisResult>? results,
}) async {
  _stubServiceSuccess(service, results ?? [_fakeResult()]);
  await container.read(aiImportNotifierProvider.notifier).processFiles([
    _fakeFile(),
  ]);
}

// ── Tests ─────────────────────────────────────────────────────────────────────

void main() {
  // processFiles legge la stima dei tempi da SharedPreferences: senza binding
  // e valori mock il plugin non è disponibile nei test unitari.
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  setUpAll(() {
    registerFallbackValue(OnboardingStep.aiIntro);
    registerFallbackValue(File(''));
    registerFallbackValue(_SyncSessionContextFake());
    registerFallbackValue(StackTrace.current);
    registerFallbackValue(() => true);
    registerFallbackValue(<String, String>{});
    registerFallbackValue(<ItemModel>[]);
    registerFallbackValue(
      HouseModel(
        id: '',
        name: '',
        createdAt: DateTime(2024),
        updatedAt: DateTime(2024),
      ),
    );
  });

  // ── build() ────────────────────────────────────────────────────────────────

  group('build()', () {
    test('returns const AiImportState() on initial build', () {
      final container = _makeContainer();
      addTearDown(container.dispose);

      final state = container.read(aiImportNotifierProvider);
      expect(state, const AiImportState());
    });

    test('remainingSlots is 5 on fresh state', () {
      final container = _makeContainer();
      addTearDown(container.dispose);

      final notifier = container.read(aiImportNotifierProvider.notifier);
      expect(notifier.remainingSlots, 5);
    });
  });

  // ── processFiles() ─────────────────────────────────────────────────────────

  group('processFiles()', () {
    test('success: appends one PhotoGroup, isLoading ends false', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);

      await _seedOneGroup(container, service);

      final state = container.read(aiImportNotifierProvider);
      expect(state.photoGroups.length, 1);
      expect(state.photoGroups.first.results.first.name, 'T-Shirt');
      expect(state.isLoading, isFalse);
      expect(state.errorMessage, isNull);
    });

    test('success with 2 files: appends 2 groups', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);

      _stubServiceSuccess(service, [_fakeResult()]);
      await container.read(aiImportNotifierProvider.notifier).processFiles([
        _fakeFile(),
        _fakeFile(),
      ]);

      final state = container.read(aiImportNotifierProvider);
      expect(state.photoGroups.length, 2);
      expect(state.isLoading, isFalse);
    });

    test(
      'GptLimitExceededException: failureReason=limitReached, no groups added',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);

        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenThrow(const GptLimitExceededException('Monthly limit reached'));

        await container.read(aiImportNotifierProvider.notifier).processFiles([
          _fakeFile(),
        ]);

        final state = container.read(aiImportNotifierProvider);
        expect(state.failureReason, AiFailureReason.limitReached);
        // Riprovare non può sbloccare una quota esaurita.
        expect(state.failureReason!.isRetryable, isFalse);
        expect(state.isLoading, isFalse);
        expect(state.photoGroups, isEmpty);
      },
    );

    test(
      'VisionAnalysisException: failureReason=serviceError, isLoading false',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);

        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenThrow(const VisionAnalysisException('Vision failed'));

        await container.read(aiImportNotifierProvider.notifier).processFiles([
          _fakeFile(),
        ]);

        final state = container.read(aiImportNotifierProvider);
        expect(state.failureReason, AiFailureReason.serviceError);
        expect(state.failureReason!.isRetryable, isTrue);
        // Il dettaglio tecnico non deve finire in uno stato leggibile dalla UI.
        expect(state.errorMessage, isNull);
        expect(state.isLoading, isFalse);
      },
    );

    test(
      'partial failure: first file OK, second throws → 1 group + failureReason',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);

        var callCount = 0;
        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenAnswer((_) async {
          callCount++;
          if (callCount == 1) return [_fakeResult()];
          throw const VisionAnalysisException('Second image failed');
        });

        await container.read(aiImportNotifierProvider.notifier).processFiles([
          _fakeFile(),
          _fakeFile(),
        ]);

        final state = container.read(aiImportNotifierProvider);
        expect(state.photoGroups, hasLength(1));
        expect(state.photoGroups.first.results.first.name, 'T-Shirt');
        expect(state.failureReason, AiFailureReason.serviceError);
        expect(state.isLoading, isFalse);
      },
    );

    test(
      'unexpected (non-ClothingAnalysis) exception → failureReason=unknown',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);

        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenThrow(Exception('Unexpected DB error'));

        await container.read(aiImportNotifierProvider.notifier).processFiles([
          _fakeFile(),
        ]);

        final state = container.read(aiImportNotifierProvider);
        expect(state.failureReason, AiFailureReason.unknown);
        expect(state.isLoading, isFalse);
        expect(state.photoGroups, isEmpty);
      },
    );

    test(
      'concurrent call while isLoading is true: second call is a no-op',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);

        // Slow completer that won't resolve until we tell it to
        final completer = Completer<List<ClothingAnalysisResult>>();
        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenAnswer((_) => completer.future);

        // Start first call (don't await — it hangs)
        final firstCall = container
            .read(aiImportNotifierProvider.notifier)
            .processFiles([_fakeFile()]);

        // isLoading should be true immediately after kick-off
        expect(container.read(aiImportNotifierProvider).isLoading, isTrue);

        // Second call while isLoading = true → should be a no-op
        await container.read(aiImportNotifierProvider.notifier).processFiles([
          _fakeFile(),
        ]);

        // Only 1 service call was ever made
        verify(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).called(1);

        // Resolve the hanging first call so the container can dispose cleanly
        completer.complete([_fakeResult()]);
        await firstCall;
      },
    );

    test('reset_invalidates_pending_analysis', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);
      final pending = Completer<List<ClothingAnalysisResult>>();
      when(
        () => service.processClothingItem(
          any(),
          isStillValid: any(named: 'isStillValid'),
          operationId: any(named: 'operationId'),
        ),
      ).thenAnswer((_) => pending.future);
      final notifier = container.read(aiImportNotifierProvider.notifier);
      final work = notifier.processFiles([_fakeFile()]);
      notifier.reset();
      pending.complete([_fakeResult()]);
      await work;
      expect(container.read(aiImportNotifierProvider), const AiImportState());
    });

    test('reset then new request is not cleared by the old finally', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);
      final pending = Completer<List<ClothingAnalysisResult>>();
      var calls = 0;
      when(
        () => service.processClothingItem(
          any(),
          isStillValid: any(named: 'isStillValid'),
          operationId: any(named: 'operationId'),
        ),
      ).thenAnswer((_) {
        calls++;
        return calls == 1
            ? pending.future
            : Future.value([_fakeResult(name: 'B')]);
      });
      final notifier = container.read(aiImportNotifierProvider.notifier);
      final oldWork = notifier.processFiles([_fakeFile()]);
      notifier.reset();
      await notifier.processFiles([_fakeFile()]);
      expect(container.read(aiImportNotifierProvider).isLoading, isFalse);
      expect(
        container
            .read(aiImportNotifierProvider)
            .photoGroups
            .single
            .results
            .single
            .name,
        'B',
      );
      pending.complete([_fakeResult(name: 'A')]);
      await oldWork;
      expect(
        container
            .read(aiImportNotifierProvider)
            .photoGroups
            .single
            .results
            .single
            .name,
        'B',
      );
    });

    test('same owner id on a new orchestrator clears idle results', () async {
      final service = MockAiClothingAnalyzerService();
      final oldSync = MockSyncOrchestrator();
      final container = ProviderContainer(
        overrides: [
          aiClothingAnalyzerServiceProvider.overrideWithValue(service),
          syncOrchestratorProvider.overrideWithValue(oldSync),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(aiImportNotifierProvider.notifier);
      _stubServiceSuccess(service, [_fakeResult(name: 'A')]);
      await notifier.processFiles([_fakeFile()]);
      container.updateOverrides([
        aiClothingAnalyzerServiceProvider.overrideWithValue(service),
        syncOrchestratorProvider.overrideWithValue(MockSyncOrchestrator()),
      ]);
      _stubServiceSuccess(service, [_fakeResult(name: 'B')]);
      await notifier.processFiles([_fakeFile()]);
      expect(
        container
            .read(aiImportNotifierProvider)
            .photoGroups
            .single
            .results
            .single
            .name,
        'B',
      );
    });

    test(
      'entrypoint reset-house-scan keeps the new owner house selection',
      () async {
        final service = MockAiClothingAnalyzerService();
        final oldSync = MockSyncOrchestrator();
        final container = ProviderContainer(
          overrides: [
            aiClothingAnalyzerServiceProvider.overrideWithValue(service),
            syncOrchestratorProvider.overrideWithValue(oldSync),
          ],
        );
        addTearDown(container.dispose);
        final notifier = container.read(aiImportNotifierProvider.notifier);
        container.updateOverrides([
          aiClothingAnalyzerServiceProvider.overrideWithValue(service),
          syncOrchestratorProvider.overrideWithValue(MockSyncOrchestrator()),
        ]);

        notifier
          ..reset()
          ..setSelectedHouseId('house-B');
        _stubServiceSuccess(service, [_fakeResult(name: 'B')]);
        await notifier.processFiles([_fakeFile()]);

        final state = container.read(aiImportNotifierProvider);
        expect(state.selectedHouseId, 'house-B');
        expect(state.photoGroups.single.results.single.name, 'B');
      },
    );

    test('new orchestrator accepts B before old analysis completes', () async {
      final service = MockAiClothingAnalyzerService();
      final oldSync = MockSyncOrchestrator();
      final container = ProviderContainer(
        overrides: [
          aiClothingAnalyzerServiceProvider.overrideWithValue(service),
          syncOrchestratorProvider.overrideWithValue(oldSync),
        ],
      );
      addTearDown(container.dispose);
      final oldResult = Completer<List<ClothingAnalysisResult>>();
      var calls = 0;
      when(
        () => service.processClothingItem(
          any(),
          isStillValid: any(named: 'isStillValid'),
          operationId: any(named: 'operationId'),
        ),
      ).thenAnswer((_) {
        calls++;
        return calls == 1
            ? oldResult.future
            : Future.value([_fakeResult(name: 'B')]);
      });
      final notifier = container.read(aiImportNotifierProvider.notifier);
      final workA = notifier.processFiles([_fakeFile()]);
      container.updateOverrides([
        aiClothingAnalyzerServiceProvider.overrideWithValue(service),
        syncOrchestratorProvider.overrideWithValue(MockSyncOrchestrator()),
      ]);
      await notifier.processFiles([_fakeFile()]);
      oldResult.complete([_fakeResult(name: 'A')]);
      await workA;
      expect(
        container
            .read(aiImportNotifierProvider)
            .photoGroups
            .single
            .results
            .single
            .name,
        'B',
      );
    });

    test('does not analyze until the current owner session is ready', () async {
      final service = MockAiClothingAnalyzerService();
      final sync = PreparedSyncOrchestrator(userId: 'test-user', ready: false);
      final container = ProviderContainer(
        overrides: [
          aiClothingAnalyzerServiceProvider.overrideWithValue(service),
          syncOrchestratorProvider.overrideWithValue(sync),
        ],
      );
      addTearDown(container.dispose);
      await container.read(aiImportNotifierProvider.notifier).processFiles([
        _fakeFile(),
      ]);
      verifyNever(
        () => service.processClothingItem(
          any(),
          isStillValid: any(named: 'isStillValid'),
          operationId: any(named: 'operationId'),
        ),
      );
      expect(container.read(aiImportNotifierProvider).isLoading, isFalse);
    });
  });

  // ── retryFailed() ──────────────────────────────────────────────────────────

  group('retryFailed()', () {
    test(
      'un operation id che non vale più: Riprova ne usa uno nuovo',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);
        final file = File('${Directory.systemTemp.path}/op_stale.png')
          ..writeAsBytesSync(Uint8List.fromList([4]));
        final ids = <String?>[];
        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenAnswer((invocation) async {
          ids.add(invocation.namedArguments[#operationId] as String?);
          if (ids.length == 1) {
            throw const AnalysisStaleOperationException('scaduta');
          }
          return [_fakeResult(name: 'A')];
        });

        final notifier = container.read(aiImportNotifierProvider.notifier);
        await notifier.processFiles([file]);
        await notifier.retryFailed();

        expect(ids, hasLength(2));
        expect(ids[1], isNot(ids[0]));
      },
    );

    test(
      'la stessa foto riprovata ha lo stesso operation id; dopo reset è nuovo',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);
        final file = File('${Directory.systemTemp.path}/op_id.png')
          ..writeAsBytesSync(Uint8List.fromList([3]));
        final ids = <String?>[];
        var fails = true;
        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenAnswer((invocation) async {
          ids.add(invocation.namedArguments[#operationId] as String?);
          if (fails) throw const AnalysisNetworkException('down');
          return [_fakeResult(name: 'A')];
        });

        final notifier = container.read(aiImportNotifierProvider.notifier);
        await notifier.processFiles([file]);
        fails = false;
        await notifier.retryFailed();
        notifier.reset();
        await notifier.processFiles([file]);

        expect(ids, hasLength(3));
        expect(ids[0], isNotNull);
        expect(ids[1], ids[0]);
        expect(ids[2], isNot(ids[0]));
      },
    );

    test(
      'riprocessa solo le foto non riuscite, senza duplicare i gruppi',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);

        final fileA = File('${Directory.systemTemp.path}/retry_a.png')
          ..writeAsBytesSync(Uint8List.fromList([1]));
        final fileB = File('${Directory.systemTemp.path}/retry_b.png')
          ..writeAsBytesSync(Uint8List.fromList([2]));

        // Primo giro: A passa, B fallisce.
        var call = 0;
        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenAnswer((_) async {
          call++;
          if (call == 1) return [_fakeResult(name: 'A')];
          throw const AnalysisNetworkException('down');
        });

        final notifier = container.read(aiImportNotifierProvider.notifier);
        await notifier.processFiles([fileA, fileB]);

        expect(
          container.read(aiImportNotifierProvider).photoGroups,
          hasLength(1),
        );
        expect(
          container.read(aiImportNotifierProvider).failureReason,
          AiFailureReason.network,
        );

        // Secondo giro: solo B, che stavolta passa.
        when(
          () => service.processClothingItem(
            any(),
            isStillValid: any(named: 'isStillValid'),
            operationId: any(named: 'operationId'),
          ),
        ).thenAnswer((_) async => [_fakeResult(name: 'B')]);
        await notifier.retryFailed();

        final state = container.read(aiImportNotifierProvider);
        // Due gruppi, non tre: A non è stato rianalizzato.
        expect(state.photoGroups, hasLength(2));
        expect(state.photoGroups.map((g) => g.results.first.name), ['A', 'B']);
        expect(state.failureReason, isNull);
      },
    );

    test('è un no-op se non è rimasto nulla da riprovare', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);

      await _seedOneGroup(container, service);
      clearInteractions(service);

      await container.read(aiImportNotifierProvider.notifier).retryFailed();
      verifyNever(
        () => service.processClothingItem(
          any(),
          isStillValid: any(named: 'isStillValid'),
          operationId: any(named: 'operationId'),
        ),
      );
    });
  });

  // ── inclusion and existing item links ─────────────────────────────────────

  group('setIncluded()', () {
    test('exclusion keeps the item visible and can be reversed', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);

      await _seedOneGroup(
        container,
        service,
        results: [
          _fakeResult(name: 'T-Shirt'),
          _fakeResult(name: 'Jeans'),
        ],
      );

      final notifier = container.read(aiImportNotifierProvider.notifier);
      notifier.setIncluded(0, 0, false);

      var group = container.read(aiImportNotifierProvider).photoGroups.first;
      expect(group.results, hasLength(2));
      expect(notifier.allResults, hasLength(2));
      expect(group.excluded, {0});
      expect(notifier.newCount, 1);

      notifier.setIncluded(0, 0, true);
      group = container.read(aiImportNotifierProvider).photoGroups.first;
      expect(group.excluded, isEmpty);
      expect(notifier.newCount, 2);
    });
  });

  // ── updateItemName() ───────────────────────────────────────────────────────

  group('updateItemName()', () {
    test(
      'updates name at correct group/item position; other items unchanged',
      () async {
        final service = MockAiClothingAnalyzerService();
        final container = _makeContainer(service: service);
        addTearDown(container.dispose);

        await _seedOneGroup(
          container,
          service,
          results: [
            _fakeResult(name: 'T-Shirt'),
            _fakeResult(name: 'Jeans'),
          ],
        );

        container
            .read(aiImportNotifierProvider.notifier)
            .updateItemName(0, 0, 'Polo');

        final state = container.read(aiImportNotifierProvider);
        expect(state.photoGroups.first.results[0].name, 'Polo');
        expect(state.photoGroups.first.results[1].name, 'Jeans');
      },
    );

    test('multi-group: update in group 1 does not affect group 0', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);

      // Seed two separate groups (one call each).
      _stubServiceSuccess(service, [_fakeResult(name: 'T-Shirt')]);
      await container.read(aiImportNotifierProvider.notifier).processFiles([
        _fakeFile(),
      ]);
      _stubServiceSuccess(service, [_fakeResult(name: 'Jeans')]);
      await container.read(aiImportNotifierProvider.notifier).processFiles([
        _fakeFile(),
      ]);

      container
          .read(aiImportNotifierProvider.notifier)
          .updateItemName(1, 0, 'Pantaloni');

      final state = container.read(aiImportNotifierProvider);
      expect(state.photoGroups[0].results[0].name, 'T-Shirt');
      expect(state.photoGroups[1].results[0].name, 'Pantaloni');
    });
  });

  // ── updateResult() ─────────────────────────────────────────────────────────

  group('updateResult()', () {
    test('sostituisce il capo nel gruppo e nella posizione giusti', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);

      await _seedOneGroup(
        container,
        service,
        results: [
          _fakeResult(name: 'T-Shirt'),
          _fakeResult(name: 'Jeans'),
        ],
      );
      final edited = _fakeResult(name: 'Polo').copyWith(warmth: 5);

      container
          .read(aiImportNotifierProvider.notifier)
          .updateResult(0, 0, edited);

      final results = container
          .read(aiImportNotifierProvider)
          .photoGroups
          .first
          .results;
      expect(results[0], edited);
      expect(results[0].name, 'Polo');
      expect(results[1].name, 'Jeans');
    });
  });

  // ── analitica dei dettagli cambiati dalla scheda ───────────────────────────

  group('saveItems() e dettagli cambiati dalla scheda', () {
    test(
      'traccia item_details_edited (scan) solo per il capo con dettagli cambiati',
      () async {
        final service = MockAiClothingAnalyzerService();
        final itemRepo = MockItemRepository();
        final syncOrchestrator = MockSyncOrchestrator();
        final analytics = MockCoreAnalyticsService();
        final container = _makeContainer(
          service: service,
          itemRepo: itemRepo,
          syncOrchestrator: syncOrchestrator,
          analytics: analytics,
        );
        addTearDown(container.dispose);

        when(
          () => itemRepo.saveAiItemsToHouse(
            houseId: any(named: 'houseId'),
            newItems: any(named: 'newItems'),
          ),
        ).thenAnswer((_) async {});
        when(() => syncOrchestrator.requestSync()).thenReturn(null);

        await _seedOneGroup(
          container,
          service,
          results: [
            _fakeResult(name: 'T-Shirt'),
            _fakeResult(name: 'Jeans'),
          ],
        );
        final notifier = container.read(aiImportNotifierProvider.notifier);
        // Il primo capo: scaldato dalla scheda. Il secondo: solo il nome.
        notifier.updateResult(
          0,
          0,
          _fakeResult(name: 'T-Shirt').copyWith(warmth: 5),
        );
        notifier.updateItemName(0, 1, 'Pantaloni');
        notifier.setSelectedHouseId('house-99');

        await notifier.saveItems();

        // Una sola chiamata, quella del capo con il calore cambiato.
        final args = verify(
          () => analytics.trackItemDetailsEdited(
            source: captureAny(named: 'source'),
            fields: captureAny(named: 'fields'),
          ),
        ).captured;
        expect(args, [
          'scan',
          ['warmth'],
        ]);
        // Nessun dubbio, ma un campo corretto: si sa che GPT ha sbagliato
        // senza che Jev lo segnalasse.
        verify(
          () => analytics.trackAiScanDoubtResolved(
            doubtFields: [],
            choseJev: [],
            keptGpt: [],
            otherValue: [],
            correctedWithoutDoubt: ['warmth'],
            subCategory: 'T-Shirt',
          ),
        ).called(1);
        verify(
          () => analytics.trackAiItemsSaved(
            count: 2,
            isOnboarding: false,
            found: 2,
            excluded: 0,
            renamed: 1,
            detailsEdited: 1,
            photos: 1,
            excludedTypes: [],
            renamedTypes: ['T-Shirt'],
          ),
        ).called(1);
      },
    );

    test('un errore dell analytics non fa fallire il salvataggio', () async {
      final service = MockAiClothingAnalyzerService();
      final itemRepo = MockItemRepository();
      final syncOrchestrator = MockSyncOrchestrator();
      final analytics = MockCoreAnalyticsService();
      final container = _makeContainer(
        service: service,
        itemRepo: itemRepo,
        syncOrchestrator: syncOrchestrator,
        analytics: analytics,
      );
      addTearDown(container.dispose);
      when(
        () => itemRepo.saveAiItemsToHouse(
          houseId: any(named: 'houseId'),
          newItems: any(named: 'newItems'),
        ),
      ).thenAnswer((_) async {});
      when(() => syncOrchestrator.requestSync()).thenReturn(null);
      when(
        () => analytics.trackAiItemsSaved(
          count: any(named: 'count'),
          isOnboarding: any(named: 'isOnboarding'),
          found: any(named: 'found'),
          excluded: any(named: 'excluded'),
          renamed: any(named: 'renamed'),
          detailsEdited: any(named: 'detailsEdited'),
          photos: any(named: 'photos'),
          excludedTypes: any(named: 'excludedTypes'),
          renamedTypes: any(named: 'renamedTypes'),
        ),
      ).thenThrow(StateError('analytics rotto'));

      await _seedOneGroup(container, service, results: [_fakeResult()]);
      final notifier = container.read(aiImportNotifierProvider.notifier)
        ..setSelectedHouseId('house-99');
      await notifier.saveItems();

      // Gli oggetti sono salvati: lo stato si svuota, nessun errore (un
      // errore lascerebbe i risultati e un nuovo tocco li salverebbe due volte).
      final state = container.read(aiImportNotifierProvider);
      expect(state.errorMessage, isNull);
      expect(state.photoGroups, isEmpty);
    });

    test('un capo escluso non produce evento', () async {
      final service = MockAiClothingAnalyzerService();
      final itemRepo = MockItemRepository();
      final syncOrchestrator = MockSyncOrchestrator();
      final analytics = MockCoreAnalyticsService();
      final container = _makeContainer(
        service: service,
        itemRepo: itemRepo,
        syncOrchestrator: syncOrchestrator,
        analytics: analytics,
      );
      addTearDown(container.dispose);

      when(
        () => itemRepo.saveAiItemsToHouse(
          houseId: any(named: 'houseId'),
          newItems: any(named: 'newItems'),
        ),
      ).thenAnswer((_) async {});
      when(() => syncOrchestrator.requestSync()).thenReturn(null);

      await _seedOneGroup(
        container,
        service,
        results: [
          _fakeResult(name: 'T-Shirt'),
          _fakeResult(name: 'Jeans'),
        ],
      );
      final notifier = container.read(aiImportNotifierProvider.notifier);
      notifier.updateResult(
        0,
        1,
        _fakeResult(name: 'Jeans').copyWith(warmth: 1),
      );
      notifier.setIncluded(0, 1, false);
      notifier.setSelectedHouseId('house-99');

      await notifier.saveItems();

      verifyNever(
        () => analytics.trackItemDetailsEdited(
          source: any(named: 'source'),
          fields: any(named: 'fields'),
        ),
      );
    });
  });

  // ── setSelectedHouseId() ───────────────────────────────────────────────────

  group('setSelectedHouseId()', () {
    test('updates selectedHouseId in state', () {
      final container = _makeContainer();
      addTearDown(container.dispose);

      container
          .read(aiImportNotifierProvider.notifier)
          .setSelectedHouseId('house-42');

      final state = container.read(aiImportNotifierProvider);
      expect(state.selectedHouseId, 'house-42');
    });

    test('changing house preserves exclusions and results', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);

      await _seedOneGroup(
        container,
        service,
        results: [
          _fakeResult(name: 'T-Shirt'),
          _fakeResult(name: 'Jeans'),
        ],
      );
      final notifier = container.read(aiImportNotifierProvider.notifier)
        ..setSelectedHouseId('house-1')
        ..setIncluded(0, 0, false);
      _stubServiceSuccess(service, [_fakeResult(name: 'Felpa')]);
      await notifier.processFiles([_fakeFile()]);

      notifier.setSelectedHouseId('house-2');
      final groups = container.read(aiImportNotifierProvider).photoGroups;
      expect(
        container.read(aiImportNotifierProvider).selectedHouseId,
        'house-2',
      );
      expect(groups, hasLength(2));
      expect(groups[0].excluded, {0});
      expect(groups[0].results, hasLength(2));
      expect(notifier.newCount, 2);
    });
  });

  // ── reset() ────────────────────────────────────────────────────────────────

  group('reset()', () {
    test('resets state to const AiImportState()', () async {
      final service = MockAiClothingAnalyzerService();
      final container = _makeContainer(service: service);
      addTearDown(container.dispose);

      await _seedOneGroup(container, service);
      container
          .read(aiImportNotifierProvider.notifier)
          .setSelectedHouseId('h1');

      container.read(aiImportNotifierProvider.notifier).reset();

      final state = container.read(aiImportNotifierProvider);
      expect(state, const AiImportState());
    });
  });

  // ── saveItems() ────────────────────────────────────────────────────────────

  group('saveItems()', () {
    test(
      'sync hook failure does not make a committed batch resavable',
      () async {
        final service = MockAiClothingAnalyzerService();
        final itemRepo = MockItemRepository();
        final sync = MockSyncOrchestrator();
        final monitoring = MockAppMonitoringService();
        final container = _makeContainer(
          service: service,
          itemRepo: itemRepo,
          syncOrchestrator: sync,
          monitoring: monitoring,
        );
        addTearDown(container.dispose);
        when(
          () => itemRepo.saveAiItemsToHouse(
            houseId: any(named: 'houseId'),
            newItems: any(named: 'newItems'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => sync.requestSync(),
        ).thenThrow(StateError('sync hook failed'));
        when(
          () => monitoring.captureException(
            any(),
            stackTrace: any(named: 'stackTrace'),
            tags: any(named: 'tags'),
          ),
        ).thenReturn(null);
        await _seedOneGroup(container, service);
        final notifier = container.read(aiImportNotifierProvider.notifier)
          ..setSelectedHouseId('house-99');

        await notifier.saveItems();

        verify(
          () => itemRepo.saveAiItemsToHouse(
            houseId: 'house-99',
            newItems: any(named: 'newItems'),
          ),
        ).called(1);
        expect(container.read(aiImportNotifierProvider), const AiImportState());
        verify(
          () => monitoring.captureException(
            any(),
            stackTrace: any(named: 'stackTrace'),
            tags: any(named: 'tags'),
          ),
        ).called(1);
      },
    );

    test('save_then_close_keeps_confirmed_items', () async {
      final service = MockAiClothingAnalyzerService();
      final itemRepo = MockItemRepository();
      final sync = MockSyncOrchestrator();
      final container = _makeContainer(
        service: service,
        itemRepo: itemRepo,
        syncOrchestrator: sync,
      );
      addTearDown(container.dispose);
      final pending = Completer<void>();
      final entered = Completer<void>();
      when(
        () => itemRepo.saveAiItemsToHouse(
          houseId: any(named: 'houseId'),
          newItems: any(named: 'newItems'),
        ),
      ).thenAnswer((_) {
        entered.complete();
        return pending.future;
      });
      when(() => sync.requestSync()).thenReturn(null);
      await _seedOneGroup(container, service);
      final notifier = container.read(aiImportNotifierProvider.notifier)
        ..setSelectedHouseId('house-99');
      final save = notifier.saveItems();
      await entered.future;
      notifier.reset();
      pending.complete();
      await save;
      verify(
        () => itemRepo.saveAiItemsToHouse(
          houseId: 'house-99',
          newItems: any(named: 'newItems'),
        ),
      ).called(1);
      expect(container.read(aiImportNotifierProvider), const AiImportState());
    });
    test(
      'null selectedHouseId: sets errorMessage, does NOT call repository',
      () async {
        final itemRepo = MockItemRepository();
        final container = _makeContainer(itemRepo: itemRepo);
        addTearDown(container.dispose);

        await container.read(aiImportNotifierProvider.notifier).saveItems();

        final state = container.read(aiImportNotifierProvider);
        expect(state.errorMessage, isNotNull);
        // easy_localization returns the key itself in tests
        expect(state.errorMessage, contains('ai_import.no_house_selected'));
        verifyNever(() => itemRepo.insertMultipleItems(any()));
      },
    );

    test('empty results: returns early, state unchanged', () async {
      final itemRepo = MockItemRepository();
      final container = _makeContainer(itemRepo: itemRepo);
      addTearDown(container.dispose);

      container
          .read(aiImportNotifierProvider.notifier)
          .setSelectedHouseId('house-1');
      // No processFiles call → there are no scan results

      await container.read(aiImportNotifierProvider.notifier).saveItems();

      verifyNever(
        () => itemRepo.saveAiItemsToHouse(
          houseId: any(named: 'houseId'),
          newItems: any(named: 'newItems'),
        ),
      );
      expect(container.read(aiImportNotifierProvider).isLoading, isFalse);
    });

    test(
      'success: calls insertMultipleItems with correct houseId, aiMetadata non-null, state resets',
      () async {
        final service = MockAiClothingAnalyzerService();
        final itemRepo = MockItemRepository();
        final syncOrchestrator = MockSyncOrchestrator();
        final container = _makeContainer(
          service: service,
          itemRepo: itemRepo,
          syncOrchestrator: syncOrchestrator,
        );
        addTearDown(container.dispose);

        when(
          () => itemRepo.saveAiItemsToHouse(
            houseId: any(named: 'houseId'),
            newItems: any(named: 'newItems'),
          ),
        ).thenAnswer((_) async {});
        when(() => syncOrchestrator.requestSync()).thenReturn(null);

        await _seedOneGroup(container, service);
        container
            .read(aiImportNotifierProvider.notifier)
            .setSelectedHouseId('house-99');

        await container.read(aiImportNotifierProvider.notifier).saveItems();

        final captured = verify(
          () => itemRepo.saveAiItemsToHouse(
            houseId: captureAny(named: 'houseId'),
            newItems: captureAny(named: 'newItems'),
          ),
        ).captured;
        final items = captured[1] as List<ItemModel>;

        expect(items.length, 1);
        expect(items.first.houseId, 'house-99');
        expect(items.first.aiMetadata, isNotNull);
        expect(captured[0], 'house-99');

        // State resets after success
        expect(container.read(aiImportNotifierProvider), const AiImportState());
      },
    );

    test('error from repository: sets errorMessage, isLoading false', () async {
      final service = MockAiClothingAnalyzerService();
      final itemRepo = MockItemRepository();
      final syncOrchestrator = MockSyncOrchestrator();
      final container = _makeContainer(
        service: service,
        itemRepo: itemRepo,
        syncOrchestrator: syncOrchestrator,
      );
      addTearDown(container.dispose);

      when(
        () => itemRepo.saveAiItemsToHouse(
          houseId: any(named: 'houseId'),
          newItems: any(named: 'newItems'),
        ),
      ).thenThrow(Exception('DB write failed'));
      when(() => syncOrchestrator.requestSync()).thenReturn(null);

      await _seedOneGroup(container, service);
      container
          .read(aiImportNotifierProvider.notifier)
          .setSelectedHouseId('house-99');

      await container.read(aiImportNotifierProvider.notifier).saveItems();

      final state = container.read(aiImportNotifierProvider);
      expect(state.errorMessage, isNotNull);
      expect(state.isLoading, isFalse);
    });

    test('durante il salvataggio una nuova analisi è ignorata', () async {
      final service = MockAiClothingAnalyzerService();
      final itemRepo = MockItemRepository();
      final syncOrchestrator = MockSyncOrchestrator();
      final container = _makeContainer(
        service: service,
        itemRepo: itemRepo,
        syncOrchestrator: syncOrchestrator,
      );
      addTearDown(container.dispose);
      final saving = Completer<void>();
      when(
        () => itemRepo.saveAiItemsToHouse(
          houseId: any(named: 'houseId'),
          newItems: any(named: 'newItems'),
        ),
      ).thenAnswer((_) => saving.future);
      when(() => syncOrchestrator.requestSync()).thenReturn(null);

      await _seedOneGroup(container, service);
      final notifier = container.read(aiImportNotifierProvider.notifier)
        ..setSelectedHouseId('house-1');
      final save = notifier.saveItems();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(aiImportNotifierProvider).isLoading, isTrue);

      await notifier.processFiles([_fakeFile()]);
      expect(
        container.read(aiImportNotifierProvider).photoGroups,
        hasLength(1),
      );
      verify(
        () => service.processClothingItem(
          any(),
          isStillValid: any(named: 'isStillValid'),
          operationId: any(named: 'operationId'),
        ),
      ).called(1);

      saving.complete();
      expect(await save, isTrue);
      expect(container.read(aiImportNotifierProvider).isLoading, isFalse);
    });

    test('durante l\'analisi il salvataggio è ignorato', () async {
      final service = MockAiClothingAnalyzerService();
      final itemRepo = MockItemRepository();
      final container = _makeContainer(service: service, itemRepo: itemRepo);
      addTearDown(container.dispose);
      await _seedOneGroup(container, service);
      final notifier = container.read(aiImportNotifierProvider.notifier)
        ..setSelectedHouseId('house-1');

      final analysis = Completer<List<ClothingAnalysisResult>>();
      when(
        () => service.processClothingItem(
          any(),
          isStillValid: any(named: 'isStillValid'),
          operationId: any(named: 'operationId'),
        ),
      ).thenAnswer((_) => analysis.future);
      final processing = notifier.processFiles([_fakeFile()]);
      expect(container.read(aiImportNotifierProvider).isLoading, isTrue);

      expect(await notifier.saveItems(), isFalse);
      verifyNever(
        () => itemRepo.saveAiItemsToHouse(
          houseId: any(named: 'houseId'),
          newItems: any(named: 'newItems'),
        ),
      );

      analysis.complete([_fakeResult(name: 'Felpa')]);
      await processing;
      expect(
        container.read(aiImportNotifierProvider).photoGroups,
        hasLength(2),
      );
    });

    test('saves only the included new items in one repository call', () async {
      final service = MockAiClothingAnalyzerService();
      final itemRepo = MockItemRepository();
      final syncOrchestrator = MockSyncOrchestrator();
      final analytics = MockCoreAnalyticsService();
      final container = _makeContainer(
        service: service,
        itemRepo: itemRepo,
        syncOrchestrator: syncOrchestrator,
        analytics: analytics,
      );
      addTearDown(container.dispose);
      when(
        () => itemRepo.saveAiItemsToHouse(
          houseId: any(named: 'houseId'),
          newItems: any(named: 'newItems'),
        ),
      ).thenAnswer((_) async {});
      when(() => syncOrchestrator.requestSync()).thenReturn(null);

      await _seedOneGroup(
        container,
        service,
        results: [
          _fakeResult(name: 'T-Shirt'),
          _fakeResult(name: 'Jeans'),
          _fakeResult(name: 'Felpa'),
          _fakeResult(name: 'Gonna'),
        ],
      );
      container.read(aiImportNotifierProvider.notifier)
        ..setSelectedHouseId('house-99')
        ..setIncluded(0, 0, false);

      await container.read(aiImportNotifierProvider.notifier).saveItems();

      final captured = verify(
        () => itemRepo.saveAiItemsToHouse(
          houseId: captureAny(named: 'houseId'),
          newItems: captureAny(named: 'newItems'),
        ),
      ).captured;
      final inserted = captured[1] as List<ItemModel>;
      expect(captured[0], 'house-99');
      expect(inserted.map((item) => item.name), ['Jeans', 'Felpa', 'Gonna']);
      verify(
        () => analytics.trackAiItemsSaved(
          count: 3,
          isOnboarding: false,
          found: 4,
          excluded: 1,
          renamed: 0,
          detailsEdited: 0,
          photos: 1,
          excludedTypes: ['T-Shirt'],
          renamedTypes: [],
        ),
      ).called(1);
      verifyNever(() => itemRepo.insertMultipleItems(any()));
    });

    test(
      'ignores a second submission while the first save is pending',
      () async {
        final service = MockAiClothingAnalyzerService();
        final itemRepo = MockItemRepository();
        final syncOrchestrator = MockSyncOrchestrator();
        final container = _makeContainer(
          service: service,
          itemRepo: itemRepo,
          syncOrchestrator: syncOrchestrator,
        );
        addTearDown(container.dispose);
        final saveCompleter = Completer<void>();
        when(
          () => itemRepo.saveAiItemsToHouse(
            houseId: any(named: 'houseId'),
            newItems: any(named: 'newItems'),
          ),
        ).thenAnswer((_) => saveCompleter.future);
        when(() => syncOrchestrator.requestSync()).thenReturn(null);
        await _seedOneGroup(container, service);
        final notifier = container.read(aiImportNotifierProvider.notifier)
          ..setSelectedHouseId('house-99');
        expect(notifier.newCount, 1);

        final firstSave = notifier.saveItems();
        expect(container.read(aiImportNotifierProvider).isLoading, isTrue);
        await notifier.saveItems();
        verify(
          () => itemRepo.saveAiItemsToHouse(
            houseId: any(named: 'houseId'),
            newItems: any(named: 'newItems'),
          ),
        ).called(1);

        saveCompleter.complete();
        await firstSave;
      },
    );
  });

  // ── saveItemsOnboarding() ──────────────────────────────────────────────────

  group('saveItemsOnboarding()', () {
    test(
      'completeAi failure keeps saved items cleared and exposes save error',
      () async {
        final service = MockAiClothingAnalyzerService();
        final houseRepo = MockHouseRepository();
        final itemRepo = MockItemRepository();
        final sync = MockSyncOrchestrator();
        final monitoring = MockAppMonitoringService();
        final onboardingRepo = MockOnboardingRepository();
        final container = _makeContainer(
          service: service,
          houseRepo: houseRepo,
          itemRepo: itemRepo,
          syncOrchestrator: sync,
          monitoring: monitoring,
          onboardingRepo: onboardingRepo,
        );
        addTearDown(container.dispose);
        when(
          () => houseRepo.createHouseWithItems(any(), any()),
        ).thenAnswer((_) async => 'new-house-id');
        when(
          () => itemRepo.getItemsByHouseId(any()),
        ).thenAnswer((_) async => []);
        when(() => sync.requestSync()).thenReturn(null);
        when(
          () => monitoring.captureException(
            any(),
            stackTrace: any(named: 'stackTrace'),
            tags: any(named: 'tags'),
          ),
        ).thenReturn(null);
        _setupOnboardingMock(onboardingRepo, hasExistingHouses: true);
        when(
          () => onboardingRepo.saveStep(any()),
        ).thenThrow(StateError('completeAi failed'));
        await container.read(postLoginOnboardingProvider.future);
        await _seedOneGroup(container, service);

        final saved = await container
            .read(aiImportNotifierProvider.notifier)
            .saveItemsOnboarding();

        expect(saved, isFalse);
        verify(() => houseRepo.createHouseWithItems(any(), any())).called(1);
        final state = container.read(aiImportNotifierProvider);
        expect(state.photoGroups, isEmpty);
        expect(state.errorMessage, contains('ai_import.save_error'));
      },
    );

    test('account preparation waits for local completeAi to finish', () async {
      final service = MockAiClothingAnalyzerService();
      final houseRepo = MockHouseRepository();
      final itemRepo = MockItemRepository();
      final sync = MockSyncOrchestrator();
      final monitoring = MockAppMonitoringService();
      final onboardingRepo = MockOnboardingRepository();
      final container = _makeContainer(
        service: service,
        houseRepo: houseRepo,
        itemRepo: itemRepo,
        syncOrchestrator: sync,
        onboardingRepo: onboardingRepo,
        monitoring: monitoring,
      );
      addTearDown(container.dispose);
      final completionEntered = Completer<void>();
      final finishCompletion = Completer<void>();
      var accountBPrepared = false;
      when(
        () => houseRepo.createHouseWithItems(any(), any()),
      ).thenAnswer((_) async => 'new-house-id');
      when(() => itemRepo.getItemsByHouseId(any())).thenAnswer((_) async => []);
      when(() => sync.requestSync()).thenThrow(StateError('sync hook failed'));
      when(
        () => monitoring.captureException(
          any(),
          stackTrace: any(named: 'stackTrace'),
          tags: any(named: 'tags'),
        ),
      ).thenReturn(null);
      _setupOnboardingMock(onboardingRepo, hasExistingHouses: true);
      when(() => onboardingRepo.saveStep(any())).thenAnswer((_) {
        completionEntered.complete();
        return finishCompletion.future;
      });
      await container.read(postLoginOnboardingProvider.future);
      await _seedOneGroup(container, service);

      final save = container
          .read(aiImportNotifierProvider.notifier)
          .saveItemsOnboarding();
      await completionEntered.future;
      final replace = sync.replaceSession(
        'user-B',
        prepareLocalData: () async {
          accountBPrepared = true;
          return false;
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(accountBPrepared, isFalse);
      finishCompletion.complete();
      await save;
      await replace;
      verify(() => onboardingRepo.saveStep(any())).called(1);
      expect(accountBPrepared, isTrue);
      expect(sync.currentUserId, 'user-B');
    });

    test(
      'success: calls createHouseWithItems, calls completeAi (saveStep), state resets',
      () async {
        final service = MockAiClothingAnalyzerService();
        final houseRepo = MockHouseRepository();
        final itemRepo = MockItemRepository();
        final syncOrchestrator = MockSyncOrchestrator();
        final onboardingRepo = MockOnboardingRepository();

        final container = _makeContainer(
          service: service,
          houseRepo: houseRepo,
          itemRepo: itemRepo,
          syncOrchestrator: syncOrchestrator,
          onboardingRepo: onboardingRepo,
        );
        addTearDown(container.dispose);

        when(
          () => houseRepo.createHouseWithItems(any(), any()),
        ).thenAnswer((_) async => 'new-house-id');
        when(() => syncOrchestrator.requestSync()).thenReturn(null);
        _setupOnboardingMock(onboardingRepo);

        // Initialise the onboarding provider so completeAi has state to act on
        await container.read(postLoginOnboardingProvider.future);

        await _seedOneGroup(container, service);
        await container
            .read(aiImportNotifierProvider.notifier)
            .saveItemsOnboarding();

        verify(() => houseRepo.createHouseWithItems(any(), any())).called(1);
        verify(() => onboardingRepo.saveStep(any())).called(1);

        // State resets after success
        expect(container.read(aiImportNotifierProvider), const AiImportState());
      },
    );

    test('empty results: returns early without calling repository', () async {
      final houseRepo = MockHouseRepository();
      final container = _makeContainer(houseRepo: houseRepo);
      addTearDown(container.dispose);

      // No processFiles → allResults is empty
      await container
          .read(aiImportNotifierProvider.notifier)
          .saveItemsOnboarding();

      verifyNever(() => houseRepo.createHouseWithItems(any(), any()));
      expect(container.read(aiImportNotifierProvider).isLoading, isFalse);
    });

    test(
      'ignores a second submission while house creation is pending',
      () async {
        final service = MockAiClothingAnalyzerService();
        final houseRepo = MockHouseRepository();
        final itemRepo = MockItemRepository();
        final syncOrchestrator = MockSyncOrchestrator();
        final onboardingRepo = MockOnboardingRepository();
        final container = _makeContainer(
          service: service,
          houseRepo: houseRepo,
          itemRepo: itemRepo,
          syncOrchestrator: syncOrchestrator,
          onboardingRepo: onboardingRepo,
        );
        addTearDown(container.dispose);
        final saveCompleter = Completer<String>();
        when(
          () => houseRepo.createHouseWithItems(any(), any()),
        ).thenAnswer((_) => saveCompleter.future);
        when(() => syncOrchestrator.requestSync()).thenReturn(null);
        _setupOnboardingMock(onboardingRepo);
        await container.read(postLoginOnboardingProvider.future);
        await _seedOneGroup(container, service);
        final notifier = container.read(aiImportNotifierProvider.notifier);

        final firstSave = notifier.saveItemsOnboarding();
        expect(container.read(aiImportNotifierProvider).isLoading, isTrue);
        await notifier.saveItemsOnboarding();
        verify(() => houseRepo.createHouseWithItems(any(), any())).called(1);

        saveCompleter.complete('new-house');
        await firstSave;
      },
    );
  });
}
