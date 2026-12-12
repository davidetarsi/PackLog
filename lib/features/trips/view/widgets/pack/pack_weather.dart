import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../../shared/constants/app_constants.dart';
import '../../../../../shared/theme/theme.dart';
import '../../../../../shared/helpers/snack_bar_helper.dart';
import '../../../../../shared/widgets/ds_icon_button.dart';
import '../../../../../shared/widgets/ds_section_title.dart';
import '../../../../../shared/widgets/packlog_gradient.dart';
import '../../../model/trip_model.dart';
import '../../../model/trip_weather.dart';
import '../../../providers/trip_weather_provider.dart';
import '../../../../../shared/widgets/ds_divider.dart';
import '../../../../../shared/widgets/ds_tap_area.dart';

/// Da qui il vento si nomina nella riga della tappa.
const _kWindyKmh = 40.0;

/// Da qui l'UV si nomina nella riga della tappa (scala OMS: "molto alto").
const _kHighUv = 8.0;

/// Sotto questa massima media la tappa ha l'icona del freddo.
const _kColdMaxC = 3.0;

/// Quota di giorni di pioggia da cui l'icona è la pioggia, e da cui è nuvoloso.
const _kRainyShare = 0.5;
const _kCloudyShare = 0.2;

/// Giri del bordo quando la stima arriva mentre la pagina è aperta.
const _kEstimateLoops = 2;

/// Durata del giro dell'icona "Aggiorna".
const _kRefreshSpin = Duration(milliseconds: 600);

/// Sezione "Meteo" della pagina valigia: una riga per tappa con temperature e
/// pioggia, e sotto da dove viene il meteo con "Aggiorna".
///
/// Per un viaggio senza meteo possibile (finito, senza date) non mostra
/// niente, nemmeno il titolo.
class PackWeatherSection extends ConsumerStatefulWidget {
  const PackWeatherSection({super.key, required this.trip});

  final TripModel trip;

  @override
  ConsumerState<PackWeatherSection> createState() => _PackWeatherSectionState();
}

class _PackWeatherSectionState extends ConsumerState<PackWeatherSection> {
  /// Quando la sezione si è aperta. Il bordo fa i suoi giri solo se il meteo
  /// è stato preso dopo: la stima arriva mentre la pagina è aperta. Un meteo
  /// già in cache (anche se la prima lettura passa per il caricamento) ha un
  /// `fetchedAt` più vecchio, e il bordo resta fermo.
  final DateTime _mountedAt = DateTime.now();

  TripModel get trip => widget.trip;

  String get tripId => trip.id;

  @override
  Widget build(BuildContext context) {
    // Un viaggio finito non ha meteo da guardare né da aggiornare. Si decide
    // qui, all'ora esatta, senza leggere il meteo: quello in memoria può
    // essere di quando il viaggio era ancora in corso.
    if (trip.isCompleted) return const SizedBox.shrink();

    final provider = tripWeatherNotifierProvider(tripId);
    final weatherAsync = ref.watch(provider);
    final notifier = ref.read(provider.notifier);

    final Widget? body = weatherAsync.when(
      // Un viaggio che cambia rilegge la cache: il meteo di prima resta finché
      // non c'è il nuovo, senza tornare al caricamento.
      skipLoadingOnReload: true,
      loading: () => const _WeatherLoading(),
      error: (_, _) => _WeatherFooter(
        text: 'trips.weather.failed'.tr(),
        onRefresh: notifier.refresh,
      ),
      data: (state) => switch (state) {
        TripWeatherReady(:final weather) => _WeatherCard(
          tripId: tripId,
          weather: weather,
          loops: weather.fetchedAt.isAfter(_mountedAt) ? _kEstimateLoops : 0,
          onRefresh: notifier.refresh,
        ),
        TripWeatherNotAvailable(:final reason) =>
          reason.isShown
              ? _WeatherFooter(text: 'trips.weather.not_available'.tr())
              : null,
        TripWeatherCapReached() => _WeatherFooter(
          text: 'trips.weather.cap_reached'.tr(),
        ),
        TripWeatherFailed() => _WeatherFooter(
          text: 'trips.weather.failed'.tr(),
          onRefresh: notifier.refresh,
        ),
      },
    );
    if (body == null) return const SizedBox.shrink();

    return Column(
      key: const Key('pack_weather'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [DsSectionTitle('trips.weather.title'.tr()), body],
    );
  }
}

class _WeatherCard extends StatelessWidget {
  const _WeatherCard({
    required this.tripId,
    required this.weather,
    required this.loops,
    required this.onRefresh,
  });

