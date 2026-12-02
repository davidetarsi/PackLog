# Valigia da zero: "Aggiungi tutti", foglio della voce, personalizzazione — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** chi parte senza niente salvato ha una valigia usabile in due tocchi ("Aggiungi tutti"), può accettare o scrivere una voce alla volta da un foglio più lineare, e personalizza dopo dalla valigia.

**Architecture:** i suggeriti accettati diventano oggetti veri nella casa della valigia (`aiResult.houseId`) e entrano nel viaggio con un'unica scrittura; la voce ricorda quali oggetti sono nati da un suggerimento in un campo nuovo `AiSlot.suggestedItemIds` (JSON del risultato, niente migrazioni). La trasformazione del viaggio è una funzione pura testata a parte; il notifier la salva; un mixin del dettaglio viaggio fa dialog, creazione nella casa, rollback e avvisi.

**Tech Stack:** Flutter 3.38 (`source /srv/claude/workspaces/.strumenti/flutter338.sh`), Riverpod, freezed, easy_localization, Drift.

**Spec:** `/srv/claude/workspaces/PackLog-proposte/docs/superpowers/specs/2026-12-02-valigia-aggiungi-tutti-design.md` · prototipo approvato https://claude.ai/artifact/XaoWHWreXNDh8KkcdAxFEw (variante B)

## Global Constraints

- Lavoro in `/srv/claude/workspaces/PackLog-aggiungi`. Tre PR impilate: PR 1 su `feat/valigia-aggiungi-tutti` (Task 1-3), PR 2 su `feat/valigia-foglio-voce` creato dalla fine di PR 1 (Task 4), PR 3 su `feat/valigia-personalizza` creato dalla fine di PR 2 (Task 5-6). Base di PR 1: `develop` dopo `fix/indietro-revisione`.
- Solo componenti DS (`lib/shared/widgets/ds_*.dart`), token del tema, stringhe in `assets/translations/it-IT.json` **e** `en-US.json`. Widget piccoli a una responsabilità. Skill `ui-design-system`.
- Testi dei bottoni: un verbo, su una riga. Niente arancio nel foglio della voce: i due bottoni in fondo sono `DsButtonVariant.neutral` (il DS non ha una variante tonale; non se ne aggiunge una).
- Il Rapid Fire non si tocca (`rapid_fire_input.dart`): bordo grigio, arancio solo sulla freccia.
- Nessuna migrazione, nessun cambio a Edge Functions, prompt, crediti.
- Dopo ogni `freezed` cambiato: `dart run build_runner build --delete-conflicting-outputs`, poi `git checkout lib/features/items/providers/item_provider.g.dart`.
- Suite completa verde prima di ogni commit: `flutter test -r failures-only > /tmp/claude-1001/-srv-claude-workspaces-PackLog/a389a2f8-d273-43c6-b669-b6e7c79291e2/scratchpad/suite.txt`. I test che toccano due volte lo stesso bottone DS fanno `await tester.pump(AppMotion.tapCooldown)` in mezzo (TapGuard).
- Commit con i trailer della sessione; niente push forzati.

## Review Focus

1. Voce già riempita a metà (Calzini ×5, 2 già messi): "Aggiungi tutti" e "Accetta il suggerimento" creano l'oggetto con quantità = `remaining` (3), non `copies`. → test in Task 1.
2. Creazione nella casa che fallisce a metà (il 3° `addItem` lancia): gli oggetti già creati si cancellano, il viaggio non cambia, avviso `errors.save_error`. → test in Task 3.
3. Voce cambiata fra il dialog e la scrittura (tolta o riempita da un altro foglio): la si salta e per lei non si crea niente; si legge il viaggio dentro `serializeEdit`. → test in Task 3.
4. Pagina "Cosa manca" aperta da link diretto (`?slot=`), senza pagina sotto: dopo "Aggiungi tutti" non si chiude l'app, si va al dettaglio sopra i Viaggi (`openTripOverTrips`). → test in Task 3.
5. Generico presente anche in un altro viaggio (viaggio duplicato): sostituendolo resta nella casa e l'avviso "Hai tolto … dalla casa" non compare. → test in Task 6.

