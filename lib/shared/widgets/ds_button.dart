import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../theme/app_opacity.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text_styles.dart';
import 'tap_guard.dart';

/// Livello semantico di un [DsButton].
enum DsButtonVariant {
  /// Azione principale della schermata. Riempimento pieno.
  primary,

  /// Azione di contorno. Superficie con bordo e testo d'accento.
  secondary,

  /// Azione distruttiva (elimina, esci definitivamente). Riempimento rosso.
  destructive,

  /// Azione secondaria accanto alla principale: contorno e testo neutri,
  /// senza arancio.
  neutral,
}

/// Bottone pill dell'app: **unica** implementazione di forma, colore e stati.
///
/// Vive qui e non nei temi Material (`filledButtonTheme` &c.) perché quei temi
/// governano forma e padding ma non la scala a tre livelli, che è la parte che
/// conta: usarli avrebbe lasciato due fonti di verità per la stessa decisione.
/// [UniversalActionBar] monta questo stesso widget, quindi la CTA sticky in
/// fondo alle schermate e i bottoni inline non possono divergere.
///
/// ## La scala
///
/// Una regola sola: **l'accento colorato è presente solo se il bottone si può
/// toccare.**
///
/// | Livello | Sfondo | Bordo | Testo |
/// |---|---|---|---|
/// | primary | `primary` | `primary` | `onPrimary` |
/// | destructive | `error` | `error` | `onError` |
/// | secondary | superficie sotto | `primary` | `primary` |
/// | neutral | vetro | `outline` | `onSurface` |
/// | disabilitato | superficie sotto | `outline` | `onSurface` al 50% |
///
/// "Superficie sotto" è il fondo della pagina, del foglio o del dialog in cui
/// sta il bottone, pieno. "Vetro" è lo stesso della barra delle tab:
/// `surfaceContainer` semitrasparente con la sfocatura di ciò che sta sotto.
///
/// `neutral` è l'azione secondaria accanto alla principale: l'arancio resta
/// solo alla principale.
///
/// Il testo chiaro sul riempimento arancione non è un'opzione: dà 2,33:1 nel
/// tema scuro, contro i 4,5:1 richiesti. Da qui `onPrimary` scuro.
class DsButton extends StatelessWidget {
  final String label;

  /// `null` disabilita il bottone e ne spegne l'accento.
  final VoidCallback? onPressed;

  /// Invocato al tocco mentre il bottone è spento.
  ///
  /// Un bottone disabilitato che non reagisce lascia l'utente a indovinare
  /// cosa manchi. Con questa callback resta spento — la scala continua a dire
  /// che non è pronto — ma il tocco può spiegare perché.
  final VoidCallback? onDisabledTap;

  final IconData? icon;
  final DsButtonVariant variant;

  /// Mostra uno spinner al posto dell'etichetta. Il bottone **resta del suo
  /// colore**: durante il salvataggio non è "spento", sta lavorando.
  final bool isLoading;

  /// Occupa tutta la larghezza disponibile.
  final bool expand;

  /// Consente all'etichetta di andare a capo, mantenendo la CTA leggibile
  /// quando il dialogo impila le azioni per testo grande o larghezza ridotta.
  final bool wrapLabel;

  const DsButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.onDisabledTap,
    this.icon,
    this.variant = DsButtonVariant.primary,
    this.isLoading = false,
    this.expand = false,
    this.wrapLabel = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // Toccabile e "spento" sono due cose diverse: vedi [isLoading].
    final canTap = onPressed != null && !isLoading;
    final looksDisabled = onPressed == null;

    final Color backgroundColor;
    final Color accentColor;
    final Color contentColor;

    if (looksDisabled) {
      // Testo al 50% (AppOpacity.disabled): "non toccabile" deve leggersi
      // prima ancora del testo, ma il testo deve restare leggibile.
      backgroundColor = _ambientSurface(context, colorScheme);
      accentColor = colorScheme.outline;
      contentColor = colorScheme.onSurface.withValues(
        alpha: AppOpacity.disabled,
      );
    } else {
      switch (variant) {
        case DsButtonVariant.destructive:
          backgroundColor = colorScheme.error;
          accentColor = colorScheme.error;
          contentColor = colorScheme.onError;
        case DsButtonVariant.secondary:
          // Pieno del colore della superficie su cui sta: sopra la fascia di
          // vetro il contenuto sfocato non si vede dentro il bottone, e in un
          // dialog prende il fondo del dialog, senza rettangoli scuri.
          backgroundColor = _ambientSurface(context, colorScheme);
          accentColor = colorScheme.primary;
          contentColor = colorScheme.primary;
        case DsButtonVariant.primary:
          backgroundColor = colorScheme.primary;
          accentColor = colorScheme.primary;
          contentColor = colorScheme.onPrimary;
        case DsButtonVariant.neutral:
          backgroundColor = _ambientSurface(context, colorScheme);
          accentColor = colorScheme.outline;
          contentColor = colorScheme.onSurface;
      }
    }

