import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../features/trips/repositories/trip_repository.dart';
import '../../../features/trips/services/ai_packing_launcher.dart';
import '../../widgets/ds_empty_state.dart';
import '../../widgets/ds_error_state.dart';
import 'maestro_preparazione.dart';

/// Cosa fa il link Maestro.
enum MaestroAzione { prepara, pulisci }

/// La pagina dei link Maestro (solo build DEV): prepara uno scenario o pulisce,
/// e dice a che punto è con un testo che il flusso aspetta ("Maestro: pronto",
/// "Maestro: pulito"), poi "Continua" porta alla home. Con [valigia] apre
/// subito il foglio della valigia AI sul viaggio dello scenario.
class MaestroScreen extends ConsumerStatefulWidget {
  const MaestroScreen({
    super.key,
    required this.azione,
    this.scenario,
    this.valigia = false,
  });

  final MaestroAzione azione;
  final String? scenario;
  final bool valigia;

  @override
  ConsumerState<MaestroScreen> createState() => _MaestroScreenState();
}

class _MaestroScreenState extends ConsumerState<MaestroScreen> {
  bool _finito = false;
  Object? _errore;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _esegui());
  }

  Future<void> _esegui() async {
    setState(() {
      _finito = false;
      _errore = null;
    });
    final container = ProviderScope.containerOf(context);
    try {
      String? tripId;
      switch (widget.azione) {
        case MaestroAzione.prepara:
          tripId = await preparaMaestro(container, widget.scenario ?? '');
        case MaestroAzione.pulisci:
          await pulisciMaestro(container);
      }
      if (!mounted) return;
      setState(() => _finito = true);
      if (widget.valigia && tripId != null) {
        final trip = await ref.read(tripRepositoryProvider).getTripById(tripId);
        if (!mounted) return;
        await startAiPacking(context, ref, trip: trip, isNew: false);
      }
    } catch (e) {
      if (mounted) setState(() => _errore = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final errore = _errore;
    return Scaffold(
      appBar: AppBar(),
      body: errore != null
          ? DsErrorState(
              error: errore,
              title: 'dev.maestro.failed'.tr(),
              message: '$errore',
              onRetry: _esegui,
            )
          : DsEmptyState(
              icon: _finito ? Icons.check_circle_outline : Icons.hourglass_top,
              title: !_finito
                  ? 'dev.maestro.working'.tr()
                  : widget.azione == MaestroAzione.prepara
                  ? 'dev.maestro.ready'.tr()
                  : 'dev.maestro.cleaned'.tr(),
              // Il link arriva con un go: "indietro" chiuderebbe l'app.
              ctaLabel: _finito ? 'dev.maestro.continue'.tr() : null,
              onCta: _finito ? () => context.go('/') : null,
            ),
    );
  }
}