  final String tripId;
  final TripWeather weather;

  /// Giri del bordo: 0 se il meteo era già lì all'apertura della pagina.
  final int loops;
  final Future<bool> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PackLogGradientBorder(
          radius: AppConstants.cardBorderRadius,
          loops: loops,
          child: _WeatherSurface(
            child: Column(
              children: [
                _SourceHeader(
                  isForecast: weather.source == WeatherSource.forecast,
                ),
                for (var i = 0; i < weather.stops.length; i++) ...[
                  if (i > 0) const DsDivider(),
                  _StopRow(
                    stop: weather.stops[i],
                    // Con un giorno per giorno (previsione o media degli
                    // anni passati) la tappa apre il dettaglio.
                    onTap: !weather.stops[i].hasDailyDetail
                        ? null
                        : () => context.push('/trips/$tripId/weather?stop=$i'),
                  ),
                ],
              ],
            ),
          ),
        ),
        _WeatherFooter(text: _sourceLine(context), onRefresh: onRefresh),
      ],
    );
  }

  /// "Previsione · aggiornato poco fa", "Media degli ultimi 5 anni · …".
  String _sourceLine(BuildContext context) {
    final source = switch (weather.source) {
      WeatherSource.forecast => 'trips.weather.source_forecast'.tr(),
      WeatherSource.climate => 'trips.weather.source_climate'.plural(
        weather.years ?? 0,
      ),
      null => 'trips.weather.source_mixed'.plural(weather.years ?? 0),
    };
    final updated = weatherUpdatedLabel(
      weather.fetchedAt,
      now: DateTime.now(),
      locale: context.locale.toString(),
    );
    return '$source · $updated';
  }
}

/// In cima alla card: la scintilla di PackLog e "Stima" (clima o misto) o
/// "Previsione", in grigio.
class _SourceHeader extends StatelessWidget {
  const _SourceHeader({required this.isForecast});

