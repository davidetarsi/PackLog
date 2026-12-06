import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/core/auth/account_deletion_service.dart';
import 'package:pack_log/core/auth/auth_repository.dart';
import 'package:pack_log/core/auth/auth_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Repository finto: risponde con le code di esiti decise dal test e registra
/// le chiamate in ordine.
class _FakeRepo implements AuthRepository {
  _FakeRepo({List<SessionCheck>? sessions, List<DeleteCall>? calls})
    : sessions = sessions ?? [SessionCheck.valid],
      deletes = calls ?? [DeleteCall.ok];

  final List<SessionCheck> sessions;
  final List<DeleteCall> deletes;
  final log = <String>[];
  bool signOutThrows = false;

  @override
  Future<SessionCheck> refreshSession() async {
    log.add('refresh');
    return sessions.length > 1 ? sessions.removeAt(0) : sessions.first;
  }

  @override
  Future<DeleteCall> callHardDelete() async {
    log.add('call');
    return deletes.length > 1 ? deletes.removeAt(0) : deletes.first;
  }

  @override
  Future<void> signOut() async {
    log.add('signOut');
    if (signOutThrows) throw StateError('sessione già chiusa');
  }

  AuthState auth = const AuthState.authenticated(
    userId: 'user-1',
    email: 'a@packlog.invalid',
  );

  @override
  AuthState get currentAuthState => auth;

  @override
  Stream<AuthState> get authStateChanges => const Stream.empty();

  @override
  Future<void> signInWithGoogle() async {}
}

