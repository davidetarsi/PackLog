import 'dart:io';

import 'package:freezed_annotation/freezed_annotation.dart';

import 'ai_failure_reason.dart';
import 'clothing_analysis_result.dart';

part 'ai_import_state.freezed.dart';

@freezed
class PhotoGroup with _$PhotoGroup {
  const factory PhotoGroup({
    required File photo,
    required List<ClothingAnalysisResult> results,

    /// Indici dei capi esclusi: restano visibili e possono essere inclusi di nuovo.
    @Default(<int>{}) Set<int> excluded,
  }) = _PhotoGroup;
}

/// Stima usata dalla barra di avanzamento al primo utilizzo, prima che ci
/// siano tempi reali su cui fare media.
const kDefaultPhotoAnalysisMs = 12000;

/// La fase dello scan: ferma, analisi delle foto o salvataggio dei capi. Una
/// sola alla volta: analizzare mentre si salva (o il contrario) non è
/// scrivibile. L'avanzamento esiste solo durante l'analisi.
sealed class ScanPhase {
  const ScanPhase();
}

final class ScanIdle extends ScanPhase {
  const ScanIdle();

  @override
  bool operator ==(Object other) => other is ScanIdle;

  @override
  int get hashCode => (ScanIdle).hashCode;
}

final class ScanAnalyzing extends ScanPhase {
  const ScanAnalyzing({
    required this.processingIndex,
    required this.totalImages,
  });

  /// La foto in analisi, da 1; 0 prima della prima.
  final int processingIndex;
  final int totalImages;

  @override
  bool operator ==(Object other) =>
      other is ScanAnalyzing &&
      other.processingIndex == processingIndex &&
      other.totalImages == totalImages;

  @override
  int get hashCode => Object.hash(processingIndex, totalImages);
}

final class ScanSaving extends ScanPhase {
  const ScanSaving();

  @override
  bool operator ==(Object other) => other is ScanSaving;

  @override
  int get hashCode => (ScanSaving).hashCode;
}

@freezed
class AiImportState with _$AiImportState {
  const AiImportState._();

  const factory AiImportState({
    @Default([]) List<PhotoGroup> photoGroups,
    @Default(ScanIdle()) ScanPhase phase,

    /// Errore dell'analisi, in forma classificata.
    ///
    /// Separato da [errorMessage] perché sono due flussi diversi: questo è
    /// terminale per la schermata e può offrire un retry, mentre
    /// [errorMessage] copre il salvataggio e le validazioni, che non
    /// interrompono la pagina.
    AiFailureReason? failureReason,
    String? errorMessage,
    String? selectedHouseId,

    /// Durata media di analisi per foto, in millisecondi. Alimenta la stima
    /// della barra di avanzamento e si affina a ogni run.
    @Default(kDefaultPhotoAnalysisMs) int avgPhotoMs,
  }) = _AiImportState;

  bool get isAnalyzing => phase is ScanAnalyzing;
  bool get isSaving => phase is ScanSaving;

  /// Analisi o salvataggio in corso: nel frattempo non parte altro.
  bool get isLoading => phase is! ScanIdle;

  int get processingIndex => switch (phase) {
    ScanAnalyzing(:final processingIndex) => processingIndex,
    _ => 0,
  };

  int get totalImages => switch (phase) {
    ScanAnalyzing(:final totalImages) => totalImages,
    _ => 0,
  };
}
