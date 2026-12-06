import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../shared/config/app_config.dart';
import 'auth_exceptions.dart';
import 'auth_repository.dart';
import 'auth_state.dart';

class SupabaseAuthRepository implements AuthRepository {
  final sb.SupabaseClient _client;
  final GoogleSignIn _googleSignIn;

  SupabaseAuthRepository({
    sb.SupabaseClient? client,
    GoogleSignIn? googleSignIn,
  }) : _client = client ?? sb.Supabase.instance.client,
       _googleSignIn =
           googleSignIn ??
           GoogleSignIn(serverClientId: AppConfig.googleWebClientId);

  @override
  AuthState get currentAuthState {
    final session = _client.auth.currentSession;
    final user = _client.auth.currentUser;
    if (session != null && user != null) {
      return AuthState.authenticated(
        userId: user.id,
        email: user.email ?? '',
        displayName: user.userMetadata?['full_name']?.toString(),
      );
    }
    return const AuthState.unauthenticated();
  }

  @override
  Stream<AuthState> get authStateChanges {
    return _client.auth.onAuthStateChange.map((event) {
      final session = event.session;
      final user = session?.user;
      if (session != null && user != null) {
        return AuthState.authenticated(
          userId: user.id,
          email: user.email ?? '',
          displayName: user.userMetadata?['full_name']?.toString(),
        );
      }
      return const AuthState.unauthenticated();
    });
  }

  @override
  Future<void> signInWithGoogle() async {
    try {
      debugPrint('[Auth] 1/4 avvio Google sign-in...');
      final googleUser = await _googleSignIn.signIn();
      if (googleUser == null) {
        throw const SignInFailedException(
          'Google sign-in cancelled by user',
          reason: AuthFailureReason.cancelled,
        );
      }
      debugPrint('[Auth] 2/4 Google user ottenuto, richiedo tokens...');

      final googleAuth = await googleUser.authentication;
      final idToken = googleAuth.idToken;
      final accessToken = googleAuth.accessToken;
      debugPrint('[Auth] 3/4 Tokens ottenuti, invio a Supabase...');

      if (idToken == null) {
        throw const SignInFailedException('Failed to obtain Google ID token');
      }

      await _client.auth
          .signInWithIdToken(
            provider: sb.OAuthProvider.google,
            idToken: idToken,
            accessToken: accessToken,
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () => throw const SignInFailedException(
              'Connessione a Supabase scaduta. Controlla la connessione o riprova.',
              reason: AuthFailureReason.networkError,
            ),
          );
      debugPrint('[Auth] 4/4 ✅ Supabase auth completata');
    } on SignInFailedException {
      rethrow;
    } on sb.AuthException catch (e, st) {
      throw SignInFailedException(
        e.message,
        reason: reasonFromSupabaseError(e),
        originalError: e,
        stackTrace: st,
      );
    } catch (e, st) {
      throw SignInFailedException(
        'Unexpected error during Google sign-in',
        reason: reasonFromSupabaseError(e),
        originalError: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> signOut() async {
    // Google per primo ma senza bloccare: la sessione che conta è quella di
    // Supabase, che chiude l'accesso e ferma la sincronizzazione.
    try {
      await _googleSignIn.signOut();
    } catch (e) {
      debugPrint('[Auth] uscita da Google fallita, si prosegue: $e');
    }
    try {
      await _client.auth.signOut();
    } on sb.AuthException catch (e, st) {
      throw SignOutFailedException(e.message, originalError: e, stackTrace: st);
    }
  }

  @override
  Future<SessionCheck> refreshSession() async {
    try {
      await _client.auth.refreshSession().timeout(const Duration(seconds: 15));
      return SessionCheck.valid;
    } catch (e) {
      debugPrint('[Auth] refreshSession: $e');
      return sessionCheckFor(e);
    }
  }

  @override
  Future<DeleteCall> callHardDelete() async {
    try {
      // Edge function `hard-delete-account` legge user.id dal JWT lato
      // server. Nessun body necessario.
      await _client.functions
          .invoke('hard-delete-account', method: sb.HttpMethod.post)
          .timeout(const Duration(seconds: 30));
      return DeleteCall.ok;
    } catch (e) {
      debugPrint('[Auth] hard-delete-account: $e');
      return deleteCallFor(e);
    }
  }
}

/// L'esito di un rinnovo della sessione fallito con [error], per
/// [AuthRepository.refreshSession].
@visibleForTesting
///
/// `gone` solo quando Auth dice che la sessione o l'utente non ci sono più (o
/// sul telefono non c'è una sessione): è ciò che succede dopo una
/// cancellazione riuscita, perché la cascata toglie anche i refresh token.
/// Tutto il resto (rete, limiti di richieste, errori del server, codici
/// sconosciuti) è `offline`: non dice niente sull'account, e scambiarlo per
/// "cancellato" farebbe credere all'utente di aver chiuso un account vivo.
SessionCheck sessionCheckFor(Object error) {
  if (error is sb.AuthSessionMissingException) return SessionCheck.gone;
  if (error is sb.AuthRetryableFetchException) return SessionCheck.offline;
  if (error is sb.AuthException) {
    const goneCodes = {
      'refresh_token_not_found',
      'session_not_found',
      'user_not_found',
    };
    if (goneCodes.contains(error.code)) return SessionCheck.gone;
    if (error.code == null &&
        error.message.toLowerCase().contains('refresh token not found')) {
      return SessionCheck.gone;
    }
  }
  return SessionCheck.offline;
}

/// L'esito di una chiamata a `hard-delete-account` fallita con [error], per
/// [AuthRepository.callHardDelete]. Una risposta HTTP dice che il server ha
/// deciso (401: sessione rifiutata; il resto: niente cancellato); un'eccezione
/// di rete o un tempo scaduto non dicono niente, perché la risposta può
/// essersi persa dopo la cancellazione.
@visibleForTesting
DeleteCall deleteCallFor(Object error) {
  if (error is sb.FunctionException) {
    return error.status == 401
        ? DeleteCall.unauthorized
        : DeleteCall.serverError;
  }
  return DeleteCall.offline;
}
