import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../../core/analytics/core_analytics_service.dart';
import '../../../core/monitoring/monitoring_service.dart';
import '../../../core/sync/sync_orchestrator.dart';
import '../../../core/sync/sync_provider.dart';
import '../../../core/sync/sync_session.dart';
import '../../houses/model/house_model.dart';
import '../../houses/providers/house_provider.dart';
import '../../houses/repositories/house_repository.dart';
import '../../items/model/clothing_details.dart';
import '../../items/model/item_model.dart';
import '../../items/providers/item_provider.dart';
import '../../items/repositories/item_repository.dart';
import '../../tour/providers/post_login_onboarding_provider.dart';
import '../helpers/ai_item_category.dart';
import '../helpers/scan_analytics.dart';
import '../model/ai_failure_reason.dart';
import '../model/ai_import_state.dart';
import '../model/clothing_analysis_exception.dart';
import '../model/clothing_analysis_result.dart';
import 'ai_clothing_analyzer_service_provider.dart';

part 'ai_import_notifier.g.dart';

@Riverpod(keepAlive: true)
class AiImportNotifier extends _$AiImportNotifier {
  static const _maxPhotos = 5;
  final _uuid = const Uuid();
  int _generation = 0;
  (Object, String?, int, bool)? _owner;

  /// I capi come li ha letti l'analisi, per gruppo e posizione: a fine
  /// scansione si vede quali dettagli l'utente ha cambiato dalla scheda.
  final Map<(int, int), ClothingAnalysisResult> _analyzed = {};

  @override
  AiImportState build() {
    final orchestrator = ref.read(syncOrchestratorProvider);
    _owner = (
      orchestrator,
      orchestrator.currentUserId,
      orchestrator.sessionEpoch,
      orchestrator.sessionReady,
    );
    ref.listen(syncRunStateProvider, (_, _) => _refreshOwner());
    ref.onDispose(() => _generation++);
    return const AiImportState();
  }

  bool _refreshOwner() {
    final orchestrator = ref.read(syncOrchestratorProvider);
    final next = (
      orchestrator,
      orchestrator.currentUserId,
      orchestrator.sessionEpoch,
      orchestrator.sessionReady,
    );
    final owner = _owner;
    if (owner != null &&
        identical(owner.$1, next.$1) &&
        owner.$2 == next.$2 &&
        owner.$3 == next.$3 &&
        owner.$4 == next.$4) {
      return true;
    }
    _owner = next;
    _generation++;
    _analyzed.clear();
    _lastFiles = const [];
    _operationIds.clear();
    state = const AiImportState();
    return false;
  }

  bool _isContextCurrent(
    SyncOrchestrator orchestrator,
    SyncSessionContext context,
  ) {
    final current = ref.read(syncOrchestratorProvider);
    _refreshOwner();
    return identical(current, orchestrator) &&
        orchestrator.isLocalWriteContextCurrent(context);
  }

  bool _isCurrent(
    int generation,
    SyncOrchestrator orchestrator,
    SyncSessionContext context,
  ) => generation == _generation && _isContextCurrent(orchestrator, context);

  // ── Computed ──────────────────────────────────────────────────────────────

  int get remainingSlots => _maxPhotos - state.photoGroups.length;

  List<ClothingAnalysisResult> get allResults =>
      state.photoGroups.expand((g) => g.results).toList();

  /// I capi che il salvataggio scrive: quelli non esclusi, con la loro
  /// posizione nella scansione.
  Iterable<({int group, int item, ClothingAnalysisResult result})>
  get _savedEntries sync* {
    for (var g = 0; g < state.photoGroups.length; g++) {
      final group = state.photoGroups[g];
      for (var i = 0; i < group.results.length; i++) {
        if (!group.excluded.contains(i)) {
          yield (group: g, item: i, result: group.results[i]);
        }
      }
    }
  }

  List<ClothingAnalysisResult> get _newResults => [
    for (final entry in _savedEntries) entry.result,
  ];

