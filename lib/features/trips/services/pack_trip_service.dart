import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/config/app_config.dart';
import '../../items/model/item_model.dart';
import '../model/ai_packing.dart';

part 'pack_trip_service.g.dart';

/// La funzione ha risposto 429: il tetto di crediti AI dell'utente è finito.
class PackTripCreditsException implements Exception {
  const PackTripCreditsException();
}

/// 422 "Wardrobe is empty": nell'armadio della casa non c'è nessun capo.
class PackTripEmptyWardrobeException implements Exception {
  const PackTripEmptyWardrobeException();
}

/// 422 "Wardrobe too large": l'armadio supera il massimo di capi.
class PackTripWardrobeTooLargeException implements Exception {
  const PackTripWardrobeTooLargeException();
}

/// Valigia non arrivata: sessione, errore della funzione o risposta
/// illeggibile (la mancanza di rete è la sottoclasse [PackTripNetworkException]).
class PackTripException implements Exception {
  const PackTripException(this.message);

  final String message;

  @override
  String toString() => 'PackTripException: $message';
}

/// Nessuna risposta dal server: l'utente è offline (o la rete è caduta).
/// Non è un errore da segnalare al monitoraggio.
class PackTripNetworkException extends PackTripException {
  const PackTripNetworkException(super.message);
}

/// 409: la stessa valigia (stesso operation id) è ancora in preparazione su
/// un altro tentativo. Per l'utente è come la rete: si riprova.
class PackTripBusyException extends PackTripNetworkException {
  const PackTripBusyException() : super('ancora in preparazione');
}

/// L'operation id non si può più usare: 410, valigia già fatta ma risultato
/// non più sul server (24 ore), o 422, id già usato per un'altra richiesta.
/// Il prossimo tentativo va con un id nuovo.
class PackTripStaleOperationException extends PackTripException {
  const PackTripStaleOperationException() : super('operation id non valido');
}

/// La funzione ha risposto 200 ma il corpo non è una valigia leggibile: il
/// credito è stato scalato, quindi non va detto che non lo è stato.
class PackTripInvalidResponseException extends PackTripException {
  const PackTripInvalidResponseException(super.message);
}

/// Dopo questo tempo senza risposta la chiamata a `pack-trip` è persa: si
/// tratta come un errore di rete.
const kPackTripTimeout = Duration(seconds: 90);

/// La valigia AI dalla funzione `pack-trip`.
class PackTripService {
  PackTripService({
    http.Client Function()? client,
    String? Function()? token,
    Duration timeout = kPackTripTimeout,
  }) : _newClient = client ?? http.Client.new,
       _token = token ?? _sessionToken,
       _timeout = timeout;

  final http.Client Function() _newClient;
  final String? Function() _token;
  final Duration _timeout;

  _PackTripAttempt? _attempt;

  static String? _sessionToken() =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  /// Genera la valigia di [body] per la casa [houseId]. Solleva le eccezioni
  /// `PackTrip*`: quelle di credito e armadio hanno un tipo proprio, il resto
  /// è [PackTripException]. Annullata con [cancel], solleva
  /// `PackTripException('annullata')`.
  ///
  /// [operationId]: lo stesso su ogni tentativo della stessa valigia. Il
  /// server non scala un secondo credito e, se la valigia era già fatta, la
  /// restituisce.
  Future<AiPackingResult> generate(
    Map<String, dynamic> body, {
    required String houseId,
    String? operationId,
  }) async {
    // La funzione conta le chiamate per utente: serve il JWT della sessione.
    final jwt = _token();
    if (jwt == null) throw const PackTripException('nessuna sessione');

    final client = _newClient();
    final attempt = _PackTripAttempt(client);
    _attempt = attempt;

    final http.Response response;
    try {
      response = await client
          .post(
            Uri.parse('${AppConfig.supabaseUrl}/functions/v1/pack-trip'),
            headers: {
              'Authorization': 'Bearer $jwt',
              'apikey': AppConfig.supabaseAnonKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              ...body,
              if (operationId != null) 'operation_id': operationId,
            }),
          )
          .timeout(_timeout);
    } catch (e) {
      if (attempt.cancelled) throw const PackTripException('annullata');
      if (e is SocketException ||
          e is http.ClientException ||
          e is TimeoutException) {
        throw PackTripNetworkException('rete: $e');
      }
      throw PackTripException('richiesta fallita: $e');
    } finally {
      if (identical(_attempt, attempt)) _attempt = null;
      client.close();
    }
    if (attempt.cancelled) throw const PackTripException('annullata');