void main() {
  late _FakeRepo repo;
  late int wipes;
  late AccountDeletionService service;

  Future<String?> marker() async => (await SharedPreferences.getInstance())
      .getString(kAccountDeletionPendingKey);
  Future<bool> pending() async => await marker() != null;

  void build(_FakeRepo r) {
    repo = r;
    service = AccountDeletionService(
      repo,
      wipeLocalData: () async {
        repo.log.add('wipe');
        wipes++;
      },
      preferences: SharedPreferences.getInstance,
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    wipes = 0;
    build(_FakeRepo());
  });

  group('delete', () {
    test('svuotamento che lancia: esito ignoto, il segno resta', () async {
      service = AccountDeletionService(
        repo,
        wipeLocalData: () async => throw StateError('disco pieno'),
        preferences: SharedPreferences.getInstance,
      );
      expect(await service.delete(), AccountDeletionOutcome.unknown);
      expect(await marker(), 'user-1');
    });

    test('ok: esce, svuota il telefono e toglie il segno', () async {
      expect(await service.delete(), AccountDeletionOutcome.deleted);
      expect(repo.log, ['refresh', 'call', 'signOut', 'wipe']);
      expect(await pending(), isNot(true));
    });

    test('errore del server: niente svuotato, segno tolto', () async {
      build(_FakeRepo(calls: [DeleteCall.serverError]));
      expect(await service.delete(), AccountDeletionOutcome.failed);
      expect(wipes, 0);
      expect(repo.log.contains('signOut'), isFalse);
      expect(await pending(), isNot(true));
    });

    test('rete caduta due volte: esito ignoto, segno lasciato', () async {
      build(_FakeRepo(calls: [DeleteCall.offline, DeleteCall.offline]));
      expect(await service.delete(), AccountDeletionOutcome.unknown);
      expect(await marker(), 'user-1');
      expect(repo.log.where((e) => e == 'call').length, 2);
      expect(wipes, 0);
      expect(await pending(), isTrue);
    });

    test('rete caduta e poi ok: cancellato', () async {
      build(_FakeRepo(calls: [DeleteCall.offline, DeleteCall.ok]));
      expect(await service.delete(), AccountDeletionOutcome.deleted);
      expect(wipes, 1);
    });

    test('401 e sessione che non si rinnova: era già cancellato', () async {
      build(
        _FakeRepo(
          sessions: [SessionCheck.valid, SessionCheck.gone],
          calls: [DeleteCall.unauthorized],
        ),
      );
      expect(await service.delete(), AccountDeletionOutcome.deleted);
      expect(repo.log, ['refresh', 'call', 'refresh', 'signOut', 'wipe']);
      expect(await pending(), isNot(true));
    });

    test('401 con sessione valida: un nuovo tentativo', () async {
      build(_FakeRepo(calls: [DeleteCall.unauthorized, DeleteCall.ok]));
      expect(await service.delete(), AccountDeletionOutcome.deleted);
      expect(repo.log.where((e) => e == 'call').length, 2);
    });

    test('401 anche dopo il rinnovo: rientrare e riprovare', () async {
      build(
        _FakeRepo(calls: [DeleteCall.unauthorized, DeleteCall.unauthorized]),
      );
      expect(await service.delete(), AccountDeletionOutcome.needsLogin);
      expect(wipes, 0);
      expect(await pending(), isNot(true));
    });

    test('401 e rinnovo senza rete: esito ignoto, segno lasciato', () async {
      build(
        _FakeRepo(
          sessions: [SessionCheck.valid, SessionCheck.offline],
          calls: [DeleteCall.unauthorized],
        ),
      );
      expect(await service.delete(), AccountDeletionOutcome.unknown);
      expect(wipes, 0);
      expect(await pending(), isTrue);
    });

    test(
      'rinnovo iniziale senza rete: nessuna chiamata, segno tolto',
      () async {
        build(_FakeRepo(sessions: [SessionCheck.offline]));
        expect(await service.delete(), AccountDeletionOutcome.failed);
        expect(repo.log, ['refresh']);
        expect(await pending(), isNot(true));
      },
    );

    test(
      'sessione rifiutata prima della chiamata: niente detto come cancellato',
      () async {
        build(_FakeRepo(sessions: [SessionCheck.gone]));
        expect(await service.delete(), AccountDeletionOutcome.needsLogin);
        expect(repo.log, ['refresh']);
        expect(wipes, 0);
        expect(await pending(), isFalse);
      },
    );

    test('signOut che lancia: il telefono si svuota lo stesso', () async {
      build(_FakeRepo()..signOutThrows = true);
      expect(await service.delete(), AccountDeletionOutcome.deleted);
      expect(wipes, 1);
      expect(await pending(), isNot(true));
    });

    test('il segno c\'è già quando parte la chiamata', () async {
      bool? durante;
      build(_FakeRepo());
      final r = repo;
      service = AccountDeletionService(
        _SpyRepo(r, () async => durante = await pending()),
        wipeLocalData: () async {},
        preferences: SharedPreferences.getInstance,
      );
      await service.delete();
      expect(durante, isTrue);
    });
  });

  group('resumeIfPending', () {
    test('ripresa con il rinnovo che poi cade: il segno resta', () async {
      SharedPreferences.setMockInitialValues({
        kAccountDeletionPendingKey: 'user-1',
      });
      build(_FakeRepo(sessions: [SessionCheck.valid, SessionCheck.offline]));
      expect(await service.resumeIfPending(), AccountDeletionOutcome.unknown);
      expect(await marker(), 'user-1');
      expect(wipes, 0);
    });

    test('segno di un altro account: tolto, niente cancellato', () async {
      SharedPreferences.setMockInitialValues({
        kAccountDeletionPendingKey: 'user-A',
      });
      build(_FakeRepo());
      expect(await service.resumeIfPending(), isNull);
      expect(repo.log, isEmpty);
      expect(wipes, 0);
      expect(await pending(), isFalse);
    });

    test(
      'segno e nessuna sessione (uscito prima di svuotare): svuota',
      () async {
        SharedPreferences.setMockInitialValues({
          kAccountDeletionPendingKey: 'user-1',
        });
        build(_FakeRepo(sessions: [SessionCheck.gone]));
        repo.auth = const AuthState.unauthenticated();
        expect(await service.resumeIfPending(), AccountDeletionOutcome.deleted);
        expect(wipes, 1);
        expect(await pending(), isFalse);
      },
    );

    test('senza segno: null e nessuna chiamata', () async {
      expect(await service.resumeIfPending(), isNull);
      expect(repo.log, isEmpty);
    });

    test('segno e sessione sparita: svuota e toglie il segno', () async {
      SharedPreferences.setMockInitialValues({
        kAccountDeletionPendingKey: 'user-1',
      });
      build(_FakeRepo(sessions: [SessionCheck.gone]));
      expect(await service.resumeIfPending(), AccountDeletionOutcome.deleted);
      expect(wipes, 1);
      expect(await pending(), isNot(true));
    });

    test('segno e sessione valida: rifà la cancellazione', () async {
      SharedPreferences.setMockInitialValues({
        kAccountDeletionPendingKey: 'user-1',
      });
      build(_FakeRepo());
      expect(await service.resumeIfPending(), AccountDeletionOutcome.deleted);
      expect(repo.log.contains('call'), isTrue);
      expect(wipes, 1);
    });

    test('segno e niente rete: resta per il prossimo avvio', () async {
      SharedPreferences.setMockInitialValues({
        kAccountDeletionPendingKey: 'user-1',
      });
      build(_FakeRepo(sessions: [SessionCheck.offline]));
      expect(await service.resumeIfPending(), AccountDeletionOutcome.unknown);
      expect(wipes, 0);
      expect(await pending(), isTrue);
    });
  });

  test('messaggio dopo Elimina account: nessuno se cancellato', () {
    expect(accountDeletionMessageKey(AccountDeletionOutcome.deleted), isNull);
    expect(
      accountDeletionMessageKey(AccountDeletionOutcome.failed),
      'profile.delete_account_failed',
    );
    expect(
      accountDeletionMessageKey(AccountDeletionOutcome.needsLogin),
      'profile.delete_account_needs_login',
    );
    expect(
      accountDeletionMessageKey(AccountDeletionOutcome.unknown),
      'profile.delete_account_unknown',
    );
  });
}

/// Come il repository finto, ma guarda il segno quando parte la chiamata.
class _SpyRepo extends _FakeRepo {
  _SpyRepo(this.inner, this.onCall);
  final _FakeRepo inner;
  final Future<void> Function() onCall;

  @override
  Future<DeleteCall> callHardDelete() async {
    await onCall();
    return inner.callHardDelete();
  }
}