---

## PR 1 — "Aggiungi tutti" (`feat/valigia-aggiungi-tutti`)

### Task 1: campo `suggestedItemIds` e trasformazione pura

**Files:**
- Modify: `lib/features/trips/model/ai_packing.dart` (classe `AiSlot`, dopo `removed`)
- Create: `lib/features/trips/model/suggestion_accept.dart`
- Test: `test/features/trips/model/suggestion_accept_test.dart`, `test/features/trips/model/ai_packing_test.dart`

**Interfaces:**
- Produces:
  - `AiSlot.suggestedItemIds`: `@Default(<String>[]) List<String>` — id degli oggetti nati da un suggerimento.
  - `List<AiSlot> acceptableSlots(AiPackingResult result)` — le voci con `isSuggested` (aperte, non tolte, non da comprare), nell'ordine del risultato.
  - `ItemModel suggestedItemFor(AiSlot slot, {required String id, required String houseId, required DateTime now})` — `name: slot.name`, `category: slot.category`, `quantity: slot.remaining`, `spaceId: null`, `aiMetadata: null` (la scheda la chiede `addItem` come per il Rapid Fire; costo trascurabile, tetto 150 nomi/giorno).
  - `TripModel withAcceptedSuggestions(TripModel trip, Map<String, TripItem> itemsBySlotId, {required DateTime now})` — per ogni voce: l'oggetto entra in `items` (stesso id già presente: quantità sommate, `isChecked: false`, come `fillAiSlot`), `remaining = max(0, remaining - qty)`, `addedItems[id] += qty`, `suggestedItemIds` + id; `updatedAt: now`. Voci sconosciute nella mappa: ignorate.

- [ ] **Step 1: test che falliscono** in `suggestion_accept_test.dart`:
  - `acceptableSlots esclude tolte, riempite e da comprare` → su 4 voci (aperta, `removed`, `remaining: 0`, `toBuy`) torna solo l'aperta.
  - `suggestedItemFor usa le copie rimaste` → voce `copies: 5, remaining: 3` → `quantity == 3`, `name`/`category` della voce, `houseId` passato.
  - `withAcceptedSuggestions mette in valigia e chiude la voce` → `remaining == 0`, `addedItems == {'i1': 3}`, `suggestedItemIds == ['i1']`, `items` contiene `i1` ×3.
  - `withAcceptedSuggestions somma a un oggetto già in valigia` → `i1` ×2 già presente e spuntato + 3 → ×5, `isChecked == false`.
  - in `ai_packing_test.dart`: `suggestedItemIds sopravvive al JSON e manca nei payload vecchi` → round-trip uguale; `fromJson` senza la chiave → `[]`.
- [ ] **Step 2:** `flutter test test/features/trips/model/suggestion_accept_test.dart test/features/trips/model/ai_packing_test.dart` → FAIL (simboli mancanti).
- [ ] **Step 3:** campo in `AiSlot` + build_runner; funzioni in `suggestion_accept.dart`.
- [ ] **Step 4:** stessi test → PASS; suite completa verde.
- [ ] **Step 5:** commit `feat(trips): la voce ricorda gli oggetti nati da un suggerimento`.

### Task 2: scrittura nel notifier ed eventi

**Files:**
- Modify: `lib/features/trips/providers/trip_provider.dart` (accanto a `fillAiSlot`)
- Modify: `lib/core/analytics/core_analytics_service.dart` (accanto a `trackSlotFilled`)
- Test: `test/features/trips/providers/trip_provider_test.dart`, `test/core/analytics/core_analytics_service_test.dart`