    if (response.statusCode == 429) throw const PackTripCreditsException();
    if (response.statusCode == 409) throw const PackTripBusyException();
    if (response.statusCode == 410) {
      throw const PackTripStaleOperationException();
    }
    if (response.statusCode == 422) {
      final messaggio = _messaggioErrore(response.body);
      if (messaggio.contains('Operation id reused')) {
        throw const PackTripStaleOperationException();
      }
      if (messaggio.contains('Wardrobe is empty')) {
        throw const PackTripEmptyWardrobeException();
      }
      if (messaggio.contains('Wardrobe too large')) {
        throw const PackTripWardrobeTooLargeException();
      }
    }
    if (response.statusCode != 200) {
      debugPrint(
        '[PackTripService] HTTP ${response.statusCode}: ${response.body}',
      );
      throw PackTripException('HTTP ${response.statusCode}');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (e) {
      throw PackTripInvalidResponseException('risposta non valida: $e');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const PackTripInvalidResponseException(
        'risposta non valida: non è un oggetto',
      );
    }
    return parsePackTripResponse(
      decoded,
      houseId: houseId,
      now: DateTime.now(),
    );
  }

  /// Annulla la generazione in corso, se c'è.
  void cancel() {
    final attempt = _attempt;
    _attempt = null;
    attempt?.cancel();
  }

  /// Il campo `error` del corpo d'errore, o stringa vuota.
  static String _messaggioErrore(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } catch (_) {
      // Corpo non JSON: nessun messaggio riconoscibile.
    }
    return '';
  }
}

/// Una generazione in corso: il suo client, e se è stata annullata.
class _PackTripAttempt {
  _PackTripAttempt(this.client);

  final http.Client client;
  bool cancelled = false;

  void cancel() {
    cancelled = true;
    client.close();
  }
}

/// Traduce la risposta di `pack-trip` (chiavi italiane, snake_case) nel
/// modello [AiPackingResult], campo per campo. Un avviso con livello
/// sconosciuto si scarta, come un posto con livello o categoria sconosciuti; un array opzionale mancante vale come lista vuota;
/// una struttura illeggibile solleva [PackTripException].
AiPackingResult parsePackTripResponse(
  Map<String, dynamic> json, {
  required String houseId,
  required DateTime now,
}) {
  try {
    final proposal = [
      for (final raw in _lista(json['capi']))
        _capo(raw as Map<String, dynamic>),
    ];
    final warnings = [
      for (final raw in _lista(json['avvisi']))
        if (_livello((raw as Map<String, dynamic>)['livello']) != null)
          _avviso(raw),
    ];
    final reasons = [
      for (final raw in _lista(json['perche']))
        _punto(raw as Map<String, dynamic>),
    ];
    // `posti` assente (funzione vecchia) = nessun posto, non lista vuota.
    final rawSlots = json['posti'];
    final slots = rawSlots == null
        ? null
        : [
            for (final raw in _lista(rawSlots))
              if (_postoNoto(raw as Map<String, dynamic>)) _posto(raw),
          ];
    final notes = [
      for (final raw in _lista(json['informazioni']))
        _informazione(raw as Map<String, dynamic>),
    ];
    // `kit` c'è solo se il corpo aveva i kit: assente = campi vuoti.
    final kit = json['kit'] as Map<String, dynamic>?;
    final kitAdded = [
      for (final raw in _lista(kit?['aggiunti']))
        _kitAggiunto(raw as Map<String, dynamic>),
    ];
    final kitSuggestions = [
      for (final raw in _lista(kit?['suggeriti']))
        _kitSuggerito(raw as Map<String, dynamic>),
    ];
    final alreadyThere = [
      for (final raw in _lista(json['gia_la']))
        _giaLa(raw as Map<String, dynamic>),
    ];
    return AiPackingResult(
      generatedAt: now,
      houseId: houseId,
      proposal: proposal,
      warnings: warnings,
      reasons: reasons,
      slots: slots,
      notes: notes,
      kitAdded: kitAdded,
      kitSuggestions: kitSuggestions,
      generatorVersion: json['versione_generatore'] as String?,
      alreadyThere: alreadyThere,
    );
  } on PackTripException {
    rethrow;
  } catch (e) {
    throw PackTripInvalidResponseException('risposta non valida: $e');
  }
}

