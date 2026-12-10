import 'dart:async';
import 'dart:io' show Platform;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';
import 'package:sqlite3/open.dart';

import 'package:pack_log/bootstrap.dart';
import 'package:pack_log/core/catalog/catalog_repository.dart';
import 'package:pack_log/core/catalog/catalog_store.dart';
import 'package:pack_log/core/database/database.dart';
import 'package:pack_log/core/routing/app_router.dart';
import 'package:pack_log/features/onboarding/providers/onboarding_status_provider.dart';
import 'package:pack_log/features/tour/providers/post_login_onboarding_provider.dart';

import '../../test/screenshots/support/harness.dart';

/// Da chiamare una volta, in `setUpAll`: SQLite, preferenze, lingua e
/// catalogo come li prepara `bootstrap` prima di `runApp`.
///
/// Gira uguale sul telefono (prova di fluidità) e sull'host (`flutter test`).
Future<void> preparaAppDiProva() async {
  if (Platform.isAndroid) {
    // Come `_initializePersistence`: su Android c'è solo libsqlcipher.so.
    open.overrideFor(OperatingSystem.android, openCipherOnAndroid);
    // Un DB in memoria nuovo per ogni flusso è voluto, non un errore.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  } else {
    useSystemSqlite();
  }
  // Preferenze in memoria: quelle vere dell'app sul telefono restano intatte.
  SharedPreferences.setMockInitialValues({});
  await EasyLocalization.ensureInitialized();
  // Il catalogo dei tag dall'asset dell'app, come al primo avvio senza rete.
  CatalogStore.languageCode = 'it';
  CatalogStore.set(await CatalogRepository().loadLocal());
}

/// L'app vera (`MyApp`: router, tema, traduzioni, avviso della valigia AI)
/// con un database Drift in memoria, un utente finto già entrato e i servizi
/// di rete sostituiti dagli stessi finti degli screenshot
/// ([overridesSenzaRete]). Supabase non viene mai inizializzato: un servizio
/// vero dimenticato fallirebbe invece di chiamare la rete.
class AppDiProva {
  AppDiProva._(this.tester, this.container, this.db);

  final WidgetTester tester;
  final ProviderContainer container;
  final AppDatabase db;

  GoRouter get router => container.read(appRouterProvider);

  /// Avvia l'app con i dati scritti da [dati] (passando dai repository veri)
  /// e gli [overrides] del flusso.
  static Future<AppDiProva> avvia(
    WidgetTester tester, {
    required Future<void> Function(ProviderContainer c) dati,
    List<Override> overrides = const [],
  }) async {
    // Il bundle tiene in cache il Future delle traduzioni nato nel test
    // precedente: riusarlo lascia Localizations in attesa per sempre.
    rootBundle.clear();
    SharedPreferences.setMockInitialValues({'onboarding_completed': true});
    PackageInfo.setMockInitialValues(
      appName: 'PackLog',
      packageName: 'com.davidetarsi.packlog.dev',
      version: '1.3.1',
      buildNumber: '10',
      buildSignature: '',
    );

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: overridesSenzaRete(
        AppSetup(extraOverrides: overrides),
        db: db,
        sync: syncDiProva(authenticated: true),
      ),
    );

    await tester.runAsync(() async {
      await dati(container);
      // `MyApp` crea il router solo a bootstrap concluso e onboarding letto:
      // li risolviamo prima, così il primo redirect è quello giusto.
      await container.read(appBootstrapProvider.future);
      await container.read(onboardingStatusProvider.future);
      await container.read(postLoginOnboardingProvider.future);
    });

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('it', 'IT'), Locale('en', 'US')],
        path: 'assets/translations',
        fallbackLocale: const Locale('en', 'US'),
        startLocale: const Locale('it', 'IT'),
        useOnlyLangCode: false,
        child: UncontrolledProviderScope(
          container: container,
          child: const MyApp(environment: Environment.dev),
        ),
      ),
    );

    final app = AppDiProva._(tester, container, db);
    await app.settle();
    return app;
  }

  /// Smonta l'app e libera container e DB dentro il test (vedi
  /// `ScreenshotApp.finish`: i timer pendenti vanno chiusi prima della fine).
  Future<void> chiudi() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(db.close);
    await tester.pump();
  }

  /// Lascia passare il tempo finché la UI si ferma, come
  /// `ScreenshotApp.settle`: niente `pumpAndSettle`, che con spinner e
  /// shimmer non finirebbe mai. Sul telefono i `pump` aspettano e basta: i
  /// fotogrammi li chiede l'app.
  Future<void> settle({int frames = 12}) async {
    for (var i = 0; i < frames; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> go(String location) async {
    router.go(location);
    await settle();
  }

  Future<void> push(String location) async {
    unawaited(router.push(location));
    await settle();
  }

  Future<void> tap(Finder finder, {int frames = 12}) async {
    await tester.tap(finder.first);
    await settle(frames: frames);
  }

  /// Porta [finder] a schermo e lascia disegnare la nuova posizione, così il
  /// tocco dopo cade nel punto giusto.
  Future<void> mostra(Finder finder) async {
    await tester.ensureVisible(finder.first);
    await settle(frames: 3);
  }

  /// Tocca [finder] dopo averlo portato a schermo.
  Future<void> mostraETocca(Finder finder) async {
    await mostra(finder);
    await tap(finder);
  }

  Future<void> enterText(Finder finder, String text) async {
    await tester.enterText(finder.first, text);
    await settle(frames: 4);
  }

  /// Un trascinamento col dito di [delta] in [durata]: tanti eventi a
  /// distanza di un fotogramma, come uno scorrimento vero, poi l'inerzia.
  Future<void> scorri(
    Finder scrollable,
    Offset delta, {
    Duration durata = const Duration(milliseconds: 600),
  }) async {
    await tester.timedDrag(scrollable.first, delta, durata);
    await settle();
  }

  /// Aspetta che [condizione] sia vera, al massimo [entro].
  Future<void> aspetta(
    bool Function() condizione, {
    required String cosa,
    Duration entro = const Duration(seconds: 30),
  }) async {
    final passi = entro.inMilliseconds ~/ 105;
    for (var i = 0; i < passi; i++) {
      if (condizione()) return;
      await settle(frames: 1);
    }
    if (!condizione()) {
      fail('Dopo ${entro.inSeconds} s non è successo: $cosa');
    }
  }
}
