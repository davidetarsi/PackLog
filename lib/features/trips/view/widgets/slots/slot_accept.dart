import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../../../core/analytics/core_analytics_service.dart';
import '../../../../../core/routing/app_router.dart';
import '../../../../../shared/helpers/design_system.dart';
import '../../../../../shared/helpers/snack_bar_helper.dart';
import '../../../../../shared/widgets/error_retry_dialog.dart';
import '../../../../houses/providers/house_provider.dart';
import '../../../../items/providers/item_provider.dart';
import '../../../model/ai_packing.dart';
import '../../../model/suggestion_accept.dart';
import '../../../model/trip_model.dart';
import '../../../providers/trip_provider.dart';
import 'slot_edits.dart';

/// Accettare i suggerimenti di PackLog dal dettaglio del viaggio: ogni voce
/// accettata diventa un oggetto vero della casa della valigia e entra in
/// valigia ("le tue cose nei tuoi viaggi").
mixin TripSlotAccept on TripSlotEdits {
  bool _addingAll = false;

  /// "Aggiungi tutti" sta salvando: la CTA resta ferma. Il tocco singolo da
  /// solo la sbloccherebbe appena si chiude il dialog.
  bool get addingAllSuggestions => _addingAll;

  /// "Aggiungi tutti" in fondo a "Cosa manca": chiede conferma, accetta ogni
  /// proposta aperta (con Riprova se non va) e torna al viaggio con un avviso.
  Future<void> addAllSuggestions() async {
    if (_addingAll) return;
    final result = _trip()?.aiResult;
    final count = result == null ? 0 : acceptableSlots(result).length;
    if (count == 0) return;
    final ok = await DialogHelpers.showConfirmation(
      context: context,
      title: 'trips.slots.add_all_title'.plural(count),
      message: 'trips.slots.add_all_body'.tr(),
      confirmLabel: 'trips.slots.add_all_confirm'.tr(),
    );
    if (!ok || !mounted) return;
    final houseId = _houseId();
    if (houseId == null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    setState(() => _addingAll = true);
    try {
      var accepted = 0;
      final saved = await ErrorRetryDialog.executeWithRetry(
        context: context,
        operation: () async => accepted = await _save(container, houseId),
        errorTitle: 'errors.save_error'.tr(),
        errorMessage: 'trips.slots.add_all_failed'.tr(),
      );
      if (!saved || accepted == 0) return;
      // Con un foglio aperto sopra nel frattempo, si resta: tornare indietro
      // chiuderebbe il foglio, non la pagina.
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        _leaveNeeds(router);
      }
      if (messenger.mounted) {
        AppSnackBar.showInfoOn(
          messenger,
          'trips.slots.added_all'.plural(accepted),
        );
      }
    } finally {
      if (mounted) setState(() => _addingAll = false);
    }
  }

  /// Dalla pagina "Cosa manca" al dettaglio del viaggio:
  /// - aperta dal dettaglio, si torna indietro;
  /// - aperta da `/trips/:id?slot=` (la lista da comprare) è già il dettaglio:
  ///   lo si rimette senza la voce, e Indietro torna da dove si veniva;
  /// - aperta da un link, è sola: il viaggio sopra i Viaggi, altrimenti
  ///   Indietro chiuderebbe l'app.
  void _leaveNeeds(GoRouter router) {
    if (!context.canPop()) {
      openTripOverTrips(router, '/trips/$tripId');
    } else if (widget.showNeeds) {
      context.pop();
    } else {
      context.pushReplacement('/trips/$tripId');
    }
  }

  /// "Accetta il suggerimento" per [slot] (anche se è da comprare): `true` se
  /// la voce è stata chiusa e salvata.
  Future<bool> acceptSuggestion(AiSlot slot) async {
    final houseId = _houseId();
    if (houseId == null) return false;
    final container = ProviderScope.containerOf(context, listen: false);
    final analytics = ref.read(coreAnalyticsServiceProvider);
    final messenger = ScaffoldMessenger.of(context);
    final int accepted;
    try {
      accepted = await _save(container, houseId, only: slot);
    } catch (_) {
      if (messenger.mounted) {
        AppSnackBar.showErrorOn(messenger, 'errors.save_error'.tr());
      }
      return false;
    }
    if (accepted == 0) return false;
    // Una voce da comprare chiusa vuol dire che l'hai presa.
    if (slot.toBuy) analytics.trackSlotBought(level: slot.level.name);
    if (messenger.mounted) {
      AppSnackBar.showInfoOn(
        messenger,
        'trips.slots.accepted'.tr(args: [slot.name]),
      );
    }
    return true;
  }

  TripModel? _trip() => ref
      .read(tripNotifierProvider)
      .valueOrNull
      ?.where((t) => t.id == tripId)
      .firstOrNull;

  /// La casa della valigia, se c'è ancora; altrimenti lo dice e torna null.
  String? _houseId() {
    final houseId = _trip()?.aiResult?.houseId;
    final houses = ref.read(houseNotifierProvider).valueOrNull;
    if (houseId == null ||
        houses == null ||
        !houses.any((h) => h.id == houseId)) {
      AppSnackBar.showInfo(context, 'trips.slots.no_house'.tr());
      return null;
    }
    return houseId;
  }

  /// Crea nella casa un oggetto per ogni voce ancora aperta ([only], o tutte
  /// le proposte) e le chiude con una scrittura sola del viaggio. Torna
  /// quante voci ha chiuso.
  ///
  /// Se il viaggio salvato non ha gli oggetti (un errore, o il viaggio sparito
  /// a metà) li toglie dalla casa e lancia. Se li ha, la scrittura c'è stata:
  /// un errore dopo non toglie niente.
  Future<int> _save(
    ProviderContainer container,
    String houseId, {
    AiSlot? only,
  }) async {
    final notifier = container.read(tripNotifierProvider.notifier);
    final id = tripId;
    var accepted = 0;
    await notifier.serializeEdit(id, () async {
      // Il viaggio di adesso: una voce tolta o riempita nel frattempo si
      // salta.
      final trips = await container.read(tripNotifierProvider.future);
      final result = trips.where((t) => t.id == id).firstOrNull?.aiResult;
      if (result == null || result.houseId != houseId) return;
      final slots = only == null
          ? acceptableSlots(result)
          : [
              for (final slot in result.slots ?? const <AiSlot>[])
                if (slot.id == only.id && slot.isOpen) slot,
            ];
      if (slots.isEmpty) return;

      final items = container.read(itemNotifierProvider(houseId).notifier);
      final created = <String>[];
      bool saved() {
        final trip = container
            .read(tripNotifierProvider)
            .valueOrNull
            ?.where((t) => t.id == id)
            .firstOrNull;
        return trip != null &&
            created.every((itemId) => trip.items.any((i) => i.id == itemId));
      }

      (Object, StackTrace)? failure;
      try {
        final now = DateTime.now();
        final bySlot = <String, TripItem>{};
        for (final slot in slots) {
          final item = suggestedItemFor(
            slot,
            id: const Uuid().v4(),
            houseId: houseId,
            now: now,
          );
          // Prima di crearlo: se si salva ma la rilettura fallisce, va tolto
          // lo stesso.
          created.add(item.id);
          // La categoria viene dal catalogo: la scheda AI non la cambia.
          await items.addItem(item, categoryChosen: true);
          bySlot[slot.id] = TripItem(
            id: item.id,
            name: item.name,
            category: item.category,
            quantity: slot.remaining,
            originHouseId: houseId,
          );
        }
        await notifier.acceptAiSlots(id, bySlot, all: only == null);
      } catch (error, stack) {
        failure = (error, stack);
      }
      if (saved()) {
        accepted = slots.length;
        return;
      }
      for (final itemId in created) {
        try {
          await items.deleteItem(itemId, houseId);
        } catch (_) {
          // Resta nella casa: meglio un oggetto in più che un errore nuovo.
        }
      }
      if (failure case (final error, final stack)) {
        Error.throwWithStackTrace(error, stack);
      }
      throw StateError('suggestions were not saved');
    });
    return accepted;
  }
}