    // Il neutro attivo è una pillola di vetro come la barra delle tab:
    // superficie semitrasparente con la sfocatura di ciò che sta sotto. Lo
    // spento no: sul vetro il testo spento si perdeva, quindi resta pieno del
    // fondo su cui sta.
    final glass = !looksDisabled && variant == DsButtonVariant.neutral;
    final pill = BorderRadius.circular(AppConstants.pillBorderRadius);
    final button = Material(
      color: glass
          ? colorScheme.surfaceContainer.withValues(alpha: AppOpacity.navGlass)
          : backgroundColor,
      borderRadius: BorderRadius.circular(AppConstants.pillBorderRadius),
      // elevation: 0 elimina il layer di ombra nel compositing: quando il
      // bottone fluttua sopra liste scorrevoli, ogni frame non richiede un
      // shadow pass separato sull'engine Impeller.
      elevation: 0,
      child: TapGuard(
        onTap: canTap ? onPressed : (isLoading ? null : onDisabledTap),
        builder: (context, onTap) => InkWell(
          borderRadius: BorderRadius.circular(AppConstants.pillBorderRadius),
          // Spento non vuol dire inerte: se il chiamante ha qualcosa da dire sul
          // perché, il tocco lo raccoglie comunque. Durante il caricamento no,
          // lì il bottone sta già lavorando.
          onTap: onTap,
          child: Container(
            width: expand ? double.infinity : null,
            height: wrapLabel
                ? null
                : context.responsive(AppConstants.ctaHeight),
            constraints: wrapLabel
                ? BoxConstraints(
                    minHeight: context.responsive(AppConstants.ctaHeight),
                  )
                : null,
            padding: EdgeInsets.symmetric(
              horizontal: context.spacingMd,
              vertical: wrapLabel ? context.spacingSm : 0,
            ),
            decoration: BoxDecoration(
              // Nessun colore qui: lo sfondo è già gestito da Material.
              // Aggiungere color in BoxDecoration causerebbe un layer di pittura
              // aggiuntivo sovrapposto a quello di Material.
              borderRadius: BorderRadius.circular(
                AppConstants.pillBorderRadius,
              ),
              border: Border.all(
                color: accentColor,
                width: AppConstants.emphasisBorderWidth,
              ),
            ),
            child: isLoading
                ? Center(
                    child: SizedBox(
                      width: context.responsive(24),
                      height: context.responsive(24),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        // Segue il testo, non l'accento: su un riempimento
                        // primary uno spinner primary sarebbe invisibile.
                        color: contentColor,
                        // strokeAlignCenter evita artefatti di anti-aliasing
                        // sul bordo esterno durante l'animazione di rotazione.
                        strokeAlign:
                            CircularProgressIndicator.strokeAlignCenter,
                      ),
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[
                        Icon(
                          icon,
                          color: contentColor,
                          size: context.iconSizeMd,
                        ),
                        SizedBox(width: context.spacingSm),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          style: Theme.of(context).textTheme.bodyMedium?.strong
                              .copyWith(color: contentColor),
                          // I pulsanti standard restano su una riga. Nelle azioni
                          // impilate il testo può andare a capo senza tagli.
                          maxLines: wrapLabel ? null : 1,
                          overflow: wrapLabel ? null : TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
    if (!glass) return button;
    return ClipRRect(
      borderRadius: pill,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: AppConstants.ctaBlurSigma,
          sigmaY: AppConstants.ctaBlurSigma,
        ),
        child: button,
      ),
    );
  }
}

/// Colore della superficie su cui sta un bottone a contorno: il [Material] più
/// vicino se è opaco (un dialog, un gruppo), altrimenti `surface`, il fondo
/// delle pagine e dei fogli. Così il bottone è pieno ma non si stacca dal
/// suo sfondo.
Color _ambientSurface(BuildContext context, ColorScheme colorScheme) {
  final color = context.findAncestorWidgetOfExactType<Material>()?.color;
  if (color == null || color.a < 1) return colorScheme.surface;
  return color;
}
