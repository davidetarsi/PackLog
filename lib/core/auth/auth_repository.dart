import 'auth_state.dart';

abstract class AuthRepository {
  AuthState get currentAuthState;

  Stream<AuthState> get authStateChanges;

  /// Unico metodo di accesso dell'app.
  ///
  /// Un login email/password è stato implementato e poi rimosso (2026-08-01):
  /// per la revisione Play si è scelto di fornire un **account Google di
  /// test** invece di un secondo provider. Vedi `ROADMAP_RILASCIO.md` §2.3 per
  /// la decisione e per il rischio che comporta (il risk engine di Google può
  /// sfidare l'accesso del revisore da IP datacenter).
  Future<void> signInWithGoogle();

  Future<void> signOut();

  /// Rinnova la sessione e dice se l'account c'è ancora. Usato dalla
  /// cancellazione dell'account (`AccountDeletionService`) per distinguere un
  /// token scaduto da un account già cancellato.
  Future<SessionCheck> refreshSession();

  /// GDPR Article 17 — Right to Erasure: chiama `hard-delete-account`, che
  /// cancella l'account e tutti i dati (lo `user.id` viene dal JWT, MAI dal
  /// client). Non lancia: l'esito dice cosa è successo. Uscire e svuotare il
  /// telefono spetta a `AccountDeletionService`.
  Future<DeleteCall> callHardDelete();
}

enum SessionCheck {
  /// Sessione rinnovata: l'account esiste.
  valid,

  /// Supabase rifiuta il rinnovo (utente o sessione inesistenti, nessuna
  /// sessione sul telefono): l'account non c'è più o la sessione è persa.
  gone,

  /// Rete assente o lenta: non si sa.
  offline,
}

enum DeleteCall { ok, unauthorized, serverError, offline }
