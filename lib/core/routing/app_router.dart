import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';

import '../monitoring/monitoring_service.dart';
import '../../bootstrap.dart';
import '../../features/onboarding/providers/onboarding_status_provider.dart';
import '../analytics/core_analytics_service.dart';
import 'analytics_navigator_observer.dart';
import '../../features/onboarding/view/onboarding_screen.dart';
import '../auth/auth_provider.dart';
import '../auth/auth_state.dart';
import '../../features/auth/view/login_screen.dart';
import '../../features/houses/view/houses_screen.dart';
import '../../features/houses/view/add_edit_house_screen.dart';
import '../../features/houses/view/house_detail_screen.dart';
import '../../features/kits/view/kit_detail_screen.dart';
import '../../features/kits/view/kit_editor_screen.dart';
import '../../features/profile/view/profile_screen.dart';
import '../../features/trips/view/ai_packing_wait_screen.dart';
import '../../features/trips/view/to_buy_screen.dart';
import '../../features/trips/view/trips_screen.dart';
import '../../features/trips/view/trip_detail_screen.dart';
import '../../features/trips/view/new_trip_screen.dart';
import '../../features/trips/view/pack_suitcase_screen.dart';
import '../../features/trips/view/trip_weather_screen.dart';
import '../../features/ai_input/view/ai_results_screen.dart';
import '../../features/tour/controllers/tour_orchestrator.dart';
import '../../features/tour/model/onboarding_state.dart';
import '../../features/tour/providers/post_login_onboarding_provider.dart';
import '../../features/tour/tour_keys.dart';
import '../../features/tour/view/ai_onboarding_intro_screen.dart';
import '../../features/tour/widgets/tour_trigger_wrapper.dart';
import '../../shared/dev/ds_theme_showcase_screen.dart';
import '../../shared/dev/maestro/maestro_screen.dart';
import '../../shared/widgets/main_shell.dart';
import '../../shared/widgets/ds_not_found_state.dart';
import '../../shared/widgets/ds_form_sheet.dart';

part 'app_router.g.dart';

/// Apre un viaggio sopra la lista dei Viaggi. Il dettaglio sta fuori dalla
/// shell: con un `go` diretto sarebbe l'unica pagina della pila e Indietro
/// chiuderebbe l'app.
void openTripOverTrips(GoRouter router, String location) {
  router.go('/trips');
  router.push(location);
}

/// Dove portare un account al primo avvio: "Dove vai?" (`/new-trip?first=1`),
/// da ogni rotta tranne quelle in cui sta già
/// facendo il suo percorso (nuovo viaggio, i viaggi e la loro valigia, il
/// primo onboarding) e il login. `null` se non serve nessun redirect.
@visibleForTesting
String? firstTripRedirect({
  required OnboardingStep? step,
  required String location,
}) {
  if (step != OnboardingStep.firstTrip) return null;
  const exempt = ['/new-trip', '/trips', '/onboarding', '/login'];
  if (exempt.any(location.startsWith)) return null;
  return '/new-trip?first=1';
}

class _AuthChangeNotifier extends ChangeNotifier {
  _AuthChangeNotifier(Ref ref) {
    ref.listen<AsyncValue<bool>>(onboardingStatusProvider, (_, _) {
      notifyListeners();
    });
    ref.listen<AsyncValue<OnboardingState>>(postLoginOnboardingProvider, (
      _,
      _,
    ) {
      notifyListeners();
    });
  }
}