**Interfaces:**
- Consumes: `withAcceptedSuggestions` (Task 1).
- Produces:
  - `Future<void> TripNotifier.acceptAiSlots(String tripId, Map<String, TripItem> itemsBySlotId, {required bool all})` — una sola `_repo.updateTrip`; pubblica lo stato dopo il salvataggio (come `fillAiSlot`, niente ottimistico); poi `requestSync`, `_recordEditsInBackground`, `_emitSuitcaseEvents`. Eventi dopo il salvataggio: con `all` → `trackSuggestionsAddedAll(slots: n, copies: somma)`; senza → `trackSuggestionAccepted(level: voce.level.name, copies: qty)` (mappa di una voce). Viaggio/risultato/voci assenti: nessuna scrittura.
  - `void trackSuggestionsAddedAll({required int slots, required int copies})` → evento `suggestions_added_all`.
  - `void trackSuggestionAccepted({required String level, required int copies})` → evento `suggestion_accepted`.

- [ ] **Step 1: test che falliscono:**
  - `acceptAiSlots salva una volta e chiude le voci` → `verify(repo.updateTrip(any)).called(1)`; nello stato le voci hanno `remaining == 0`.
  - `acceptAiSlots con all registra suggestions_added_all` → `trackSuggestionsAddedAll(slots: 2, copies: 6)`.
  - `acceptAiSlots senza all registra suggestion_accepted` → `trackSuggestionAccepted(level: 'important', copies: 1)`.
  - `acceptAiSlots che non salva non cambia lo stato e non registra` → repo lancia; stato invariato; nessun evento; l'errore sale.
  - analytics: i due eventi con le proprietà esatte, sul modello dei test di `slot_filled`.
- [ ] **Step 2:** i test → FAIL.
- [ ] **Step 3:** implementare.
- [ ] **Step 4:** PASS; suite verde.
- [ ] **Step 5:** commit `feat(trips): accettare i suggerimenti in una scrittura sola`.

### Task 3: CTA "Aggiungi tutti" e accettazione dal dettaglio

**Files:**
- Create: `lib/features/trips/view/widgets/slots/slot_accept.dart` — `mixin TripSlotAccept on TripSlotEdits`
- Modify: `lib/features/trips/view/trip_detail_screen.dart` (mixin nello state, `SlotActions(addAll: …)`, `bottomContent` della pagina Cosa manca, oggi `null` per `showNeeds && hasSlots`)
- Modify: `lib/features/trips/view/widgets/slots/slot_actions.dart` (campo `addAll`)
- Modify: `lib/shared/helpers/snack_bar_helper.dart` (`showInfoOn`)
- Modify: `assets/translations/it-IT.json`, `en-US.json` (blocco `trips.slots`)
- Create: `.maestro/05_valigia_aggiungi_tutti.yaml`
- Test: `test/features/trips/view/trip_detail_add_all_test.dart`

**Interfaces:**
- Consumes: `acceptableSlots`, `suggestedItemFor` (Task 1); `acceptAiSlots` (Task 2); `openTripOverTrips(GoRouter, String)` (`app_router.dart`).
- Produces (usati da Task 4):
  - `Future<void> addAllSuggestions()` — dialog → crea → scrive → torna al dettaglio con avviso.
  - `Future<bool> acceptSuggestion(AiSlot slot)` — crea l'oggetto per una voce e la chiude; `true` se salvato. Avviso `trips.slots.accepted`. Se la voce era da comprare registra anche `trackSlotBought`.
  - `SlotActions.addAll: VoidCallback`.
  - `static void AppSnackBar.showInfoOn(ScaffoldMessengerState messenger, String message)` — come `showErrorOn`, stile di `showInfo`.
