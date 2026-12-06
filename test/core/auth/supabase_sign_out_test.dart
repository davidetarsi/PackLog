import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pack_log/core/auth/supabase_auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class _MockClient extends Mock implements sb.SupabaseClient {}

class _MockAuth extends Mock implements sb.GoTrueClient {}

class _MockGoogle extends Mock implements GoogleSignIn {}

/// L'uscita da Supabase è quella che conta (chiude la sessione e ferma la
/// sincronizzazione): un errore dell'uscita da Google non deve saltarla.
void main() {
  test('Google che lancia: l\'uscita da Supabase avviene lo stesso', () async {
    final client = _MockClient();
    final auth = _MockAuth();
    final google = _MockGoogle();
    when(() => client.auth).thenReturn(auth);
    when(() => auth.signOut()).thenAnswer((_) async {});
    when(() => google.signOut()).thenThrow(StateError('play services'));

    final repo = SupabaseAuthRepository(client: client, googleSignIn: google);
    await repo.signOut();

    verify(() => auth.signOut()).called(1);
  });
}