@Riverpod(keepAlive: true)
GoRouter appRouter(Ref ref) {
  ref.watch(
    authNotifierProvider.select(
      (auth) => switch (auth) {
        Authenticated(:final userId) => userId,
        Unauthenticated() => null,
      },
    ),
  );
  final authChangeNotifier = _AuthChangeNotifier(ref);
  final rootNavigatorKey = GlobalKey<NavigatorState>();
  final housesNavigatorKey = GlobalKey<NavigatorState>();
  final tripsNavigatorKey = GlobalKey<NavigatorState>();

  final analytics = ref.read(coreAnalyticsServiceProvider);

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    observers: [
      AnalyticsNavigatorObserver(analytics),
      appSentryNavigatorObserver(),
    ],
    refreshListenable: authChangeNotifier,
    redirect: (context, state) {
      // 1. Wait for bootstrap
      final bootstrapState = ref.read(appBootstrapProvider);
      if (bootstrapState is! AsyncData) return null;

      // 2. Onboarding check
      final onboardingState = ref.read(onboardingStatusProvider);
      final bool onboardingCompleted = onboardingState.valueOrNull ?? false;
      final bool isOnOnboarding = state.matchedLocation == '/onboarding';

      if (!onboardingCompleted && !isOnOnboarding) return '/onboarding';
      if (onboardingCompleted && isOnOnboarding) return '/login';
      if (isOnOnboarding) {
        return null; // in-progress onboarding bypasses auth check
      }

      // 3. Auth check (unchanged)
      final authState = ref.read(authNotifierProvider);
      final isAuthenticated = authState is Authenticated;
      final isOnLogin = state.matchedLocation == '/login';

      if (!isAuthenticated && !isOnLogin) {
        debugPrint('[Router] redirect → /login (not authenticated)');
        return '/login';
      }
      if (isAuthenticated && isOnLogin) {
        debugPrint('[Router] redirect → / (authenticated, leaving login)');
        return '/';
      }

      // 4. Post-login onboarding redirect
      if (isAuthenticated) {
        final postLoginAsync = ref.read(postLoginOnboardingProvider);
        final postLoginStep = postLoginAsync.valueOrNull?.step;
        final isOnAiIntro = state.matchedLocation.startsWith(
          '/onboarding-ai-intro',
        );

        final firstTripTarget = firstTripRedirect(
          step: postLoginStep,
          location: state.matchedLocation,
        );
        if (firstTripTarget != null) return firstTripTarget;

        if (postLoginStep == OnboardingStep.aiIntro && !isOnAiIntro) {
          return '/onboarding-ai-intro';
        }
        if (postLoginStep != null &&
            postLoginStep != OnboardingStep.aiIntro &&
            isOnAiIntro) {
          // Dopo la prova AI si entra nella casa appena creata, con i capi
          // scansionati e il primo tip del tour.
          final houseId = postLoginAsync.valueOrNull?.defaultHouseId;
          if (postLoginStep == OnboardingStep.houseDetailTooltip &&
              houseId != null) {
            return '/houses/$houseId';
          }
          return '/';
        }
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/onboarding',
        name: 'onboarding',
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(
        path: '/login',
        name: 'login',
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: '/onboarding-ai-intro',
        name: 'onboarding-ai-intro',
        builder: (context, state) => const AiOnboardingIntroScreen(),
      ),
      GoRoute(
        path: '/onboarding-ai-intro/results',
        name: 'onboarding-ai-intro-results',
        builder: (context, state) =>
            const AiResultsScreen(isFirstTimeOnboarding: true),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            TourListener(child: MainShell(navigationShell: navigationShell)),
        branches: [
          StatefulShellBranch(
            navigatorKey: housesNavigatorKey,
            routes: [
              GoRoute(
                path: '/',
                name: 'houses',
                builder: (context, state) => const HousesScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: tripsNavigatorKey,
            routes: [
              GoRoute(
                path: '/trips',
                name: 'trips',
                builder: (context, state) => const TripsScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/profile',
        name: 'profile',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const ProfileScreen(),
      ),
      GoRoute(
        path: '/houses/:id',
        name: 'house-detail',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) {
            return _ErrorScreen(message: 'common.content_unavailable'.tr());
          }
          return TourTriggerWrapper(
            triggerStep: OnboardingStep.houseDetailTooltip,
            houseId: id,
            title: 'tour.house_detail_tooltip.title'.tr(),
            body: 'tour.house_detail_tooltip.body'.tr(),
            keyTarget: tourKeys.houseTitle,
            isSpotlight: true,
            // Target nell'AppBar: la card deve stare sotto, non sopra (il
            // default per gli step spotlight la metterebbe fuori vista).
            align: ContentAlign.bottom,
            advancesOnOk: true,
            // Toccare il nome evidenziato fa quello che il tip suggerisce.
            onTargetTap: () => showAddEditHouseSheet(context, houseId: id),
            child: HouseDetailScreen(
              houseId: id,
              // `?add=manual` arriva da Crea → "scrivili a mano".
              openRapidFire: state.uri.queryParameters['add'] == 'manual',
            ),
          );
        },
      ),
      // `kits/new` prima di `kits/:kitId`, che altrimenti la prenderebbe per
      // un id. Gli oggetti già dentro il kit nuovo arrivano in `extra`.
      GoRoute(
        path: '/houses/:id/kits/new',
        name: 'kit-new',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) {
            return MaterialPage<void>(
              key: state.pageKey,
              child: _ErrorScreen(message: 'common.content_unavailable'.tr()),
            );
          }
          final extra = state.extra;
          return DsFormSheetPage<bool>(
            key: state.pageKey,
            name: state.name,
            builder: (_) => KitEditorScreen(
              houseId: id,
              initialItemIds: extra is List<String> ? extra : const [],
            ),
          );
        },
      ),
      GoRoute(
        path: '/houses/:id/kits/:kitId',
        name: 'kit-detail',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'];
          final kitId = state.pathParameters['kitId'];
          if (id == null || id.isEmpty || kitId == null || kitId.isEmpty) {
            return _ErrorScreen(message: 'common.content_unavailable'.tr());
          }
          return KitDetailScreen(houseId: id, kitId: kitId);
        },
      ),
      GoRoute(
        path: '/houses/:id/kits/:kitId/edit',
        name: 'kit-edit',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) {
          final id = state.pathParameters['id'];
          final kitId = state.pathParameters['kitId'];
          if (id == null || id.isEmpty || kitId == null || kitId.isEmpty) {
            return MaterialPage<void>(
              key: state.pageKey,
              child: _ErrorScreen(message: 'common.content_unavailable'.tr()),
            );
          }
          return DsFormSheetPage<bool>(
            key: state.pageKey,
            name: state.name,
            builder: (_) => KitEditorScreen(
              houseId: id,
              kitId: kitId,
              // `?add=1` arriva da "Aggiungi oggetti": tastiera già su.
              focusAdd: state.uri.queryParameters['add'] == '1',
            ),
          );
        },
      ),
      GoRoute(
        path: '/houses/:id/ai-import/results',
        name: 'ai-import-results',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) {
            return _ErrorScreen(message: 'common.content_unavailable'.tr());
          }
          return AiResultsScreen(houseId: id, isFirstTimeOnboarding: false);
        },
      ),
      // Prima di `/trips/:id`, che altrimenti la prenderebbe per un id.
      GoRoute(
        path: '/trips/to-buy',
        name: 'trips-to-buy',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const ToBuyScreen(),
      ),
      GoRoute(
        path: '/trips/:id/needs',
        name: 'trip-needs',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) {
            return _ErrorScreen(message: 'common.content_unavailable'.tr());
          }
          return TripDetailScreen(
            tripId: id,
            showNeeds: true,
            initialSlotId: state.uri.queryParameters['slot'],
          );
        },
      ),
      GoRoute(
        path: '/trips/:id',
        name: 'trip-detail',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) {
            return _ErrorScreen(message: 'common.content_unavailable'.tr());
          }
          // `?slot=<id>` apre la barra per riempire quel posto della valigia.
          return TripDetailScreen(
            tripId: id,
            initialSlotId: state.uri.queryParameters['slot'],
            firstReview: state.uri.queryParameters['review'] == '1',
          );
        },
      ),
      GoRoute(
        path: '/new-trip',
        name: 'trip-new',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => TourTriggerWrapper(
          triggerStep: OnboardingStep.tripCreationTooltip,
          title: 'tour.trip_creation_tooltip.title'.tr(),
          body: 'tour.trip_creation_tooltip.body'.tr(),
          advancesOnOk: true,
          child: NewTripScreen(
            firstRun: state.uri.queryParameters['first'] == '1',
            reuseFromId: state.uri.queryParameters['reuseFrom'],
          ),
        ),
      ),
      GoRoute(
        path: '/trips/:id/edit-info',
        name: 'trip-edit-info',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) {
            return _ErrorScreen(message: 'common.content_unavailable'.tr());
          }
          // Stessa pagina del nuovo viaggio, in modifica.
          return NewTripScreen(tripId: id);
        },
      ),
      GoRoute(
        path: '/trips/:id/edit-items',
        name: 'trip-edit-items',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) {
            return _ErrorScreen(message: 'common.content_unavailable'.tr());
          }
          return PackSuitcaseScreen(
            tripId: id,
            fromNewTrip: state.uri.queryParameters['from'] == 'new',
          );
        },
      ),
      GoRoute(
        path: '/trips/:id/weather',
        name: 'trip-weather',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) {
            return _ErrorScreen(message: 'common.content_unavailable'.tr());
          }
          return TripWeatherScreen(
            tripId: id,
            stopIndex:
                int.tryParse(state.uri.queryParameters['stop'] ?? '') ?? 0,
          );
        },
      ),
      GoRoute(
        path: '/ai-packing',
        name: 'trip-ai-packing',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const AiPackingWaitScreen(),
      ),
      GoRoute(
        path: '/dev/ds-showcase',
        name: 'ds-showcase',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          if (!kDebugMode) {
            return _ErrorScreen(message: 'errors.feature_disabled'.tr());
          }
          return const DsThemeShowcaseScreen();
        },
      ),
      // Link dei flussi Maestro (packlog-dev://app/maestro/prepara?scenario=…):
      // solo nella build DEV, che è anche l'unica a registrare lo schema.
      GoRoute(
        path: '/maestro/:azione',
        name: 'maestro',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final azione = MaestroAzione.values
              .asNameMap()[state.pathParameters['azione']];
          if (!isDevEnvironment || azione == null) {
            return _ErrorScreen(message: 'errors.feature_disabled'.tr());
          }
          return MaestroScreen(
            azione: azione,
            scenario: state.uri.queryParameters['scenario'],
            valigia: state.uri.queryParameters['valigia'] == '1',
          );
        },
      ),
    ],
    errorBuilder: (context, state) => _ErrorScreen(
      title: 'common.page_not_found'.tr(),
      message: 'common.page_not_found_hint'.tr(),
    ),
  );
  ref.onDispose(() {
    router.dispose();
    authChangeNotifier.dispose();
  });
  return router;
}

/// Pagina di errore "full screen" usata dal router quando un path matcha ma
/// i parametri sono invalidi, una feature è disabilitata, o `errorBuilder`
/// finale di GoRouter ha catturato un errore di navigazione. Single source
/// of truth: prima esisteva sia inline in `errorBuilder` sia come classe
/// separata, con lo stesso layout copiato due volte.
class _ErrorScreen extends StatelessWidget {
  final String message;
  final String? title;

  const _ErrorScreen({required this.message, this.title});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title ?? 'common.page_unavailable'.tr())),
    body: DsNotFoundState(
      title: title ?? 'common.page_unavailable'.tr(),
      message: message,
      actionLabel: 'houses.back_to_houses'.tr(),
      onAction: () => context.go('/'),
    ),
  );
}