- Algoritmo comune (privato, `_accept(List<String> slotIds, {required bool all})`), tutto dentro `notifier.serializeEdit(tripId, …)`: rilegge il viaggio; tiene solo le voci ancora in `acceptableSlots`; per ognuna `suggestedItemFor` (id `Uuid().v4()`) e `itemNotifierProvider(houseId).notifier.addItem`, uno alla volta; poi `acceptAiSlots`. Se qualcosa lancia: `deleteItem` per ogni oggetto creato (errori della pulizia ignorati), `AppSnackBar.showErrorOn(messenger, 'errors.save_error'.tr())`. Casa della valigia assente: come `openSlot`, avviso `trips.slots.no_house`.
- CTA: `DsButton(key: Key('needs_add_all'), label: 'trips.slots.add_all'.tr(args: ['$n']), icon: Icons.add, expand: true)` con `n = acceptableSlots(...).length`, solo se `n > 0`.
- Dialog: `DialogHelpers.showConfirmation(title: 'trips.slots.add_all_title'.plural(n), message: 'trips.slots.add_all_body'.tr(), confirmLabel: 'trips.slots.add_all_confirm'.tr())`.
- Dopo il salvataggio: messenger catturato prima; `context.canPop() ? context.pop() : openTripOverTrips(GoRouter.of(context), '/trips/$tripId')`; `AppSnackBar.showInfoOn(messenger, 'trips.slots.added_all'.plural(n))` con `n` = voci davvero accettate.

Stringhe (it / en):

| chiave `trips.slots.` | it | en |
|---|---|---|
| `add_all` | `Aggiungi tutti ({})` | `Add all ({})` |
| `add_all_title` | one `Aggiungi {} oggetto suggerito da PackLog?` · other `Aggiungi {} oggetti suggeriti da PackLog?` | one `Add {} item suggested by PackLog?` · other `Add {} items suggested by PackLog?` |
| `add_all_body` | `Li salviamo nella tua casa e in questa valigia. Potrai sostituirli con le tue cose quando vuoi.` | `We'll save them in your home and in this suitcase. You can swap them for your own things anytime.` |
| `add_all_confirm` | `Aggiungi` | `Add` |
| `added_all` | one `{} oggetto aggiunto alla tua casa e alla valigia` · other `{} oggetti aggiunti alla tua casa e alla valigia` | one `{} item added to your home and suitcase` · other `{} items added to your home and suitcase` |
| `accepted` | `In valigia e nella tua casa: {}` | `In your suitcase and your home: {}` |

- [ ] **Step 1: test di widget che falliscono** (`trip_detail_add_all_test.dart`, setup come `trip_detail_slots_test.dart`, viaggio con 2 importanti + 3 utili aperti, 1 da comprare):
  - `la CTA conta le voci proposte, non quelle da comprare` → `find.text('Aggiungi tutti (5)')`.
  - `Annulla nel dialog non cambia niente` → nessun `addItem`, nessun `updateTrip`.
  - `Aggiungi crea gli oggetti nella casa e torna al dettaglio` → `addItem` ×5 con i nomi delle voci; pagina sotto visibile; avviso `5 oggetti aggiunti alla tua casa e alla valigia`.
  - `senza voci proposte la CTA non c'è`.
  - Review Focus 2: `se un oggetto non si crea, quelli creati si tolgono` → 3° `addItem` lancia → `deleteItem` per i primi 2; `updateTrip` mai chiamato; avviso di errore.
  - Review Focus 3: `una voce tolta mentre il dialog è aperto si salta` → `removed: true` nello stato prima della conferma → `addItem` ×4.
  - Review Focus 4: `aperta da link diretto torna al viaggio sopra i Viaggi` → avvio su `/trips/t1/needs?slot=s1` con router di test (rotte `/trips`, `/trips/:id`, `/trips/:id/needs`); dopo Aggiungi c'è il dettaglio; `handlePopRoute` → Viaggi.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** implementare mixin, CTA, stringhe, `showInfoOn`.
- [ ] **Step 4:** PASS; suite verde.
- [ ] **Step 5:** scrivere `.maestro/05_valigia_aggiungi_tutti.yaml` sul modello di `02_valigia_ai_background.yaml`: utente nuovo → valigia AI → "Cosa manca a questo viaggio" → `Aggiungi tutti` → `Aggiungi` → la lista ha le caselle. Non si esegue qui: lo lancia Davide sulla build dev.
- [ ] **Step 6:** commit `feat(trips): Aggiungi tutti in fondo a Cosa manca`. Push del ramo; link PR verso `develop` a Davide.