/// Un array opzionale: assente o null vale come vuoto.
List<dynamic> _lista(Object? raw) => raw == null ? const [] : raw as List;

List<String> _stringhe(Object? raw) =>
    _lista(raw).map((value) => value as String).toList();

AiPackedItem _capo(Map<String, dynamic> json) {
  final motivo = json['motivo'] as Map<String, dynamic>;
  return AiPackedItem(
    itemId: json['item_id'] as String,
    quantity: (json['quantita'] as num).toInt(),
    inDeparture: json['in_partenza'] as bool? ?? false,
    reason: AiReason(
      code: motivo['codice'] as String,
      label: motivo['etichetta'] as String,
      sentence: motivo['frase'] as String,
    ),
  );
}

AiWarningLevel? _livello(Object? raw) => switch (raw) {
  'importante' => AiWarningLevel.important,
  'utile' => AiWarningLevel.useful,
  _ => null,
};

AiWarning _avviso(Map<String, dynamic> json) => AiWarning(
  id: json['id'] as String,
  code: json['codice'] as String,
  level: _livello(json['livello'])!,
  title: json['titolo'] as String,
  why: json['perche'] as String,
  search: json['cerca'] as String?,
);

ItemCategory? _categoriaPosto(Object? raw) => switch (raw) {
  'vestiti' => ItemCategory.vestiti,
  'toiletries' => ItemCategory.toiletries,
  _ => null,
};

bool _postoNoto(Map<String, dynamic> json) =>
    _livello(json['livello']) != null &&
    _categoriaPosto(json['categoria']) != null;

AiSlot _posto(Map<String, dynamic> json) {
  final copie = (json['copie'] as num).toInt();
  return AiSlot(
    id: json['id'] as String,
    type: json['tipo'] as String,
    category: _categoriaPosto(json['categoria'])!,
    level: switch (_livello(json['livello'])!) {
      AiWarningLevel.important => AiSlotLevel.important,
      AiWarningLevel.useful => AiSlotLevel.useful,
    },
    name: json['nome'] as String,
    copies: copie,
    remaining: copie,
    reason: json['motivo'] as String?,
    addLabel: json['aggiungi'] as String,
    boughtLabel: json['comprato'] as String?,
  );
}

AiKitAdded _kitAggiunto(Map<String, dynamic> json) => AiKitAdded(
  kitId: json['kit_id'] as String,
  itemId: json['item_id'] as String,
  copies: (json['copie'] as num).toInt(),
);

AiKitSuggestion _kitSuggerito(Map<String, dynamic> json) => AiKitSuggestion(
  kitId: json['kit_id'] as String,
  taken: (json['presi'] as num).toInt(),
  total: (json['totale'] as num).toInt(),
  missing: [
    for (final raw in _lista(json['mancanti']))
      KitItemRef(
        itemId: (raw as Map<String, dynamic>)['item_id'] as String,
        copies: (raw['copie'] as num).toInt(),
      ),
  ],
);

/// Una riga di `gia_la`: una voce di "Cosa manca" con livello o categoria
/// sconosciuti si legge senza la voce (resta il nome della casa e il tipo).
AiAlreadyThere _giaLa(Map<String, dynamic> json) {
  final capo = json['capo'] as Map<String, dynamic>?;
  final posto = json['posto'] as Map<String, dynamic>?;
  return AiAlreadyThere(
    houseId: json['house_id'] as String,
    houseName: json['nome'] as String,
    type: json['tipo'] as String,
    copies: (json['copie'] as num).toInt(),
    houseItemIds: _stringhe(json['item_ids_casa']),
    itemId: capo?['item_id'] as String?,
    slot: posto != null && _postoNoto(posto) ? _posto(posto) : null,
  );
}

AiTripNote _informazione(Map<String, dynamic> json) => AiTripNote(
  code: json['codice'] as String,
  title: json['titolo'] as String,
  why: json['perche'] as String,
);

AiReasonPoint _punto(Map<String, dynamic> json) => AiReasonPoint(
  code: json['codice'] as String,
  title: json['titolo'] as String,
  sentences: _stringhe(json['frasi']),
  items: _stringhe(json['capi']),
);

@riverpod
PackTripService packTripService(Ref ref) => PackTripService();
