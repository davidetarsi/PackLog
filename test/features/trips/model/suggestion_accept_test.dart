import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/trips/model/ai_packing.dart';
import 'package:pack_log/features/trips/model/suggestion_accept.dart';
import 'package:pack_log/features/trips/model/trip_model.dart';

final _now = DateTime(2026, 12, 2, 10);

AiSlot _slot(
  String id, {
  String name = 'Calzini',
  int copies = 1,
  int? remaining,
  bool toBuy = false,
  bool removed = false,
}) => AiSlot(
  id: id,
  type: name,
  category: ItemCategory.vestiti,
  level: AiSlotLevel.useful,
  name: name,
  copies: copies,
  remaining: remaining ?? copies,
  addLabel: 'Aggiungi $name',
  toBuy: toBuy,
  removed: removed,
);

TripModel _trip(List<AiSlot> slots, {List<TripItem> items = const []}) =>
    TripModel(
      id: 't1',
      name: 'Lisbona',
      items: items,
      aiResult: AiPackingResult(
        generatedAt: DateTime(2026, 12, 1),
        houseId: 'casa-1',
        slots: slots,
      ),
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );

TripItem _item(String id, int quantity, {bool checked = false}) => TripItem(
  id: id,
  name: 'Calzini',
  category: ItemCategory.vestiti,
  quantity: quantity,
  originHouseId: 'casa-1',
  isChecked: checked,
);

