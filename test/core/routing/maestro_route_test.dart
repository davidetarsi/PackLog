import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pack_log/bootstrap.dart' show appBootstrapProvider;
import 'package:pack_log/core/analytics/core_analytics_service.dart';
import 'package:pack_log/core/auth/auth_provider.dart';
import 'package:pack_log/core/auth/auth_state.dart';
import 'package:pack_log/core/routing/app_router.dart';
import 'package:pack_log/features/onboarding/providers/onboarding_status_provider.dart';
import 'package:pack_log/features/tour/model/onboarding_state.dart';
import 'package:pack_log/features/tour/providers/post_login_onboarding_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pack_log/shared/dev/maestro/maestro_screen.dart';
import 'package:pack_log/shared/theme/app_theme.dart';
import '../../helpers/memory_asset_loader.dart';

class _Auth extends AuthNotifier {
  _Auth(this.initial);

  final AuthState initial;

  @override
  AuthState build() => initial;

  void change(AuthState next) => state = next;
}

class _Onboarding extends OnboardingStatus {
  @override
  Future<bool> build() async => true;
}

class _PostLogin extends PostLoginOnboarding {
  @override
  Future<OnboardingState> build() async =>
      const OnboardingState(step: OnboardingStep.done, hasExistingHouses: true);
}

class _Analytics extends Mock implements CoreAnalyticsService {}

void main() {
  testWidgets('fuori dalla build DEV il link Maestro non prepara niente', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    final container = ProviderContainer(
      overrides: [
        authNotifierProvider.overrideWith(
          () => _Auth(
            const AuthState.authenticated(
              userId: 'user-A',
              email: 'a@example.test',
            ),
          ),
        ),
        appBootstrapProvider.overrideWith((ref) async {}),
        onboardingStatusProvider.overrideWith(_Onboarding.new),
        postLoginOnboardingProvider.overrideWith(_PostLogin.new),
        coreAnalyticsServiceProvider.overrideWith((ref) => _Analytics()),
      ],
    );
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    router.go('/maestro/prepara?scenario=casa');

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en', 'US'), Locale('it', 'IT')],
        path: 'assets/translations',
        assetLoader: MemoryAssetLoader(readAppTranslations()),
        fallbackLocale: const Locale('en', 'US'),
        startLocale: const Locale('it', 'IT'),
        saveLocale: false,
        child: UncontrolledProviderScope(
          container: container,
          child: Builder(
            builder: (context) => MaterialApp.router(
              routerConfig: router,
              theme: AppTheme.light,
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MaestroScreen), findsNothing);
    expect(find.text('errors.feature_disabled'.tr()), findsOneWidget);
  });
}
