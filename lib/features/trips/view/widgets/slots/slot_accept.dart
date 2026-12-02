import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../../../core/analytics/core_analytics_service.dart';
import '../../../../../core/routing/app_router.dart';
import '../../../../../shared/helpers/design_system.dart';
import '../../../../../shared/helpers/snack_bar_helper.dart';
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
  /// "Aggiungi tutti" in fondo a "Cosa manca": chiede conferma, accetta ogni
  /// proposta aperta e torna al dettaglio del viaggio con un avviso.
  Future<void> addAllSuggestions() async {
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
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final accepted = await _accept();
    if (accepted == null || accepted == 0) return;
    if (mounted) {
      // Aperta da un link la pagina è sola: Indietro chiuderebbe l'app.
      if (context.canPop()) {
        context.pop();
      } else {
        openTripOverTrips(router, '/trips/$tripId');
      }
    }
    if (messenger.mounted) {
      AppSnackBar.showInfoOn(
        messenger,
        'trips.slots.added_all'.plural(accepted),
      );
    }
  }

  /// "Accetta il suggerimento" per [slot] (anche se è da comprare): `true` se
  /// la voce è stata chiusa e salvata.
  Future<bool> acceptSuggestion(AiSlot slot) async {
    final analytics = ref.read(coreAnalyticsServiceProvider);
    final messenger = ScaffoldMessenger.of(context);
    final accepted = await _accept(only: slot);
    if (accepted == null || accepted == 0) return false;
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

  /// Crea nella casa della valigia un oggetto per ogni voce ancora aperta
  /// ([only], o tutte le proposte) e le chiude con una scrittura sola del
  /// viaggio. Torna quante voci ha chiuso. Se qualcosa non va toglie gli
  /// oggetti già creati, lo dice e torna `null`.
  Future<int?> _accept({AiSlot? only}) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final notifier = container.read(tripNotifierProvider.notifier);
    final id = tripId;
    final houseId = _trip()?.aiResult?.houseId;
    final houses = ref.read(houseNotifierProvider).valueOrNull;
    if (houseId == null ||
        houses == null ||
        !houses.any((h) => h.id == houseId)) {
      AppSnackBar.showInfo(context, 'trips.slots.no_house'.tr());
      return null;
    }

    var accepted = 0;
    try {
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
            // La categoria viene dal catalogo: la scheda AI non la cambia.
            await items.addItem(item, categoryChosen: true);
            created.add(item.id);
            bySlot[slot.id] = TripItem(
              id: item.id,
              name: item.name,
              category: item.category,
              quantity: slot.remaining,
              originHouseId: houseId,
            );
          }
          await notifier.acceptAiSlots(id, bySlot, all: only == null);
        } catch (_) {
          for (final itemId in created) {
            try {
              await items.deleteItem(itemId, houseId);
            } catch (_) {
              // Resta nella casa: meglio un oggetto in più che un errore nuovo.
            }
          }
          rethrow;
        }
        accepted = slots.length;
      });
    } catch (_) {
      if (messenger.mounted) {
        AppSnackBar.showErrorOn(messenger, 'errors.save_error'.tr());
      }
      return null;
    }
    return accepted;
  }
}
