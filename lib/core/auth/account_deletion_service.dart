import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sync/sync_provider.dart';
import 'auth_provider.dart';
import 'auth_repository.dart';

part 'account_deletion_service.g.dart';

/// Segno "cancellazione in corso": scritto prima di chiamare il server, tolto
/// solo quando il telefono è svuotato o si sa che non è stato cancellato
/// niente. Sta nelle preferenze e non nel database Drift, che viene svuotato.
const kAccountDeletionPendingKey = 'account_deletion_pending';

enum AccountDeletionOutcome {
  /// Account cancellato (o già sparito): sessione chiusa, telefono svuotato.
  deleted,

  /// Non cancellato, oppure esito ignoto (rete): in quel caso il segno resta
  /// e il prossimo avvio finisce il lavoro.
  failed,

  /// Il server rifiuta la sessione anche dopo il rinnovo: rientrare e riprovare.
  needsLogin,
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

  Future<AccountDeletionOutcome> delete() async {
    await _setPending(true);
    // Token fresco: un 401 da token scaduto non va scambiato per "cancellato".
    switch (await _repo.refreshSession()) {
      case SessionCheck.offline:
        await _setPending(false);
        return AccountDeletionOutcome.failed;
      case SessionCheck.gone:
        return _finish();
      case SessionCheck.valid:
        break;
    }

    var call = await _repo.callHardDelete();
    if (call == DeleteCall.offline) call = await _repo.callHardDelete();
    switch (call) {
      case DeleteCall.ok:
        return _finish();
      case DeleteCall.serverError:
        await _setPending(false);
        return AccountDeletionOutcome.failed;
      case DeleteCall.offline:
        // La risposta può essersi persa dopo la cancellazione: il segno resta.
        return AccountDeletionOutcome.failed;
      case DeleteCall.unauthorized:
        return _afterUnauthorized();
    }
  }

  /// All'avvio: finisce una cancellazione interrotta. `null` senza il segno.
  Future<AccountDeletionOutcome?> resumeIfPending() async {
    final prefs = await _preferences();
    if (prefs.getBool(kAccountDeletionPendingKey) != true) return null;
    debugPrint('[AccountDeletion] cancellazione interrotta: la riprendo');
    switch (await _repo.refreshSession()) {
      case SessionCheck.gone:
        return _finish();
      case SessionCheck.offline:
        return AccountDeletionOutcome.failed;
      case SessionCheck.valid:
        return delete();
    }
  }

  /// 401 dalla funzione: il rinnovo della sessione dice se l'account c'è.
  Future<AccountDeletionOutcome> _afterUnauthorized() async {
    switch (await _repo.refreshSession()) {
      case SessionCheck.gone:
        return _finish();
      case SessionCheck.offline:
        return AccountDeletionOutcome.failed;
      case SessionCheck.valid:
        if (await _repo.callHardDelete() == DeleteCall.ok) return _finish();
        await _setPending(false);
        return AccountDeletionOutcome.needsLogin;
    }
  }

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
    await _setPending(false);
    return AccountDeletionOutcome.deleted;
  }

  Future<void> _setPending(bool value) async {
    final prefs = await _preferences();
    if (value) {
      await prefs.setBool(kAccountDeletionPendingKey, true);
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
    };

@Riverpod(keepAlive: true)
AccountDeletionService accountDeletionService(Ref ref) {
  return AccountDeletionService(
    ref.read(authRepositoryProvider),
    wipeLocalData: () => ref.read(syncServiceProvider).wipeAllUserData(),
    preferences: SharedPreferences.getInstance,
  );
}