## PR 2 — Foglio della voce (`feat/valigia-foglio-voce`, da PR 1)

### Task 4: un campo, un aiuto, due bottoni in fondo

**Files:**
- Modify: `lib/features/trips/view/widgets/slots/slot_fill_sheet.dart`
- Modify: `lib/features/trips/view/widgets/slots/slot_fill_flow.dart` (`openSlot` passa `onAccept`)
- Modify: `lib/features/trips/view/widgets/slots/important_slot_cards.dart:122` (etichetta)
- Modify: traduzioni it/en
- Test: `test/features/trips/view/widgets/slots/slot_fill_sheet_test.dart`, `test/features/trips/view/trip_detail_slot_fill_test.dart`, `test/features/trips/view/widgets/slots/important_slot_cards_test.dart`, `test/features/trips/view/trip_detail_slots_test.dart`

**Interfaces:**
- Consumes: `acceptSuggestion(AiSlot) → Future<bool>` (Task 3).
- Produces: `showSlotFillSheet(..., required Future<bool> Function() onAccept)`; `SlotFillSheet.onAccept`.

Il foglio diventa (spec §2, prototipo B):
- `child`: testo `trips.slots.fill_hint` (`bodyMedium`, `onSurfaceVariant`) → `RapidFireInput(autofocus: false, …)` come oggi → avviso `duplicate_name` come oggi → se il testo del campo (nome dopo `parseCopies`) ha almeno 2 caratteri e ci sono oggetti disponibili che corrispondono (`matchesSearch`, stessa logica di `_availableItems`): titolo `trips.slots.from_wardrobe` e righe nome + `×disponibili` + `DsTextButton('trips.slots.add')` senza icona, che fa il `linkInventory` di oggi → `added_title` e righe scritte come oggi.
- Sparisce: `DsSearchField`, `_searchOpen`, `_searchController`, `slot_open_inventory_search`, i testi `open_hint`, `new_item_title`, `new_item_hint`, `search_inventory`, `search_suitability`, `items_found`, `no_inventory_match`, `all_copies_packed` (oggi usati solo qui: toglierli da it/en). Sparisce anche "Da comprare" da `actions` della testata.
- `footer` non completato: `Column` a tutta larghezza, padding `spacingMd`, spazio `spacingSm`:
  - `DsButton(key: Key('slot_sheet_accept'), variant: neutral, icon: Icons.auto_awesome, label: 'trips.slots.accept'.tr(), expand: true)` → `onAccept()`; se `true` chiude il foglio. Disattivo mentre `_saving`.
  - `DsButton(key: Key('slot_sheet_to_buy'), variant: neutral, label: 'trips.slots.mark_to_buy'.tr(), expand: true)`, solo se `!slot.toBuy` → `_toBuy` di oggi.
- `footer` completato: "Chiudi" come oggi.
- Card importante: `'trips.slots.to_buy'` → `'trips.slots.mark_to_buy'` (il titolo della sezione "Da comprare" resta `to_buy`).

| chiave `trips.slots.` | it | en |
|---|---|---|
| `fill_hint` | `Hai già qualcosa di simile? Scrivilo qui: lo salviamo nella tua casa e in questo viaggio.` | `Got something similar? Type it here: we'll save it in your home and in this trip.` |
| `from_wardrobe` | `Dal tuo armadio` | `From your wardrobe` |
| `accept` | `Accetta il suggerimento` | `Accept the suggestion` |
| `mark_to_buy` | `Segna da comprare` | `Mark to buy` |

