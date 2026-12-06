import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sync/sync_provider.dart';
import 'auth_provider.dart';
import 'auth_repository.dart';
import 'auth_state.dart';

part 'account_deletion_service.g.dart';

/// Segno "cancellazione in corso": l'ID dell'account da cancellare, scritto
/// prima di chiamare il server e tolto solo quando il telefono è svuotato o
/// si sa che non è stato cancellato niente. Porta l'ID perché un altro account
/// entrato dopo non venga mai cancellato al suo posto. Sta nelle preferenze e
/// non nel database Drift, che viene svuotato.
const kAccountDeletionPendingKey = 'account_deletion_pending';

enum AccountDeletionOutcome {
  /// Account cancellato (o già sparito): sessione chiusa, telefono svuotato.
  deleted,

  /// Non cancellato: account e dati intatti.
  failed,

  /// Il server rifiuta la sessione anche dopo il rinnovo: rientrare e riprovare.
  needsLogin,

  /// Esito ignoto (rete caduta dopo la chiamata): il segno resta e il
  /// prossimo avvio dell'app finisce il lavoro.
  unknown,
}

/// "Elimina account" (GDPR art. 17) dal lato dell'app.
///
/// Disegno: docs/superpowers/specs/2026-12-06-cancellazione-account-design.md.
/// Il server toglie tutto in un colpo (`hard-delete-account`); qui si evita
/// che un esito ambiguo (risposta persa, 401, app chiusa a metà) lasci sul
/// telefono i dati di un account che non esiste più.
class AccountDeletionService {
  AccountDeletionService(
    this._repo, {
    required Future<void> Function() wipeLocalData,
    required Future<SharedPreferences> Function() preferences,
  }) : _wipeLocalData = wipeLocalData,
       _preferences = preferences;

  final AuthRepository _repo;
  final Future<void> Function() _wipeLocalData;
  final Future<SharedPreferences> Function() _preferences;

  /// Non lancia mai: un errore imprevisto (per esempio lo svuotamento del
  /// telefono) vale come esito ignoto, col segno lasciato per il prossimo avvio.
  Future<AccountDeletionOutcome> delete() => _delete(resuming: false);

  Future<AccountDeletionOutcome> _delete({required bool resuming}) async {
    try {
      return await _run(resuming: resuming);
    } catch (e) {
      debugPrint('[AccountDeletion] errore imprevisto: $e');
      final prefs = await _preferences();
      return prefs.getString(kAccountDeletionPendingKey) != null
          ? AccountDeletionOutcome.unknown
          : AccountDeletionOutcome.failed;
    }
  }

  Future<AccountDeletionOutcome> _run({required bool resuming}) async {
    final userId = _currentUserId();
    if (userId == null) return AccountDeletionOutcome.needsLogin;
    await _setPending(userId);
    // Token fresco: un 401 da token scaduto non va scambiato per "cancellato".
    switch (await _repo.refreshSession()) {
      case SessionCheck.offline:
        // In una ripresa una chiamata era già partita prima: l'esito resta
        // ignoto e il segno pure.
        if (resuming) return AccountDeletionOutcome.unknown;
        await _setPending(null);
        return AccountDeletionOutcome.failed;
      case SessionCheck.gone:
        // Nessuna chiamata è partita: non si può dire che sia cancellato.
        await _setPending(null);
        return AccountDeletionOutcome.needsLogin;
      case SessionCheck.valid:
        break;
    }

    var call = await _repo.callHardDelete();
    if (call == DeleteCall.offline) call = await _repo.callHardDelete();
    switch (call) {
      case DeleteCall.ok:
        return _finish();
      case DeleteCall.serverError:
        await _setPending(null);
        return AccountDeletionOutcome.failed;
      case DeleteCall.offline:
        // La risposta può essersi persa dopo la cancellazione: il segno resta.
        return AccountDeletionOutcome.unknown;
      case DeleteCall.unauthorized:
        return _afterUnauthorized();
    }
  }

  /// All'avvio: finisce una cancellazione interrotta. `null` senza il segno, o
  /// con il segno di un account diverso da quello entrato adesso.
  Future<AccountDeletionOutcome?> resumeIfPending() async {
    final prefs = await _preferences();
    final pending = prefs.getString(kAccountDeletionPendingKey);
    if (pending == null) return null;
    final current = _currentUserId();
    if (current != null && current != pending) {
      debugPrint('[AccountDeletion] segno di un altro account: lo tolgo');
      await _setPending(null);
      return null;
    }
    debugPrint('[AccountDeletion] cancellazione interrotta: la riprendo');
    // Senza sessione: l'uscita era già avvenuta, manca solo lo svuotamento.
    if (current == null) return _finish();
    switch (await _repo.refreshSession()) {
      case SessionCheck.gone:
        return _finish();
      case SessionCheck.offline:
        return AccountDeletionOutcome.unknown;
      case SessionCheck.valid:
        return _delete(resuming: true);
    }
  }

  /// 401 dalla funzione: il rinnovo della sessione dice se l'account c'è.
  Future<AccountDeletionOutcome> _afterUnauthorized() async {
    switch (await _repo.refreshSession()) {
      case SessionCheck.gone:
        return _finish();
      case SessionCheck.offline:
        return AccountDeletionOutcome.unknown;
      case SessionCheck.valid:
        switch (await _repo.callHardDelete()) {
          case DeleteCall.ok:
            return _finish();
          case DeleteCall.offline:
            return AccountDeletionOutcome.unknown;
          case DeleteCall.serverError:
            await _setPending(null);
            return AccountDeletionOutcome.failed;
          case DeleteCall.unauthorized:
            await _setPending(null);
            return AccountDeletionOutcome.needsLogin;
        }
    }
  }

  String? _currentUserId() => switch (_repo.currentAuthState) {
    Authenticated(:final userId) => userId,
    Unauthenticated() => null,
  };

  /// Esce (ferma anche la sincronizzazione col cambio di sessione), svuota il
  /// telefono, poi toglie il segno: se l'app muore prima, il segno resta e il
  /// prossimo avvio svuota.
  Future<AccountDeletionOutcome> _finish() async {
    try {
      await _repo.signOut();
    } catch (e) {
      debugPrint('[AccountDeletion] signOut fallito, si prosegue: $e');
    }
    await _wipeLocalData();
    await _setPending(null);
    return AccountDeletionOutcome.deleted;
  }

  Future<void> _setPending(String? userId) async {
    final prefs = await _preferences();
    if (userId != null) {
      await prefs.setString(kAccountDeletionPendingKey, userId);
    } else {
      await prefs.remove(kAccountDeletionPendingKey);
    }
  }
}

/// Il messaggio d'errore da mostrare dopo "Elimina account", o `null` quando
/// l'utente sta già andando al login perché l'account non c'è più.
String? accountDeletionMessageKey(AccountDeletionOutcome outcome) =>
    switch (outcome) {
      AccountDeletionOutcome.deleted => null,
      AccountDeletionOutcome.failed => 'profile.delete_account_failed',
      AccountDeletionOutcome.needsLogin => 'profile.delete_account_needs_login',
      AccountDeletionOutcome.unknown => 'profile.delete_account_unknown',
    };

@Riverpod(keepAlive: true)
AccountDeletionService accountDeletionService(Ref ref) {
  return AccountDeletionService(
    ref.read(authRepositoryProvider),
    wipeLocalData: () => ref.read(syncServiceProvider).wipeAllUserData(),
    preferences: SharedPreferences.getInstance,
  );
}
