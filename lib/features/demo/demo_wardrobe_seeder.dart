import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../shared/config/app_config.dart';
import '../ai_input/helpers/ai_item_category.dart';
import '../houses/model/house_model.dart';
import '../houses/repositories/house_repository.dart';
import '../items/model/item_model.dart';
import 'demo_wardrobe.dart';

part 'demo_wardrobe_seeder.g.dart';

/// Esegue una scrittura locale dentro la barriera della sessione di sync
/// (`SyncOrchestrator.commitLocalWrite`): se l'account cambia nel frattempo,
/// lancia e la scrittura non avviene.
typedef SeedCommit = Future<void> Function(Future<void> Function() write);

/// Crea gli armadi di prova ([kDemoWardrobes]) nell'account di chi entra
/// nella build del test chiuso: una casa per armadio, con tutti i capi.
///
/// Solo per un account senza case (le case di chi reinstalla arrivano col
/// pull) e una volta sola per utente su questo telefono. Va chiamato dopo il
/// primo pull riuscito, altrimenti un account con dati sul server
/// sembrerebbe vuoto.
class DemoWardrobeSeeder {
  DemoWardrobeSeeder({
    required HouseRepository houses,
    required Future<String> Function(String asset) loadAsset,
    Future<SharedPreferences>? prefs,
    DateTime Function()? now,
  }) : _houses = houses,
       _loadAsset = loadAsset,
       _prefs = prefs,
       _now = now ?? DateTime.now;

  final HouseRepository _houses;
  final Future<String> Function(String asset) _loadAsset;
  final Future<SharedPreferences>? _prefs;
  final DateTime Function() _now;
  final _uuid = const Uuid();

  /// La creazione in corso per utente: una seconda chiamata la riusa.
  final Map<String, Future<bool>> _running = {};

  static String seededKey(String userId) => 'demo_wardrobe_seeded_$userId';

  /// True se ha creato gli armadi. Ogni casa passa da [commit] (senza: la
  /// scrittura diretta). Un errore di scrittura sale al chiamante e lascia la
  /// chiave libera.
  Future<bool> seedIfNeeded(String userId, {SeedCommit? commit}) =>
      _running[userId] ??= _seed(userId, commit ?? _direct).whenComplete(() {
        // Il corpo non restituisce niente: `remove` darebbe la Future stessa
        // e `whenComplete` resterebbe ad aspettarla per sempre.
        _running.remove(userId);
      });

  static Future<void> _direct(Future<void> Function() write) => write();

  Future<bool> _seed(String userId, SeedCommit commit) async {
    final prefs = await (_prefs ?? SharedPreferences.getInstance());
    final key = seededKey(userId);
    if (prefs.getBool(key) ?? false) return false;
    if ((await _houses.getAllHouses()).isNotEmpty) {
      await prefs.setBool(key, true);
      return false;
    }

    for (final (index, wardrobe) in kDemoWardrobes.indexed) {
      final now = _now();
      final house = HouseModel(
        id: _uuid.v4(),
        name: wardrobe.name,
        isPrimary: index == 0,
        createdAt: now,
        updatedAt: now,
      );
      final items = [
        for (final item in parseDemoWardrobe(await _loadAsset(wardrobe.asset)))
          ItemModel(
            id: _uuid.v4(),
            houseId: house.id,
            name: item.name,
            category: aiItemCategory(_categoryOf(item.aiMetadata)),
            quantity: item.quantity,
            aiMetadata: item.aiMetadata,
            createdAt: now,
            updatedAt: now,
          ),
      ];
      await commit(() => _houses.createHouseWithItems(house, items));
    }
    await prefs.setBool(key, true);
    return true;
  }

  static String _categoryOf(String aiMetadata) {
    final meta = jsonDecode(aiMetadata);
    return meta is Map && meta['category'] is String
        ? meta['category'] as String
        : '';
  }
}

@Riverpod(keepAlive: true)
DemoWardrobeSeeder demoWardrobeSeeder(Ref ref) => DemoWardrobeSeeder(
  houses: ref.read(houseRepositoryProvider),
  loadAsset: rootBundle.loadString,
);

/// Acceso solo nella build del test chiuso (`--dart-define=DEMO_WARDROBE=true`).
@Riverpod(keepAlive: true)
bool demoWardrobeEnabled(Ref ref) => AppConfig.demoWardrobe;
