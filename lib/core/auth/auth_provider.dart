import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
// `show Supabase`: il package esporta un proprio `AuthState` che collide con
// quello di dominio in `auth_state.dart`.
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../../core/analytics/analytics_service.dart';
import '../../core/analytics/core_analytics_service.dart';
import '../../core/consent/consent_provider.dart';
import '../../core/monitoring/monitoring_service.dart';
import '../../features/demo/demo_wardrobe_seeder.dart';
import '../../features/houses/providers/house_provider.dart';
import '../../features/items/providers/item_metadata_service_provider.dart';
import '../../features/items/providers/item_provider.dart';
import '../../features/promo/providers/promo_code_provider.dart';
import '../sync/sync_provider.dart';
import '../sync/sync_session.dart';
import 'auth_repository.dart';
import 'auth_state.dart';
import 'supabase_auth_repository.dart';

part 'auth_provider.g.dart';

@Riverpod(keepAlive: true)
AuthRepository authRepository(Ref ref) {
  return SupabaseAuthRepository();
}

@Riverpod(keepAlive: true)
class AuthNotifier extends _$AuthNotifier {
  @override
  AuthState build() {
    final repo = ref.watch(authRepositoryProvider);

    final initial = repo.currentAuthState;
    _resolveIdentity(initial);
    ref.listen(syncTriggerProvider, (_, _) {
      final current = state;
      if (current case Authenticated(:final userId)) {
        final orchestrator = ref.read(syncOrchestratorProvider);
        if (orchestrator.currentUserId != userId) return;
        final context = orchestrator.captureLocalWriteContext();
        if (context != null) {
          unawaited(_backfillItemMetadata(context));
          if (ref.read(demoWardrobeEnabledProvider)) {
            unawaited(_seedDemoWardrobe(context));
          }
        }
      }
    });

    AuthState previous = initial;
    final subscription = repo.authStateChanges.listen((authState) {
      _trackAuthTransition(previous, authState);
      previous = authState;
      state = authState;
      _resolveIdentity(authState);
    });

    ref.onDispose(subscription.cancel);

    return initial;
  }

  /// Aggiorna l'identità utente in Sentry e Amplitude a ogni cambio di stato auth.
  /// Passa SOLO lo userId — niente email o PII (GDPR).
  void _resolveIdentity(AuthState authState) {
    debugPrint('[Auth] _resolveIdentity: $authState');
    switch (authState) {
      case Authenticated(:final userId):
        ref.read(monitoringServiceProvider).identifyUser(userId);
        ref.read(analyticsServiceProvider).identifyUser(userId);
        unawaited(_flushConsentToRemote());
        unawaited(_redeemPendingPromo());
      case Unauthenticated():
        ref.read(monitoringServiceProvider).clearUser();
        ref.read(analyticsServiceProvider).clearUser();
    }
    debugPrint('[Auth] _resolveIdentity completato');
  }

  /// Riversa su Supabase il consenso registrato in locale.
  ///
  /// Non può avvenire quando il consenso viene prestato: in quel momento non
  /// esiste ancora una sessione autenticata né la riga in `public.users`
  /// (creata dal trigger `on_auth_user_created`), e la RPC richiede
  /// `auth.uid()`. Il primo login utile è quindi la prima occasione possibile.
  ///
  /// Viene trasmesso il timestamp **originale** della spunta, non quello di
  /// adesso: il registro deve dire quando il consenso è stato prestato.
  ///
  /// Errori assorbiti: se la RPC fallisce (rete assente, riga non ancora
  /// creata) il flag locale resta non sincronizzato e si riprova al login
  /// successivo. La RPC è idempotente, quindi ripetere non fa danno.
  Future<void> _flushConsentToRemote() async {
    final consent = ref.read(consentServiceProvider);
    if (!consent.needsRemoteFlush) return;

    final givenAt = consent.givenAt;
    if (givenAt == null) return;

    try {
      await Supabase.instance.client.rpc(
        'record_consent',
        params: {
          'p_given_at': givenAt.toIso8601String(),
          'p_policy_version': consent.policyVersion,
        },
      );
      await consent.markSyncedRemote();
      debugPrint('[Auth] consenso registrato su Supabase');
    } catch (e) {
      debugPrint(
        '[Auth] flush consenso fallito (riprovo al prossimo login): $e',
      );
    }
  }