  int get newCount => _newResults.length;

  // ── Processing ────────────────────────────────────────────────────────────

  /// File dell'ultimo tentativo, per poter riprovare senza rifare la scelta.
  List<File> _lastFiles = const [];

  /// Un operation id per foto (percorso del file), finché lo scan non
  /// ricomincia: "Riprova" sulla stessa foto non costa un secondo credito.
  final Map<String, String> _operationIds = {};

  Future<void> processFiles(List<File> files) async {
    _refreshOwner();
    final orchestrator = ref.read(syncOrchestratorProvider);
    final context = orchestrator.captureLocalWriteContext();
    if (context == null) return;
    if (state.isLoading) return;
    final generation = ++_generation;
    _lastFiles = List.unmodifiable(files);

    // Nessun await prima di qui: cambiare fase dopo una sospensione
    // lascerebbe passare due chiamate concorrenti dalla guardia qui sopra.
    state = state.copyWith(
      phase: ScanAnalyzing(processingIndex: 0, totalImages: files.length),
      failureReason: null,
      errorMessage: null,
      avgPhotoMs: _cachedAvgMs ?? kDefaultPhotoAnalysisMs,
    );

    // La stima serve alla barra, non all'analisi: leggerla da disco prima di
    // iniziare ritarderebbe la prima chiamata a GPT per nulla. Parte in
    // parallelo e aggiorna lo stato quando arriva.
    unawaited(_primeAvgPhotoMs(generation, orchestrator, context));

    final durations = <int>[];
    try {
      final service = ref.read(aiClothingAnalyzerServiceProvider);
      for (var i = 0; i < files.length; i++) {
        if (!_isCurrent(generation, orchestrator, context)) return;
        state = state.copyWith(
          phase: ScanAnalyzing(
            processingIndex: i + 1,
            totalImages: files.length,
          ),
        );
        final file = files[i];

        final started = DateTime.now();
        final result = await service
            .processClothingItem(
              file,
              isStillValid: () => _isCurrent(generation, orchestrator, context),
              operationId: _operationIds.putIfAbsent(file.path, _uuid.v4),
            )
            .onError<AnalysisStaleOperationException>((error, stack) {
              // L'id non vale più: il prossimo "Riprova" di questa foto ne
              // prende uno nuovo.
              _operationIds.remove(file.path);
              Error.throwWithStackTrace(error, stack);
            });
        if (!_isCurrent(generation, orchestrator, context)) return;
        durations.add(DateTime.now().difference(started).inMilliseconds);

        final groupIndex = state.photoGroups.length;
        for (var j = 0; j < result.length; j++) {
          _analyzed[(groupIndex, j)] = result[j];
        }
        state = state.copyWith(
          photoGroups: [
            ...state.photoGroups,
            PhotoGroup(photo: file, results: result),
          ],
        );
      }
    } catch (e) {
      if (!_isCurrent(generation, orchestrator, context)) return;
      // Un solo punto di uscita per gli errori: il messaggio tecnico resta
      // nell'eccezione (log/Sentry), a schermo va il motivo classificato.
      state = state.copyWith(failureReason: aiFailureReasonFrom(e));
    } finally {
      if (_isCurrent(generation, orchestrator, context)) {
        state = state.copyWith(phase: const ScanIdle());
        if (durations.isNotEmpty) {
          await _recordDurations(durations, generation, orchestrator, context);
        }
      }
    }
  }

  /// Riprova l'analisi solo sulle foto non ancora andate a buon fine.
  ///
  /// Rilanciare l'intero lotto duplicherebbe i gruppi già ottenuti, visto che
  /// [processFiles] accoda invece di sostituire.
  Future<void> retryFailed() async {
    final done = state.photoGroups.map((g) => g.photo.path).toSet();
    final remaining = _lastFiles
        .where((f) => !done.contains(f.path))
        .toList(growable: false);
    if (remaining.isEmpty) return;
    await processFiles(remaining);
  }

