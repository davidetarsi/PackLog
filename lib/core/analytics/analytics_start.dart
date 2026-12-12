import '../auth/auth_state.dart';
import 'analytics_service.dart';
import 'core_analytics_service.dart';

/// Apre la sessione di analytics all'avvio, appena tgram è pronto: prima
/// l'identità della sessione salvata, poi `app_opened`. Senza l'identify
/// esplicito `app_opened` partirebbe anonimo ogni volta che l'auth si
/// risolve dopo tgram.
Future<void> openAnalyticsSession(
  AppAnalyticsService analytics,
  AuthState auth,
) async {
  if (auth case Authenticated(:final userId)) analytics.identifyUser(userId);
  analytics.onTgramReady();
  CoreAnalyticsService(analytics).trackAppOpened(trigger: 'cold_start');
}