  /// Attiva il codice promo scritto sulla schermata di login.
  ///
  /// Come il consenso, il codice arriva prima che l'utente esista su
  /// Supabase: la RPC richiede `auth.uid()`, quindi si attiva al primo
  /// accesso utile. L'esito va a [PendingPromoOutcome], che la shell mostra.
  /// Se la richiesta non arriva il codice resta salvato e si riprova al login
  /// successivo.
  Future<void> _redeemPendingPromo() async {
    try {
      final result = await ref.read(promoCodeServiceProvider).redeemPending();
      if (result == null) return;
      ref.read(pendingPromoOutcomeProvider.notifier).report(result);
    } catch (e) {
      debugPrint('[Auth] codice promo non attivato (riprovo al login): $e');
    }
  }

  /// Solo nella build del test chiuso: dopo un pull riuscito, un account
  /// senza case riceve gli armadi di prova. Gli errori restano dentro:
  /// l'accesso non deve mai dipendere da questo.
  Future<void> _seedDemoWardrobe(SyncSessionContext context) async {
    try {
      final orchestrator = ref.read(syncOrchestratorProvider);
      final seeded = await ref
          .read(demoWardrobeSeederProvider)
          .seedIfNeeded(
            context.userId,
            // Come ogni scrittura locale: se l'account cambia a metà, la casa
            // non finisce nei dati dell'account nuovo.
            commit: (write) => orchestrator.commitLocalWrite(context, () {
              if (!orchestrator.isLocalWriteContextCurrent(context)) {
                throw const SyncSessionInvalid();
              }
              return write();
            }),
          );
      final authState = state;
      final current =
          identical(ref.read(syncOrchestratorProvider), orchestrator) &&
          orchestrator.isLocalWriteContextCurrent(context) &&
          authState is Authenticated &&
          authState.userId == context.userId;
      if (!seeded || !current) return;
      ref.invalidate(houseNotifierProvider);
      orchestrator.requestSync();
    } catch (e) {
      debugPrint('[Auth] armadi di prova non creati: $e');
    }
  }

  /// Completa in background la scheda degli oggetti che non ce l'hanno
  /// (aggiunti offline o prima di `item-metadata`). Gli errori restano dentro:
  /// l'accesso non deve mai dipendere da questo.
  Future<void> _backfillItemMetadata(SyncSessionContext context) async {
    try {
      final orchestrator = ref.read(syncOrchestratorProvider);
      final houses = await ref.read(itemMetadataBackfillProvider).run(context);
      bool isCurrent() {
        final authState = state;
        return identical(ref.read(syncOrchestratorProvider), orchestrator) &&
            orchestrator.isLocalWriteContextCurrent(context) &&
            authState is Authenticated &&
            authState.userId == context.userId;
      }

      if (!isCurrent()) return;
      if (houses.isEmpty) return;
      for (final houseId in houses) {
        if (!isCurrent()) return;
        ref.invalidate(itemNotifierProvider(houseId));
      }
      if (isCurrent()) orchestrator.requestSync();
    } catch (e) {
      debugPrint('[Auth] recupero schede non partito: $e');
    }
  }

  /// Emette `logout` alla transizione Authenticated → Unauthenticated.
  /// Idempotente sugli "stessi stati ripetuti".
  ///
  /// **`login_completed` non si emette qui**, per quanto la transizione
  /// inversa sembri il posto naturale. L'unico emettitore è [LoginScreen], sul
  /// tap che completa il login. Due ragioni, entrambe verificate sui dati:
  ///
  /// 1. Con entrambi gli emettitori ogni login riuscito contava **due volte**
  ///    (22 eventi per 11 login reali, contro 34 `login_attempted`).
  /// 2. Questa transizione scatta anche al riavvio dell'app con una sessione
  ///    ripristinata, che non è un login: contarla gonfiava il funnel di
  ///    attivazione con sessioni semplicemente riaperte.
  ///
  /// `logout` invece resta qui: non ha un emettitore concorrente e la
  /// transizione è l'unico punto che intercetta anche i logout non
  /// interattivi (sessione revocata, cambio account).
  void _trackAuthTransition(AuthState prev, AuthState next) {
    if (next is Unauthenticated && prev is Authenticated) {
      ref.read(coreAnalyticsServiceProvider).trackLogout();
    }
  }
}

/// User ID dell'utente loggato, nullable.
/// La responsabilità di gestire il caso null spetta al chiamante.
@Riverpod(keepAlive: true)
String? currentUserId(Ref ref) {
  final authState = ref.watch(authNotifierProvider);
  return switch (authState) {
    Authenticated(:final userId) => userId,
    Unauthenticated() => null,
  };
}
