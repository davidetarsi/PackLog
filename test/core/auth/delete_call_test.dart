import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pack_log/core/auth/auth_repository.dart';
import 'package:pack_log/core/auth/supabase_auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Come una risposta di `hard-delete-account` diventa l'esito della chiamata:
/// decide se l'app crede l'account cancellato, da riprovare o ignoto.
void main() {
  test('401: sessione rifiutata', () {
    expect(
      deleteCallFor(const sb.FunctionException(status: 401)),
      DeleteCall.unauthorized,
    );
  });

  test('errori del server e altri 4xx: niente cancellato', () {
    for (final status in [400, 403, 500, 503]) {
      expect(
        deleteCallFor(sb.FunctionException(status: status)),
        DeleteCall.serverError,
        reason: '$status',
      );
    }
  });

  test('rete o tempo scaduto: esito ignoto', () {
    for (final e in <Object>[
      TimeoutException('lento'),
      const SocketException('giù'),
      http.ClientException('chiusa'),
    ]) {
      expect(deleteCallFor(e), DeleteCall.offline, reason: '$e');
    }
  });
}