  // ── Stima dei tempi ───────────────────────────────────────────────────────

  static const _avgPhotoMsKey = 'ai_import_avg_photo_ms';

  /// Stima in memoria, per non rileggere il disco a ogni run.
  int? _cachedAvgMs;

  /// Carica la stima e la applica allo stato, se nel frattempo l'analisi è
  /// ancora in corso. Non blocca nessuno.
  Future<void> _primeAvgPhotoMs(
    int generation,
    SyncOrchestrator orchestrator,
    SyncSessionContext context,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrent(generation, orchestrator, context)) return;
    final stored = prefs.getInt(_avgPhotoMsKey);
    if (stored == null) return;
    if (_isCurrent(generation, orchestrator, context)) {
      _cachedAvgMs = stored;
    }
    if (_isCurrent(generation, orchestrator, context) && state.isAnalyzing) {
      state = state.copyWith(avgPhotoMs: stored);
    }
  }

  /// Media mobile esponenziale sui tempi reali: la stima si adatta al backend
  /// e alla rete dell'utente senza farsi trascinare da un singolo run lento.
  Future<void> _recordDurations(
    List<int> durations,
    int generation,
    SyncOrchestrator orchestrator,
    SyncSessionContext context,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrent(generation, orchestrator, context)) return;
    var avg = prefs.getInt(_avgPhotoMsKey) ?? kDefaultPhotoAnalysisMs;
    for (final d in durations) {
      avg = (avg * 0.7 + d * 0.3).round();
    }
    // Limiti di sicurezza: una stima assurda renderebbe la barra inutile.
    avg = avg.clamp(3000, 60000);
    if (!_isCurrent(generation, orchestrator, context)) return;
    await prefs.setInt(_avgPhotoMsKey, avg);
    if (_isCurrent(generation, orchestrator, context)) {
      _cachedAvgMs = avg;
      state = state.copyWith(avgPhotoMs: avg);
    }
  }

  // ── Item management ───────────────────────────────────────────────────────

  PhotoGroup _group(int index) => state.photoGroups[index];

  void _replaceGroup(int index, PhotoGroup group) {
    final groups = List<PhotoGroup>.from(state.photoGroups);
    groups[index] = group;
    state = state.copyWith(photoGroups: groups);
  }

  void setIncluded(int groupIndex, int itemIndex, bool included) {
    final group = _group(groupIndex);
    final excluded = Set<int>.from(group.excluded);
    if (included) {
      excluded.remove(itemIndex);
    } else {
      excluded.add(itemIndex);
    }
    _replaceGroup(groupIndex, group.copyWith(excluded: excluded));
  }

  void updateItemName(int groupIndex, int itemIndex, String name) {
    final current = _group(groupIndex).results[itemIndex];
    updateResult(groupIndex, itemIndex, current.copyWith(name: name));
  }

  /// Sostituisce il capo (per esempio dopo la scheda della scansione). Il
  /// nome è quello di [result]: non c'è un campo separato.
  void updateResult(
    int groupIndex,
    int itemIndex,
    ClothingAnalysisResult result,
  ) {
    final groups = List<PhotoGroup>.from(state.photoGroups);
    final group = groups[groupIndex];
    final newResults = List<ClothingAnalysisResult>.from(group.results);
    newResults[itemIndex] = result;
    groups[groupIndex] = group.copyWith(results: newResults);
    state = state.copyWith(photoGroups: groups);
  }

  void setSelectedHouseId(String id) {
    _refreshOwner();
    if (state.selectedHouseId == id) return;
    state = state.copyWith(selectedHouseId: id);
  }

  void reset() {
    _refreshOwner();
    _generation++;
    _analyzed.clear();
    _lastFiles = const [];
    _operationIds.clear();
    state = const AiImportState();
  }

  /// Gli eventi di un salvataggio, da chiamare prima di svuotare lo stato:
  /// `ai_items_saved` con i conteggi della scansione; per ogni capo salvato
  /// con dettagli cambiati `item_details_edited`, e con dubbi o correzioni
  /// `ai_scan_doubt_resolved`.
  void _trackSave({required int count, required bool isOnboarding}) {
    // Gli oggetti sono già salvati: un errore qui non deve diventare un
    // errore di salvataggio (un nuovo tocco li salverebbe due volte).
    try {
      _trackSaveOrThrow(count: count, isOnboarding: isOnboarding);
    } catch (e) {
      debugPrint('[AiImport] eventi del salvataggio non emessi: $e');
    }
  }

  void _trackSaveOrThrow({required int count, required bool isOnboarding}) {
    final analytics = ref.read(coreAnalyticsServiceProvider);
    final stats = scanSaveStats(state, _analyzed);
    analytics.trackAiItemsSaved(
      count: count,
      isOnboarding: isOnboarding,
      found: stats.found,
      excluded: stats.excluded,
      renamed: stats.renamed,
      detailsEdited: stats.detailsEdited,
      photos: stats.photos,
      excludedTypes: stats.excludedTypes,
      renamedTypes: stats.renamedTypes,
    );
    for (final entry in _savedEntries) {
      final original = _analyzed[(entry.group, entry.item)];
      if (original == null) continue;
      final fields = ClothingDetails.of(
        entry.result,
      ).changedFields(ClothingDetails.of(original));
      if (fields.isNotEmpty) {
        analytics.trackItemDetailsEdited(source: 'scan', fields: fields);
      }
      final doubts = doubtOutcome(original, entry.result);
      if (doubts != null) {
        analytics.trackAiScanDoubtResolved(
          doubtFields: doubts.doubtFields,
          choseJev: doubts.choseJev,
          keptGpt: doubts.keptGpt,
          otherValue: doubts.otherValue,
          correctedWithoutDoubt: doubts.correctedWithoutDoubt,
          subCategory: doubts.subCategory,
        );
      }
    }
  }

  void _reportPostCommitFailure(
    Object error,
    StackTrace stack,
    String operation,
  ) {
    try {
      ref
          .read(monitoringServiceProvider)
          .captureException(
            error,
            stackTrace: stack,
            tags: {'operation': operation},
          );
    } catch (reportingError) {
      debugPrint('[AiImport] $operation failed: $error ($reportingError)');
    }
  }

  void _requestSyncBestEffort(SyncOrchestrator orchestrator, String operation) {
    try {
      orchestrator.requestSync();
    } catch (error, stack) {
      _reportPostCommitFailure(error, stack, operation);
    }
  }

  // ── Save ──────────────────────────────────────────────────────────────────

  /// Saves items to the house specified by [state.selectedHouseId].
  Future<bool> saveItems() async {
    _refreshOwner();
    final orchestrator = ref.read(syncOrchestratorProvider);
    final context = orchestrator.captureLocalWriteContext();
    if (context == null) return false;
    if (state.isLoading) return false;
    final generation = _generation;
    final houseId = state.selectedHouseId;
    if (houseId == null) {
      state = state.copyWith(errorMessage: 'ai_import.no_house_selected'.tr());
      return false;
    }

    final results = _newResults;
    if (results.isEmpty) return false;

    state = state.copyWith(phase: const ScanSaving());
    try {
      final now = DateTime.now();
      final items = results
          .map(
            (r) => ItemModel(
              id: _uuid.v4(),
              houseId: houseId,
              name: r.name,
              category: aiItemCategory(r.category, appCategory: r.appCategory),
              quantity: 1,
              createdAt: now,
              updatedAt: now,
              aiMetadata: jsonEncode(r.toJson()),
            ),
          )
          .toList();

      await orchestrator.commitLocalWrite(context, () {
        if (!_isCurrent(generation, orchestrator, context)) {
          throw const SyncSessionInvalid();
        }
        return ref
            .read(itemRepositoryProvider)
            .saveAiItemsToHouse(houseId: houseId, newItems: items);
      });
      if (!_isContextCurrent(orchestrator, context)) return false;
      ref.invalidate(itemNotifierProvider(houseId));
      _requestSyncBestEffort(orchestrator, 'ai_import_sync_after_save');
      if (_isCurrent(generation, orchestrator, context)) {
        _trackSave(count: items.length, isOnboarding: false);
        _analyzed.clear();
        state = const AiImportState();
        return true;
      }
      return false;
    } catch (e) {
      if (_isCurrent(generation, orchestrator, context)) {
        state = state.copyWith(
          phase: const ScanIdle(),
          errorMessage: 'ai_import.save_error'.tr(args: [e.toString()]),
        );
      }
      return false;
    }
  }

  /// Creates a default house, saves all AI items to it, advances onboarding.
  /// Used only during first-time onboarding.
  Future<bool> saveItemsOnboarding() async {
    _refreshOwner();
    final orchestrator = ref.read(syncOrchestratorProvider);
    final context = orchestrator.captureLocalWriteContext();
    if (context == null) return false;
    if (state.isLoading) return false;
    final generation = _generation;
    final results = _newResults;
    if (results.isEmpty) return false;

    state = state.copyWith(phase: const ScanSaving());
    try {
      final now = DateTime.now();
      final houseId = _uuid.v4();
      final house = HouseModel(
        id: houseId,
        name: 'onboarding.default_house_name'.tr(),
        createdAt: now,
        updatedAt: now,
      );
      final items = results
          .map(
            (r) => ItemModel(
              id: _uuid.v4(),
              houseId: houseId,
              name: r.name,
              category: aiItemCategory(r.category, appCategory: r.appCategory),
              quantity: 1,
              createdAt: now,
              updatedAt: now,
              aiMetadata: jsonEncode(r.toJson()),
            ),
          )
          .toList();

      await orchestrator.commitLocalWrite(context, () {
        if (!_isCurrent(generation, orchestrator, context)) {
          throw const SyncSessionInvalid();
        }
        return ref
            .read(houseRepositoryProvider)
            .createHouseWithItems(house, items);
      });
      if (!_isContextCurrent(orchestrator, context)) return false;
      ref.invalidate(houseNotifierProvider);
      ref.invalidate(itemNotifierProvider(houseId));
      _requestSyncBestEffort(
        orchestrator,
        'ai_import_sync_after_onboarding_save',
      );
      if (!_isCurrent(generation, orchestrator, context)) return false;
      _trackSave(count: items.length, isOnboarding: true);
      _analyzed.clear();
      try {
        await orchestrator.commitLocalWrite(context, () async {
          if (!_isCurrent(generation, orchestrator, context)) {
            throw const SyncSessionInvalid();
          }
          await ref
              .read(postLoginOnboardingProvider.notifier)
              .completeAi(houseId);
          if (!orchestrator.isLocalWriteContextCurrent(context)) {
            throw const SyncSessionInvalid();
          }
        });
      } catch (error, stack) {
        final isCurrent = _isCurrent(generation, orchestrator, context);
        if (error is! SyncSessionInvalid && isCurrent) {
          _reportPostCommitFailure(
            error,
            stack,
            'ai_import_onboarding_complete_after_save',
          );
          state = const AiImportState().copyWith(
            errorMessage: 'ai_import.save_error'.tr(args: [error.toString()]),
          );
        } else if (isCurrent) {
          state = const AiImportState();
        }
        return false;
      }
      if (_isCurrent(generation, orchestrator, context)) {
        state = const AiImportState();
        return true;
      }
      return false;
    } catch (e) {
      if (_isCurrent(generation, orchestrator, context)) {
        state = state.copyWith(
          phase: const ScanIdle(),
          errorMessage: 'ai_import.save_error'.tr(args: [e.toString()]),
        );
      }
      return false;
    }
  }
}
