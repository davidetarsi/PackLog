import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/core/auth/auth_repository.dart';
import 'package:pack_log/core/auth/supabase_auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Quando un rinnovo rifiutato vuol dire "l'account o la sessione non ci sono
/// più" e quando invece non dice niente: decide se la cancellazione
/// dell'account risulta fatta.
void main() {
  test('sparita: refresh token, sessione o utente inesistenti', () {
    for (final code in [
      'refresh_token_not_found',
      'session_not_found',
      'user_not_found',
    ]) {
      expect(
        sessionCheckFor(
          sb.AuthApiException('x', statusCode: '400', code: code),
        ),
        SessionCheck.gone,
        reason: code,
      );
    }
    expect(
      sessionCheckFor(
        sb.AuthApiException(
          'Invalid Refresh Token: Refresh Token Not Found',
          statusCode: '400',
        ),
      ),
      SessionCheck.gone,
    );
    expect(
      sessionCheckFor(sb.AuthSessionMissingException()),
      SessionCheck.gone,
    );
  });

  test('non dice niente: rete, limiti, errori del server o sconosciuti', () {
    for (final e in <Object>[
      sb.AuthRetryableFetchException(),
      sb.AuthApiException(
        'Request rate limit reached',
        statusCode: '429',
        code: 'over_request_rate_limit',
      ),
      sb.AuthApiException('boom', statusCode: '500'),
      sb.AuthApiException('?', statusCode: '400', code: 'validation_failed'),
      TimeoutException('lento'),
      const SocketException('giù'),
    ]) {
      expect(sessionCheckFor(e), SessionCheck.offline, reason: '$e');
    }
  });
}
