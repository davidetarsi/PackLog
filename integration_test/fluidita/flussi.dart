import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pack_log/core/catalog/catalog_choices.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/items/repositories/item_repository.dart';
import 'package:pack_log/features/items/widgets/rapid_fire_input.dart';
import 'package:pack_log/features/kits/repositories/kit_repository.dart';
import 'package:pack_log/features/kits/view/kit_detail_screen.dart';
import 'package:pack_log/features/kits/view/kit_editor_screen.dart';
import 'package:pack_log/features/kits/view/widgets/kit_chip_card.dart';
import 'package:pack_log/features/trips/model/ai_packing.dart';
import 'package:pack_log/features/trips/services/pack_trip_service.dart';
import 'package:pack_log/features/trips/view/ai_packing_wait_screen.dart';
import 'package:pack_log/features/trips/view/trip_detail_screen.dart';
import 'package:pack_log/features/trips/view/widgets/slots/slot_fill_sheet.dart';
import 'package:pack_log/features/trips/view/widgets/slots/slots_section.dart';
import 'package:pack_log/shared/widgets/ds_button.dart';
import 'package:pack_log/shared/widgets/ds_choice_pill.dart';

import '../../test/screenshots/support/seed.dart';
import 'app_di_prova.dart';

/// Come si misura il tratto di un flusso: sul telefono
/// `binding.traceAction(azione, reportKey: chiave)`, nel test di widget lo si
/// esegue e basta.
typedef Misura =
    Future<void> Function(String chiave, Future<void> Function() azione);

/// Un flusso della prova di fluidità: i dati di partenza, i servizi finti e
/// il percorso (fatto di tocchi e scorrimenti veri), con dentro il tratto
/// misurato.
class FlussoFluidita {
  const FlussoFluidita({
    required this.chiave,
    required this.nome,
    required this.dati,
    required this.percorso,
    this.overrides = _nessuno,
  });

  /// Il `reportKey` della timeline: anche il nome dei file dei risultati.
  final String chiave;
  final String nome;
  final Future<void> Function(ProviderContainer c) dati;
  final List<Override> Function() overrides;
  final Future<void> Function(AppDiProva app, Misura misura) percorso;

  static List<Override> _nessuno() => const [];
}

const kChiaveFoglioPosti = 'foglio_posti';
const kChiaveKit = 'kit';
const kChiaveAttesaValigia = 'attesa_valigia_ai';

/// I tre flussi, nell'ordine in cui girano.
final flussiFluidita = <FlussoFluidita>[
  FlussoFluidita(
    chiave: kChiaveFoglioPosti,
    nome: 'Foglio dei posti: Cosa manca, scorrimento e scelta dall\'armadio',
    dati: (c) async {
      await seed(c, SeedLevel.full);
      await seedValigiaPosti(c);
    },
    percorso: _foglioPosti,
  ),
  FlussoFluidita(
    chiave: kChiaveKit,
    nome: 'Kit: dettaglio, editor, pillole, aggiunta di un oggetto e Salva',
    dati: _datiKit,
    percorso: _kit,
  ),
  FlussoFluidita(
    chiave: kChiaveAttesaValigia,
    nome: 'Valigia AI: attesa fino alla valigia pronta (risposta finta)',
    dati: (c) async {
      await seed(c, SeedLevel.full);
      // Una valigia a posti già fatta: il menu del viaggio offre "Rigenera".
      await seedRigenera(c, kSavedTripId);
    },
    overrides: () => [
      packTripServiceProvider.overrideWith((ref) => PackTripFinto()),
    ],
    percorso: _attesaValigia,
  ),
];

// ── 1. Foglio dei posti ─────────────────────────────────────────────────────