- [ ] **Step 1: test che falliscono** (`slot_fill_sheet_test.dart`):
  - `il foglio si apre senza tastiera` → il `TextField` del Rapid Fire non ha il fuoco dopo `pumpAndSettle`.
  - `scrivendo compaiono gli oggetti dell'armadio` → casa con `Calzini neri ×6`, si scrive `calz` → `Dal tuo armadio` e `Calzini neri`; nessun campo di ricerca separato (`find.byKey(Key('slot_inventory_search'))` → nothing).
  - `Accetta il suggerimento chiama onAccept e chiude` → `onAccept` chiamato una volta, foglio chiuso.
  - `onAccept che fallisce lascia il foglio aperto`.
  - `Segna da comprare non c'è per una voce già da comprare`.
  - `i bottoni in fondo sono neutri` → `DsButton.variant == DsButtonVariant.neutral` per entrambi.
  - card: `la card importante dice Segna da comprare`.
  - Aggiornare i test esistenti che usano `slot_open_inventory_search`/`slot_inventory_search` o i testi tolti: ora si scrive nel Rapid Fire (`trip_detail_slot_fill_test.dart`, `trip_detail_slots_test.dart`, `important_slot_cards_test.dart`).
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** implementare.
- [ ] **Step 4:** PASS; suite verde; `grep -rn "trips.slots.\(open_hint\|new_item_title\|new_item_hint\|search_inventory\|search_suitability\|items_found\|no_inventory_match\|all_copies_packed\)" lib` → vuoto.
- [ ] **Step 5:** commit `feat(trips): foglio della voce con un campo e due azioni in fondo`. Push; link PR (base `feat/valigia-aggiungi-tutti` finché PR 1 non è unita).

## PR 3 — Personalizzare dalla valigia (`feat/valigia-personalizza`, da PR 2)

### Task 5: rinominare un oggetto nato da un suggerimento

**Files:**
- Modify: `lib/features/trips/view/widgets/ai/ai_pack_item_sheet.dart`
- Create: `lib/features/trips/view/widgets/ai/suggested_item_name.dart` — blocco "Suggerito da PackLog" + campo nome
- Modify: `lib/features/trips/view/trip_detail_screen.dart` (`_openTripItem`, oggi a riga ~251)
- Modify: traduzioni it/en
- Test: `test/features/trips/view/widgets/ai/ai_pack_item_sheet_test.dart`, `test/features/trips/view/trip_detail_personalize_test.dart` (nuovo)

**Interfaces:**
- Consumes: `AiSlot.suggestedItemIds` (Task 1).
- Produces:
  - `showAiPackItemSheet(..., bool suggested = false, Future<void> Function(String name)? onRename)`.
  - `bool isSuggestedItem(AiPackingResult? result, String itemId)` in `suggestion_accept.dart` — una voce ha l'id in `suggestedItemIds`.
- Nel foglio, solo con `suggested`: etichetta con `Icons.auto_awesome` e `trips.slots.suggested_badge`; `DsFieldLabel('trips.slots.rename_label')` + `DsField` col nome attuale e, accanto, `DsIconButton(Icons.check)` attivo se il nome pulito non è vuoto ed è diverso; invio o check → `onRename(nome)` e chiude il foglio; sotto `trips.slots.rename_hint` (`bodySmall`, `onSurfaceVariant`).
- `onRename` nel dettaglio: dentro `runSuitcaseMutation`: `itemNotifierProvider(houseId).notifier.updateItem(item.copyWith(name: nome))`; poi `_changeTrip` che cambia il nome della `TripItem` e toglie l'id da `suggestedItemIds` di ogni voce. Errore → `errors.save_error`.

| chiave `trips.slots.` | it | en |
|---|---|---|
| `suggested_badge` | `Suggerito da PackLog` | `Suggested by PackLog` |
| `rename_label` | `Nome` | `Name` |
| `rename_hint` | `Resta lo stesso oggetto, nella tua casa e in valigia.` | `Same item, in your home and your suitcase.` |

- [ ] **Step 1: test che falliscono:**
  - foglio: `il nome si cambia solo per un suggerito` → con `suggested: false` nessun `DsField`.
  - foglio: `check spento con nome vuoto o uguale`.
  - dettaglio: `rinominare cambia casa e valigia e toglie il segno` → `updateItem` con il nome nuovo; nel viaggio la riga ha il nome nuovo; `suggestedItemIds` non contiene più l'id.
