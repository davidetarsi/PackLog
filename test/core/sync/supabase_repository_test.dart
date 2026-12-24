import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pack_log/core/sync/supabase_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('le righe dei kit si risolvono sul conflitto della coppia', () {
    // Il server ha UNIQUE (kit_id, item_id) anche per le righe cancellate:
    // l'upsert deve aggiornare quella riga, non fallire con 23505.
    expect(SupabaseRepository.kitItemsConflictTarget, 'kit_id,item_id');
  });

  group('SupabaseRepository.paginatedFetch', () {
    test('stops when a page returns fewer rows than pageSize', () async {
      final pageCalls = <(int, int)>[];

      Future<List<Map<String, dynamic>>> fetchPage(int from, int to) async {
        pageCalls.add((from, to));
        // Simulate 5 total rows with pageSize=2 → pages: [0..1], [2..3], [4..4].
        const total = 5;
        if (from >= total) return const [];
        final last = (to >= total - 1) ? total - 1 : to;
        return [
          for (var i = from; i <= last; i++) {'id': '$i'},
        ];
      }

      final result = await SupabaseRepository.paginatedFetch(
        fetchPage: fetchPage,
        pageSize: 2,
      );

      expect(result, hasLength(5));
      expect(result.map((r) => r['id']), equals(['0', '1', '2', '3', '4']));
      // Page calls: (0,1) → 2 rows (full), (2,3) → 2 rows (full),
      // (4,5) → 1 row (short, stop).
      expect(pageCalls, equals([(0, 1), (2, 3), (4, 5)]));
    });

    test('returns empty list when the first page is empty', () async {
      Future<List<Map<String, dynamic>>> fetchPage(int from, int to) async {
        return const [];
      }

      final result = await SupabaseRepository.paginatedFetch(
        fetchPage: fetchPage,
        pageSize: 1000,
      );

      expect(result, isEmpty);
    });

    test(
      'handles dataset exactly divisible by pageSize without infinite loop',
      () async {
        final pageCalls = <(int, int)>[];

        Future<List<Map<String, dynamic>>> fetchPage(int from, int to) async {
          pageCalls.add((from, to));
          // 4 total rows, pageSize=2 → exactly 2 full pages, then 1 empty.
          const total = 4;
          if (from >= total) return const [];
          final last = (to >= total - 1) ? total - 1 : to;
          return [
            for (var i = from; i <= last; i++) {'id': '$i'},
          ];
        }

        final result = await SupabaseRepository.paginatedFetch(
          fetchPage: fetchPage,
          pageSize: 2,
        );

        expect(result, hasLength(4));
        expect(pageCalls, equals([(0, 1), (2, 3), (4, 5)]));
      },
    );
  });

  group('SupabaseRepository.fetchAll*: ordine stabile tra le pagine', () {
    // Senza ORDER BY Postgres può restituire le righe in un ordine diverso
    // a ogni richiesta: con `.range()` una riga può saltare. Ogni fetchAll
    // deve quindi chiedere `order=id.asc` insieme all'intervallo.
    late List<Uri> requests;
    late SupabaseRepository repository;

    setUp(() {
      requests = [];
      final client = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      repository = SupabaseRepository(client);
    });

    final fetchers =
        <
          String,
          Future<List<Map<String, dynamic>>> Function(SupabaseRepository)
        >{
          'houses': (r) => r.fetchAllHousesByUserId('u1'),
          'items': (r) => r.fetchAllItemsByUserId('u1'),
          'spaces': (r) => r.fetchAllSpacesByUserId('u1'),
          'kits': (r) => r.fetchAllKitsByUserId('u1'),
          'kit_items': (r) => r.fetchAllKitItemsByUserId('u1'),
          'luggages': (r) => r.fetchAllLuggagesByUserId('u1'),
          'trips': (r) => r.fetchAllTripsByUserId('u1'),
        };

    for (final entry in fetchers.entries) {
      test('${entry.key} ordina per id', () async {
        await entry.value(repository);

        expect(requests, hasLength(1));
        final url = requests.single;
        expect(url.path, endsWith('/rest/v1/${entry.key}'));
        expect(url.queryParameters['user_id'], 'eq.u1');
        expect(url.queryParameters['order'], startsWith('id.asc'));
      });
    }
  });
}