/// Il viaggio di Seoul ha la valigia a posti: da "Cosa manca" si apre la
/// pagina dei posti, la si scorre, si apre il foglio di Magliette, si cerca
/// nell'armadio e si sceglie la T-shirt bianca.
Future<void> _foglioPosti(AppDiProva app, Misura misura) async {
  await app.go('/trips');
  await app.push('/trips/$kSeoulTripId');
  final cosaManca = find.byKey(const Key('pack_row_missing'));
  await app.mostra(cosaManca);

  final magliette = find.byKey(const Key('slot_row_slot-magliette'));
  final foglio = find.byType(SlotFillSheet);
  final input = find.byKey(const ValueKey('slot_sheet_input_slot-magliette'));

  await misura(kChiaveFoglioPosti, () async {
    await app.tap(cosaManca);
    expect(find.byType(SlotsSection), findsOneWidget);

    // Giù fino ai proposti, poi Magliette.
    await app.scorri(find.byType(ListView), const Offset(0, -900));
    await app.mostraETocca(magliette);
    expect(input, findsOneWidget);

    // Il Rapid Fire cerca anche nell'armadio.
    await app.enterText(
      find.descendant(of: input, matching: find.byType(EditableText)),
      'T-shirt',
    );
    expect(find.text('trips.slots.from_wardrobe'.tr()), findsOneWidget);
    // Su uno schermo basso la riga dell'armadio può stare sotto la piega.
    await app.mostraETocca(
      find.descendant(of: foglio, matching: find.text('trips.slots.add'.tr())),
    );
    expect(
      find.descendant(
        of: foglio,
        matching: find.text('trips.slots.added_title'.tr()),
      ),
      findsOneWidget,
    );

    // Chiude il foglio e torna in cima alla pagina.
    await app.tap(find.byKey(const Key('sheet_close')));
    expect(foglio, findsNothing);
    await app.scorri(find.byType(ListView), const Offset(0, 900));
  });

  expect(find.byType(SlotsSection), findsOneWidget);
}

// ── 2. Kit ──────────────────────────────────────────────────────────────────

const _kitItemIds = ['kit-cuscino', 'kit-mascherina', 'kit-tappi'];

/// Casa Milano completa più il "Kit aereo" con tre oggetti, come lo scenario
/// "casa-kit" degli screenshot.
Future<void> _datiKit(ProviderContainer c) async {
  await seed(c, SeedLevel.full);
  final names = ['Cuscino', 'Mascherina', 'Tappi per le orecchie'];
  await c.read(itemRepositoryProvider).insertMultipleItems([
    for (var i = 0; i < names.length; i++)
      ItemModel(
        id: _kitItemIds[i],
        houseId: kHomeId,
        name: names[i],
        category: ItemCategory.varie,
        quantity: 1,
        createdAt: DateTime(2026, 11, 9),
        updatedAt: DateTime(2026, 11, 9),
      ),
  ]);
  final kits = c.read(kitRepositoryProvider);
  final kit = await kits.createKit(
    houseId: kHomeId,
    name: 'Kit aereo',
    transports: ['plane'],
  );
  await kits.addItems(kit.id, {for (final id in _kitItemIds) id: 1});
}

/// Dalla casa: il kit, il suo editor nel foglio, tutte le pillole, una
/// pillola in più, "Calzini" dall'armadio, Salva e ritorno alla casa.
Future<void> _kit(AppDiProva app, Misura misura) async {
  await app.go('/');
  await app.push('/houses/$kHomeId');
  final card = find.byType(KitChipCard);
  await app.mostra(card);

  await misura(kChiaveKit, () async {
    await app.tap(card);
    expect(find.byType(KitDetailScreen), findsOneWidget);

    await app.tap(find.byKey(const Key('kit_edit')));
    expect(find.byType(KitEditorScreen), findsOneWidget);

    await app.mostraETocca(find.byKey(const Key('kit_uses_more')));
    final citta = find.widgetWithText(
      DsChoicePill,
      etichettaDi('activity', 'city'),
    );
    await app.mostraETocca(citta);
    expect(app.tester.widget<DsChoicePill>(citta).selected, isTrue);

    await app.enterText(
      find.descendant(
        of: find.byType(RapidFireInput),
        matching: find.byType(EditableText),
      ),
      'Calz',
    );
    await app.mostraETocca(find.byKey(const Key('kit_match_item-4')));
    final calzini = find.byKey(const Key('kit_item_row_item-4'));
    await app.mostra(calzini);
    expect(calzini, findsOneWidget);

    await app.tap(find.byKey(const Key('kit_save')));
    expect(find.byType(KitEditorScreen), findsNothing);
    expect(
      find.descendant(
        of: find.byType(KitDetailScreen),
        matching: find.text('Calzini'),
      ),
      findsOneWidget,
    );

    await app.tap(find.byType(BackButton));
    expect(find.byType(KitDetailScreen), findsNothing);
  });

  expect(card, findsOneWidget);
}

