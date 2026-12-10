import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/catalog/catalog_choices.dart';
import '../../../../../core/catalog/catalog_provider.dart';
import '../../../../../shared/constants/app_constants.dart';
import '../../../../../shared/theme/theme.dart';
import '../../../../../shared/widgets/ds_checkbox.dart';
import '../../../../../shared/widgets/ds_choice_group.dart';
import '../../../model/ai_packing.dart';
import '../../../../../shared/widgets/ds_tap_area.dart';

/// Le risposte di una tappa del foglio "Valigia con AI": attività, alloggio e
/// lavatrice. Con [stopName] null è il viaggio con una tappa sola, e i titoli
/// non nominano nessun luogo.
///
/// Niente copia automatica: il bottone "Uguale a …" compare solo se la tappa
/// è ancora intatta ([copyFromName] dice da quale tappa copiare).
class AiStopForm extends ConsumerStatefulWidget {
  const AiStopForm({
    super.key,
    required this.answers,
    required this.onChanged,
    this.stopName,
    this.copyFromName,
    this.onCopy,
    this.activitiesKey,
    this.stayKey,
  });

  final AiStopAnswers answers;
  final ValueChanged<AiStopAnswers> onChanged;

  /// Nome della tappa nei titoli; null con una tappa sola.
  final String? stopName;

  /// Tappa da cui copiare, se il bottone "Uguale a" serve.
  final String? copyFromName;
  final VoidCallback? onCopy;

  /// Chiavi dei due gruppi di pillole, per scorrere fino a quello vuoto.
  final Key? activitiesKey;
  final Key? stayKey;

  @override
  ConsumerState<AiStopForm> createState() => _AiStopFormState();
}

class _AiStopFormState extends ConsumerState<AiStopForm> {
  // Le scelte della tappa all'apertura del foglio: una voce disattivata che la
  // tappa aveva resta fra le pillole anche se l'utente la toglie, così può
  // rimetterla.
  late final List<String> _attivitaIniziali = widget.answers.activities;
  late final String? _alloggioIniziale = widget.answers.stay;

  @override
  Widget build(BuildContext context) {
    final answers = widget.answers;
    final onChanged = widget.onChanged;
    final stopName = widget.stopName;
    final copyFromName = widget.copyFromName;
    final onCopy = widget.onCopy;
    // Attività e alloggi vengono dal catalogo, che può cambiare in background.
    ref.watch(catalogRevisionProvider);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    final activitiesTitle = stopName == null
        ? 'trips.ai.activities_title_single'.tr()
        : 'trips.ai.activities_title'.tr(args: [stopName]);
    final stayTitle = stopName == null
        ? 'trips.ai.stay_title_single'.tr()
        : 'trips.ai.stay_title'.tr(args: [stopName]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (copyFromName != null && onCopy != null)
          Container(
            padding: EdgeInsets.only(top: context.spacingMd),
            alignment: Alignment.centerLeft,
            child: _DashedCopyButton(
              label: 'trips.ai.copy_from'.tr(args: [copyFromName]),
              onTap: onCopy,
            ),
          ),
        // Le attività da proporre: quelle attive, più quelle che la tappa ha già.
        DsChoiceGroup<String>(
          key: widget.activitiesKey,
          title: activitiesTitle,
          options: daProporre(
            vociDi('activity', activeOnly: false),
            giaUsate: {..._attivitaIniziali, ...answers.activities},
            dominio: 'activity',
          ),
          labelOf: (id) => etichettaDi('activity', id),
          selected: answers.activities.toSet(),
          multiple: true,
          required: false,
          // L'insieme tiene l'ordine dei tocchi, come la lista di prima.
          onChanged: (chosen) =>
              onChanged(answers.copyWith(activities: chosen.toList())),
        ),
        DsChoiceGroup<String>(
          key: widget.stayKey,
          title: stayTitle,
          options: daProporre(
            vociDi('stay', activeOnly: false),
            giaUsate: {?_alloggioIniziale, ?answers.stay},
            dominio: 'stay',
          ),
          labelOf: (id) => etichettaDi('stay', id),
          selected: {?answers.stay},
          onChanged: (chosen) =>
              onChanged(answers.copyWith(stay: chosen.first)),
        ),
        SizedBox(height: context.spacingLg),
        _WasherRow(
          value: answers.washer,
          onChanged: (value) => onChanged(answers.copyWith(washer: value)),
          cs: cs,
          tt: tt,
        ),
      ],
    );
  }
}

/// Interruttore della lavatrice: neutro, mai arancio. Acceso = pista e pollice
/// chiari, come nel mockup.
class _WasherRow extends StatelessWidget {
  const _WasherRow({
    required this.value,
    required this.onChanged,
    required this.cs,
    required this.tt,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final ColorScheme cs;
  final TextTheme tt;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.spacingMd,
        vertical: context.spacingSmPlus,
      ),
      decoration: BoxDecoration(
        color: context.groupSurface,
        borderRadius: BorderRadius.circular(AppConstants.cardBorderRadius),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('trips.ai.washer'.tr(), style: tt.bodyLarge),
                Text(
                  value
                      ? 'trips.ai.washer_sub_on'.tr()
                      : 'trips.ai.washer_sub'.tr(),
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          DsSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// "Uguale a …": bordo tratteggiato, testo neutro, mai arancio.
class _DashedCopyButton extends StatelessWidget {
  const _DashedCopyButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return DsTapArea(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppConstants.pillBorderRadius),
      child: CustomPaint(
        painter: _DashedBorderPainter(cs.outline),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: AppConstants.pillTabDefault,
          ),
          padding: EdgeInsets.symmetric(horizontal: context.spacingSmPlus),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.content_copy,
                size: context.iconSizeSm,
                color: cs.onSurface,
              ),
              SizedBox(width: context.spacingSm),
              Text(label, style: tt.labelLarge?.copyWith(color: cs.onSurface)),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rect = Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(size.height)));
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(
          metric.extractPath(distance, distance + AppConstants.dashLength),
          paint,
        );
        distance += AppConstants.dashLength + AppConstants.dashGap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color;
}