  final bool isForecast;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.spacingMd,
        context.spacingMd,
        context.spacingMd,
        0,
      ),
      child: Row(
        children: [
          PackLogSparkle(size: context.iconSizeSm, breathing: false),
          SizedBox(width: context.spacingXs),
          Text(
            isForecast
                ? 'trips.weather.forecast_label'.tr()
                : 'trips.weather.estimate'.tr(),
            style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Da quanto è arrivato il meteo, senza l'ora esatta: "aggiornato poco fa"
/// entro un'ora, "aggiornato 3 ore fa" nello stesso giorno o nelle 24 ore,
/// "aggiornato ieri", poi la data.
String weatherUpdatedLabel(
  DateTime fetchedAt, {
  required DateTime now,
  required String locale,
}) {
  final age = now.difference(fetchedAt);
  if (age < const Duration(hours: 1)) {
    return 'trips.weather.updated_just_now'.tr();
  }
  if (age < const Duration(hours: 24)) {
    return 'trips.weather.updated_hours_ago'.plural(age.inHours);
  }
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(fetchedAt.year, fetchedAt.month, fetchedAt.day);
  if (today.difference(day).inDays == 1) {
    return 'trips.weather.updated_yesterday'.tr();
  }
  return 'trips.weather.updated_on'.tr(
    args: [DateFormat('d MMM', locale).format(fetchedAt)],
  );
}

/// Il meteo di una sola tappa, con la stessa riga della sezione "Meteo" ma
/// senza il tocco che apre il dettaglio (es. nel foglio "Valigia con AI").
class WeatherStopCard extends StatelessWidget {
  const WeatherStopCard({super.key, required this.stop});

  final StopWeather stop;

  @override
  Widget build(BuildContext context) =>
      _WeatherSurface(child: _StopRow(stop: stop));
}

/// Una tappa: icona del tempo, nome e dettagli, minime e massime a destra.
class _StopRow extends StatelessWidget {
  const _StopRow({required this.stop, this.onTap});

  final StopWeather stop;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final min = stop.tempMin;
    final max = stop.tempMax;

    final row = Padding(
      padding: EdgeInsets.all(context.spacingMd),
      child: Row(
        children: [
          Icon(
            _icon(stop),
            size: context.iconSizeMd,
            color: cs.onSurfaceVariant,
          ),
          SizedBox(width: context.spacingMd),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stop.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyLarge?.strong,
                ),
                Text(
                  _details(context),
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (min != null && max != null) ...[
            SizedBox(width: context.spacingSm),
            Text(
              'trips.weather.temps'.tr(
                args: [min.round().toString(), max.round().toString()],
              ),
              style: tt.titleMedium?.title,
            ),
          ],
          if (onTap != null) ...[
            SizedBox(width: context.spacingXs),
            Icon(
              Icons.chevron_right,
              size: context.iconSizeSm,
              color: cs.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
    return onTap == null ? row : DsTapArea(onTap: onTap, child: row);
  }

  /// "29 ott – 1 nov · 2 giorni di pioggia · vento fino a 45 km/h".
  String _details(BuildContext context) {
    final locale = context.locale.toString();
    final format = DateFormat('d MMM', locale);
    final parts = <String>[
      stop.days == 1
          ? format.format(stop.from)
          : '${format.format(stop.from)} – ${format.format(stop.to)}',
    ];
    final rainDays = stop.rainDays;
    if (rainDays != null) {
      parts.add('trips.weather.rain_days'.plural(rainDays.round()));
    }
    final wind = stop.windMaxKmh;
    if (wind != null && wind >= _kWindyKmh) {
      parts.add('trips.weather.wind'.tr(args: [wind.round().toString()]));
    }
    final uv = stop.uvMax;
    if (uv != null && uv >= _kHighUv) parts.add('trips.weather.uv_high'.tr());
    return parts.join(' · ');
  }

  static IconData _icon(StopWeather stop) {
    final max = stop.tempMax;
    if (max != null && max < _kColdMaxC) return Icons.ac_unit;
    final share = (stop.rainDays ?? 0) / stop.days;
    if (share >= _kRainyShare) return Icons.water_drop_outlined;
    if (share >= _kCloudyShare) return Icons.cloud_outlined;
    return Icons.wb_sunny_outlined;
  }
}

class _WeatherLoading extends StatelessWidget {
  const _WeatherLoading();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return _WeatherSurface(
      child: Padding(
        padding: EdgeInsets.all(context.spacingMd),
        child: Row(
          children: [
            SizedBox.square(
              dimension: context.iconSizeMd,
              child: const CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: context.spacingMd),
            Expanded(
              child: Text(
                'trips.weather.loading'.tr(),
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Riga di testo secondario con "Aggiorna" a destra, se c'è: sotto le tappe
/// dice da dove viene il meteo, da sola è il messaggio discreto al loro posto.
class _WeatherFooter extends StatefulWidget {
  const _WeatherFooter({required this.text, this.onRefresh});

  final String text;

  /// `false` se il meteo era già aggiornato e non si è richiesto.
  final Future<bool> Function()? onRefresh;

  @override
  State<_WeatherFooter> createState() => _WeatherFooterState();
}

class _WeatherFooterState extends State<_WeatherFooter> {
  /// Giri dell'icona: uno a ogni tocco, così si vede che il tocco è arrivato.
  double _turns = 0;

  Future<void> _refresh() async {
    setState(() => _turns += 1);
    final refreshed = await widget.onRefresh?.call();
    if (refreshed == false && mounted) {
      AppSnackBar.showSuccess(context, 'trips.weather.already_fresh'.tr());
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.only(left: context.spacingSm),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.text,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          if (widget.onRefresh != null)
            // Ruota il bottone intero: DsIconButton accetta solo un IconData.
            AnimatedRotation(
              turns: _turns,
              duration: _kRefreshSpin,
              child: DsIconButton(
                key: const Key('pack_weather_refresh'),
                tooltip: 'trips.weather.refresh'.tr(),
                onPressed: _refresh,
                icon: Icons.refresh,
                color: cs.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _WeatherSurface extends StatelessWidget {
  const _WeatherSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.groupSurface,
      borderRadius: BorderRadius.circular(AppConstants.cardBorderRadius),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