void main() {
  test('acceptableSlots esclude tolte, riempite e da comprare', () {
    final trip = _trip([
      _slot('aperta'),
      _slot('tolta', removed: true),
      _slot('riempita', remaining: 0),
      _slot('da-comprare', toBuy: true),
    ]);

    expect(acceptableSlots(trip.aiResult!).map((s) => s.id), ['aperta']);
  });

  test('suggestedItemFor usa le copie rimaste', () {
    final item = suggestedItemFor(
      _slot('s1', copies: 5, remaining: 3),
      id: 'i1',
      houseId: 'casa-1',
      now: _now,
    );

    expect(item.id, 'i1');
    expect(item.quantity, 3);
    expect(item.name, 'Calzini');
    expect(item.category, ItemCategory.vestiti);
    expect(item.houseId, 'casa-1');
    expect(item.spaceId, isNull);
    expect(item.aiMetadata, isNull);
  });

  test('withAcceptedSuggestions mette in valigia e chiude la voce', () {
    final trip = _trip([_slot('s1', copies: 5, remaining: 3)]);

    final after = withAcceptedSuggestions(trip, {
      's1': _item('i1', 3),
    }, now: _now);

    final slot = after.aiResult!.slots!.single;
    expect(slot.remaining, 0);
    expect(slot.addedItems, {'i1': 3});
    expect(slot.suggestedItemIds, ['i1']);
    expect(after.items.single.id, 'i1');
    expect(after.items.single.quantity, 3);
    expect(after.updatedAt, _now);
  });

  test('withAcceptedSuggestions tiene la spunta di una proposta già presa', () {
    final trip = _trip([_slot('s1', copies: 2).copyWith(checked: true)]);

    final after = withAcceptedSuggestions(trip, {
      's1': _item('i1', 2),
    }, now: _now);

    expect(after.items.single.isChecked, isTrue);
  });

  test('withAcceptedSuggestions somma a un oggetto già in valigia', () {
    final trip = _trip(
      [_slot('s1', copies: 3)],
      items: [_item('i1', 2, checked: true)],
    );

    final after = withAcceptedSuggestions(trip, {
      's1': _item('i1', 3),
    }, now: _now);

    expect(after.items.single.quantity, 5);
    expect(after.items.single.isChecked, isFalse);
  });

  test('isSuggestedItem vale per gli id segnati in una voce', () {
    final trip = _trip([
      _slot('s1').copyWith(suggestedItemIds: ['i1']),
      _slot('s2'),
    ]);

    expect(isSuggestedItem(trip.aiResult, 'i1'), isTrue);
    expect(isSuggestedItem(trip.aiResult, 'i2'), isFalse);
    expect(isSuggestedItem(null, 'i1'), isFalse);
  });

  test('withRenamedItem cambia il nome in valigia e toglie il segno', () {
    final trip = _trip(
      [
        _slot(
          's1',
          remaining: 0,
        ).copyWith(addedItems: {'i1': 2}, suggestedItemIds: ['i1']),
      ],
      items: [_item('i1', 2), _item('i2', 1)],
    );

    final after = withRenamedItem(trip, 'i1', 'Calzini neri', now: _now);

    expect(after.items.map((i) => i.name), ['Calzini neri', 'Calzini']);
    expect(after.aiResult!.slots!.single.suggestedItemIds, isEmpty);
    expect(after.aiResult!.slots!.single.addedItems, {'i1': 2});
    expect(after.updatedAt, _now);
  });

  group('withSwappedItem', () {
    TripItem other(String id) => TripItem(
      id: id,
      name: id,
      category: ItemCategory.vestiti,
      quantity: 1,
      originHouseId: 'casa-1',
    );

    TripModel swapTrip({int generic = 1}) => _trip(
      [
        _slot(
          's1',
          copies: generic,
          remaining: 0,
        ).copyWith(addedItems: {'g1': generic}, suggestedItemIds: ['g1']),
      ],
      items: [other('a'), _item('g1', generic, checked: true), other('b')],
    );

    TripItem kway(int available) => TripItem(
      id: 'w1',
      name: 'K-Way blu',
      category: ItemCategory.vestiti,
      quantity: available,
      originHouseId: 'casa-1',
    );

    test('withSwappedItem tiene posto e copie della voce', () {
      final after = withSwappedItem(
        swapTrip(),
        genericId: 'g1',
        replacement: kway(4),
        now: _now,
      );

      expect(after.items.map((i) => i.id), ['a', 'w1', 'b']);
      expect(after.items[1].quantity, 1);
      expect(after.items[1].isChecked, isFalse);
      final slot = after.aiResult!.slots!.single;
      expect(slot.addedItems, {'w1': 1});
      expect(slot.suggestedItemIds, isEmpty);
      expect(slot.remaining, 0);
      expect(after.updatedAt, _now);
    });

    test('withSwapUndone rimette il generico e tiene il resto', () {
      final before = swapTrip();
      final swapped = withSwappedItem(
        before,
        genericId: 'g1',
        replacement: kway(4),
        now: _now,
      );
      final meanwhile = swapped.copyWith(items: [...swapped.items, other('c')]);

      final after = withSwapUndone(
        meanwhile,
        before: before,
        genericId: 'g1',
        replacementId: 'w1',
        now: _now,
      );

      expect(after.items.map((i) => i.id), ['a', 'g1', 'b', 'c']);
      expect(after.items[1].isChecked, isTrue);
      final slot = after.aiResult!.slots!.single;
      expect(slot.addedItems, {'g1': 1});
      expect(slot.suggestedItemIds, ['g1']);
      expect(after.updatedAt, _now);
    });

    test('withSwappedItem non dà più pezzi di quanti ne hai', () {
      final after = withSwappedItem(
        swapTrip(generic: 3),
        genericId: 'g1',
        replacement: kway(2),
        now: _now,
      );

      expect(after.items[1].quantity, 2);
      expect(after.aiResult!.slots!.single.addedItems, {'w1': 2});
      expect(after.aiResult!.slots!.single.remaining, 0);
    });
  });

  test('withAcceptedSuggestions ignora le voci che non conosce', () {
    final trip = _trip([_slot('s1')]);

    final after = withAcceptedSuggestions(trip, {
      'sconosciuta': _item('i1', 1),
    }, now: _now);

    expect(after.items, isEmpty);
    expect(after.aiResult!.slots!.single.remaining, 1);
  });
}
