import 'dart:async';

import 'package:flutter/widgets.dart';

import '../theme/app_motion.dart';

/// Protegge un'azione dal doppio tocco: dopo un tocco i successivi si
/// ignorano per [cooldown] e, se l'azione restituisce un `Future`, finché quel
/// `Future` non è finito. Il primo tocco parte subito.
///
/// I bottoni del design system lo usano già: le schermate passano la loro
/// `onPressed` come sempre, anche `async`, e il blocco viene da sé.
///
/// Il blocco finisce anche quando la pagina del bottone torna in primo piano:
/// l'attesa di una pagina aperta con `push` non finisce se poi si esce con
/// `go`, e il bottone resterebbe bloccato per sempre. Non va
/// usato su interruttori, caselle e pillole di scelta, dove toccare due volte
/// serve davvero.
class TapGuard extends StatefulWidget {
  const TapGuard({
    super.key,
    required this.onTap,
    required this.builder,
    this.cooldown = AppMotion.tapCooldown,
  });

  /// L'azione da proteggere; null = bottone spento.
  final VoidCallback? onTap;

  /// Costruisce il bottone con l'azione protetta (null se [onTap] è null).
  final Widget Function(BuildContext context, VoidCallback? onTap) builder;

  final Duration cooldown;

  @override
  State<TapGuard> createState() => _TapGuardState();
}

class _TapGuardState extends State<TapGuard> {
  Timer? _cooldown;
  bool _running = false;

  /// La pagina del bottone era in primo piano all'ultimo controllo.
  bool? _routeWasCurrent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent = ModalRoute.isCurrentOf(context);
    if (isCurrent == true && _routeWasCurrent == false) _running = false;
    _routeWasCurrent = isCurrent;
  }

  @override
  void dispose() {
    _cooldown?.cancel();
    super.dispose();
  }

  void _handleTap() {
    final onTap = widget.onTap;
    if (onTap == null || _running || (_cooldown?.isActive ?? false)) return;
    _cooldown = Timer(widget.cooldown, () {});
    // Una `onPressed` async passata come VoidCallback restituisce comunque il
    // suo Future: lo si legge per sapere quando l'azione è finita.
    final Object? result = Function.apply(onTap, const []);
    if (result is! Future) return;
    _running = true;
    result.then<void>(
      (_) => _running = false,
      onError: (Object error, StackTrace stack) {
        _running = false;
        // L'errore resta visibile come prima (Sentry, test): qui si ascolta
        // il Future solo per sbloccare il bottone.
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'tap guard',
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, widget.onTap == null ? null : _handleTap);
}