- [ ] **Step 2:** FAIL. **Step 3:** implementare. **Step 4:** PASS; suite verde.
- [ ] **Step 5:** commit `feat(trips): il nome di un suggerito si cambia dalla valigia`.

### Task 6: "Scegli dal tuo armadio" con Annulla

**Files:**
- Create: `lib/features/trips/view/widgets/ai/wardrobe_swap_list.dart` — espandibile "Scegli dal tuo armadio" e righe "Usa questo"
- Modify: `lib/features/trips/view/widgets/ai/ai_pack_item_sheet.dart`, `lib/features/trips/view/trip_detail_screen.dart`, `lib/features/trips/model/suggestion_accept.dart`
- Modify: traduzioni it/en
- Test: `test/features/trips/model/suggestion_accept_test.dart`, `test/features/trips/view/trip_detail_personalize_test.dart`

**Interfaces:**
- Consumes: `isSuggestedItem` (Task 5).
- Produces:
  - `TripModel withSwappedItem(TripModel trip, {required String genericId, required TripItem replacement, required DateTime now})` — nel viaggio la riga del generico diventa `replacement` (stessa posizione, `quantity = min(disponibili del sostituto, quantità del generico)`, `isChecked: false`); nelle voci `addedItems` passa da `genericId` al nuovo id con la stessa quantità e `genericId` esce da `suggestedItemIds`; `remaining` non cambia (come "Togli dalla valigia" oggi). Decisione mia, da segnalare.
  - `showAiPackItemSheet(..., List<ItemModel> swapOptions = const [], Future<void> Function(ItemModel item)? onSwap)`.
- Opzioni: oggetti della casa con la stessa `category`, non già nel viaggio, diversi dal generico. Senza opzioni l'espandibile non c'è.
- `onSwap` nel dettaglio, in `runSuitcaseMutation`: fotografia del viaggio; `_changeTrip(withSwappedItem…)`; se nessun altro viaggio ha `genericId` fra gli `items` → `deleteItem(genericId, houseId)` e `AppSnackBar.showUndo('trips.slots.swapped_removed'.tr(args: [nome del generico]))`, Annulla = `restoreItem` + `_changeTrip` alla fotografia; altrimenti nessun avviso. Se `deleteItem` lancia il generico resta nella casa, senza avviso (decisione mia).

| chiave `trips.slots.` | it | en |
|---|---|---|
| `choose_wardrobe` | `Scegli dal tuo armadio` | `Choose from your wardrobe` |
| `use_this` | `Usa questo` | `Use this` |
| `swapped_removed` | `Hai tolto {} dalla casa` | `You removed {} from your home` |

(`Hai tolto … dalla casa` invece di "… tolta dalla casa": vale per ogni genere e numero.)

- [ ] **Step 1: test che falliscono:**
  - modello: `withSwappedItem tiene posto e copie della voce` → riga nella stessa posizione; `addedItems == {'w1': 1}`; `suggestedItemIds` vuoto; `remaining` uguale.
  - modello: `withSwappedItem non dà più pezzi di quanti ne hai` → generico ×3, sostituto con 2 → ×2.
  - dettaglio: `scegliere K-Way blu toglie il generico dalla casa con Annulla` → `deleteItem('g1', …)`; avviso `Hai tolto Giacca impermeabile dalla casa`; Annulla → `restoreItem` e viaggio come prima.
  - dettaglio, Review Focus 5: `generico in un altro viaggio: resta nella casa` → nessun `deleteItem`, nessun avviso.
  - foglio: `l'armadio mostra solo la stessa categoria` → con un `Caricatore USB-C` (elettronica) e un `K-Way blu` (vestiti) per un generico di vestiti, solo `K-Way blu`.
- [ ] **Step 2:** FAIL. **Step 3:** implementare. **Step 4:** PASS; suite verde.
- [ ] **Step 5:** commit `feat(trips): sostituire un suggerito con un oggetto dell'armadio`. Push; link PR (base `feat/valigia-foglio-voce` finché PR 2 non è unita).