// ── 3. Attesa della valigia AI ──────────────────────────────────────────────

/// `pack-trip` senza rete: la valigia arriva dopo [ritardo], sempre uguale,
/// così le esecuzioni si confrontano. Tre capi di casa Milano in valigia e
/// tre posti da riempire.
class PackTripFinto extends PackTripService {
  PackTripFinto({this.ritardo = const Duration(seconds: 8)});

  final Duration ritardo;

  @override
  Future<AiPackingResult> generate(
    Map<String, dynamic> body, {
    required String houseId,
    // Lo chiede l'operation ID dell'app (feat/operazioni-ai-app); qui non serve.
    String? operationId,
  }) async {
    await Future<void>.delayed(ritardo);
    AiSlot slot(String type, String name, AiSlotLevel level, int copies) =>
        AiSlot(
          id: 'slot-$type',
          type: type,
          category: ItemCategory.vestiti,
          level: level,
          name: name,
          copies: copies,
          remaining: copies,
          addLabel: 'Aggiungi il tuo',
        );
    AiPackedItem packed(String itemId, int quantity, String sentence) =>
        AiPackedItem(
          itemId: itemId,
          quantity: quantity,
          reason: AiReason(code: 'clima', label: 'Clima', sentence: sentence),
        );
    return AiPackingResult(
      generatedAt: DateTime.now(),
      houseId: houseId,
      proposal: [
        packed('item-1', 1, 'Per la sera in città.'),
        packed('item-6', 1, 'Per la cerimonia.'),
        packed('item-7', 1, 'Igiene di ogni giorno.'),
      ],
      slots: [
        slot('scarpe_eleganti', 'Scarpe eleganti', AiSlotLevel.important, 1),
        slot('magliette', 'Magliette', AiSlotLevel.useful, 3),
        slot('calzini', 'Calzini', AiSlotLevel.useful, 3),
      ],
      reasons: const [
        AiReasonPoint(
          code: 'cerimonia',
          title: 'Il matrimonio',
          sentences: ['Un abito per la cerimonia e scarpe adatte.'],
        ),
      ],
    );
  }
}

/// Dal viaggio "Matrimonio Giulia": Rigenera, il foglio con una pillola per
/// gruppo, poi la misura da "Prepara la valigia" fino alla valigia pronta.
Future<void> _attesaValigia(AppDiProva app, Misura misura) async {
  await app.go('/trips');
  await app.push('/trips/$kSavedTripId');
  await app.tap(find.byKey(const Key('trip_detail_menu')));
  await app.tap(find.text('trips.pack.ai.regenerate'.tr()));
  // La valigia ha già capi: l'app chiede se sostituirli.
  await app.tap(find.text('trips.pack.ai.replace_confirm'.tr()));
  await app.mostraETocca(find.text(etichettaDi('activity', 'city')));
  await app.mostraETocca(find.text(etichettaDi('stay', 'hotel')));
  final prepara = find.descendant(
    of: find.byType(DsButton),
    matching: find.text('trips.ai.prepare'.tr()),
  );
  await app.mostra(prepara);

  await misura(kChiaveAttesaValigia, () async {
    await app.tap(prepara, frames: 4);
    expect(find.byType(AiPackingWaitScreen), findsOneWidget);
    await app.aspetta(
      () => find.byType(AiPackingWaitScreen).evaluate().isEmpty,
      cosa: 'la valigia finta arriva e l\'attesa si chiude',
    );
    // Il volo della card e la valigia aperta in revisione.
    await app.settle();
  });

  final dettaglio = app.tester.widget<TripDetailScreen>(
    find.byType(TripDetailScreen),
  );
  expect(dettaglio.tripId, kSavedTripId);
  expect(dettaglio.firstReview, isTrue);
  expect(find.text('trips.pack.done'.tr()), findsOneWidget);
}
