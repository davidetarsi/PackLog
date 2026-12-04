# Casa di arrivo — piano di implementazione

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** la valigia AI conta gli oggetti delle case dell'utente lungo il viaggio. Non porta ciò che c'è già, lo mostra in "Ce l'hai già a [casa]" e permette "Portalo comunque".

**Architecture:**
- **Server.** Un passo puro nel generatore (`_shared/valigia/casa_lungo.ts`) riduce la valigia per tipo con la formula casa per casa. I "tratti" (valigia fino a prima di ogni casa) si calcolano con `valigiaDa` sullo stesso testo del modello. Un secondo passo chiude i posti coperti. `pack-trip` legge le case solo se il corpo ha `case_lungo`, e senza quel campo la risposta resta identica a oggi.
- **App.** Manda `case_lungo`, legge `gia_la` e mostra il gruppo con "Portalo comunque".

**Tech Stack:** Deno/TypeScript (Edge Functions), Python (banco), Flutter/Dart (Riverpod, freezed, easy_localization).

**Spec:** `docs/superpowers/specs/2026-12-04-casa-di-arrivo-design.md` (wip/stato-3-novembre, e2dfdfd7).

## Global Constraints

- **Senza `case_lungo`** nel corpo, la risposta di `pack-trip` e la valigia del generatore sono identiche a oggi. App e banco restano 888/888 (`valuta_con_banco.ts`, confronto delle celle).
- **Un credito per valigia**: nessuna seconda chiamata al modello. I tratti usano `valigiaDa` sullo stesso testo e sugli stessi dati di Jev.
- **Nessuna migrazione.** `gia_la` vive nel JSON `ai_packing_result`.
- **App**: solo componenti DS, stringhe it/en, tocco singolo (bottoni DS). Nessuna area toccabile fatta a mano.
- **Ambiente**:
  - Flutter tramite `source /srv/claude/workspaces/.strumenti/flutter338.sh`;
  - dopo `build_runner`, `git checkout` dei `.g.dart` cambiati solo nell'hash (`item_provider.g.dart`, `trip_provider.g.dart`);
  - deno in `/srv/claude/workspaces/.strumenti/node_modules/.bin/deno` con `DENO_DIR=/srv/claude/workspaces/.strumenti/deno-cache`.
- **Commit** con le due righe Co-Authored-By / Claude-Session. Mai force push.

## Review Focus

1. La casa da cui si fa la valigia è anche una tappa (si parte dai genitori): non va in `case_lungo` e non riduce niente. Test in Task 6.
2. Gli oggetti della casa senza scheda AI, o con sottocategoria "Other", non contano e non fanno errori. Test in Task 1.
3. Un oggetto della casa con `quantity` nulla vale 1 copia. Test in Task 1.
4. Le valigie salvate prima (JSON senza `alreadyThere`) si leggono come lista vuota. Test in Task 6.
5. La stessa casa in due tappe (genitori → montagna → genitori) conta una volta sola, dalla prima tappa. Test in Task 6 (corpo) e Task 4 (validazione).

## Rami

- **Server**: `feat/casa-di-arrivo-server`, da origin/develop, worktree `/srv/claude/workspaces/PackLog-casa`. Task 1-4.
- **Banco**: `feat/casa-di-arrivo`, da `feat/allinea-app-dicembre`, worktree `/srv/claude/workspaces/bench-dicembre`. Task 5.
- **App**: `feat/casa-di-arrivo-app`, da origin/develop, worktree `/srv/claude/workspaces/PackLog-casa-app`. Task 6-7. È compatibile col server vecchio.

---

### Task 1: passo puro sui capi (`casa_lungo.ts`)

**Files:**
- Create: `supabase/functions/_shared/valigia/casa_lungo.ts`
- Create: `supabase/functions/_shared/valigia/test/oracolo_casa_lungo.json` (casi condivisi col banco)
- Test: `supabase/functions/_shared/valigia/test/casa_lungo.test.ts`

**Interfaces — Produces:**

```ts
export interface CasaLungo { house_id: string; nome: string; dalla_tappa: number; capi: Capo[] } // capi = caricaArmadio(righe della casa)
export interface RigaGiaLa { house_id: string; nome: string; tipo: string; copie: number; item_ids_casa: string[];
  capo?: { item_id: string; quantita: number }; posto?: Record_ }
export interface Prudenza { tipo: string; copie: number }
export function tipoDiCapo(c: Capo): string | null          // "capo:<sub_fine|subCategory>" | "ess:<chiave>" | null
export function tipoDiRiga(r: Record_, perId: Map<string, Capo>): string | null
export function riduciConCase(intera: Record_, tratti: Record_[], case_: CasaLungo[], armadio: Capo[]):
  { valigia: Record_; giaLa: RigaGiaLa[]; prudenza: Prudenza[] }
```

**Regole che il codice deve applicare:**
- **Tipo.** Righe di `ideali`/`ripieghi` → `capo:` + `sub_fine` del capo di partenza (per `item_id`), altrimenti la sua `subCategory`. "Other" o nessun valore → `null`. Righe di `essenziali` → `ess:` + chiave.
- **Chiave degli essenziali.** È la famiglia per intimo, calzini e notte (radici di `FAMIGLIE` in `fabbisogni.ts`); per l'igiene è la radice stessa, per esempio `ess:spazzolin`.
- **Oggetti della casa.** Per il tipo `capo:`, `sub_fine` o sottocategoria. Per `ess:`, `radiceSempre(name)` o `RADICE_DA_SOTTOCAT[sub_fine]`, con la stessa riduzione a famiglia. Copie: `max(1, trunc(quantity))`, e 1 se `quantity` è nulla.
- **Formula per tipo t**, con le case ordinate per `dalla_tappa` (k case):
  - `tratti[j]` è la valigia da 0 a prima della casa j; `tratti[j] = null` se `dalla_tappa = 0`, che vale fabbisogno 0;
  - `need_j` = copie di t in `tratti[j]` (j < k); `need_k` = copie di t in `intera`;
  - `porta = max(0, max_j (need_j − Σ_{i<j} H_i))`, dove `H_i` sono le copie di t nella casa i.
- **Riduzione.** Si tolgono `intera_t − porta` copie, prima dai `ripieghi` e poi dagli `ideali`, dall'ultima riga alla prima. Mai dalle righe con `in_partenza`. Una riga che arriva a 0 sparisce.
- **`giaLa`.** Le copie tolte si assegnano alle case nell'ordine del percorso, fino alle copie di ciascuna. `item_ids_casa` sono gli oggetti della casa di quel tipo. `capo` è `{ item_id, quantita: copie tolte }`.
- **`prudenza`.** Per i tipi con copie nelle case dove `porta > max(0, intera_t − ΣH)`, l'eccesso tenuto per i tratti prima della casa.

- [ ] **Step 1: scrivi l'oracolo e i test.** `oracolo_casa_lungo.json` è un array di casi `{ nome, intera, tratti, case, armadio, atteso: { valigia, giaLa, prudenza } }`, con valigie minime (solo `ideali`, `ripieghi`, `essenziali`). Casi, con i valori attesi:
  - **una tappa a casa** (`dalla_tappa` 0): T-shirt 5, casa 2 → porta 3, giaLa 2. T-shirt 5, casa 6 → riga tolta, giaLa 5;
  - **Roma 2 giorni → genitori**: tratto T-shirt 2, intera 5, casa 4 → porta `max(2, 1) = 2`, prudenza `[]`;
  - **genitori → montagna**: giacca da sci 1, casa 1, tratto null → porta 0;
  - **Roma → genitori → montagna** con la giacca nel tratto: porta 1, prudenza `[{tipo: "capo:…", copie: 1}]`;
  - **`in_partenza`**: giacca con `in_partenza: true` e casa con giacca → resta, prudenza vuota;
  - **casa senza scheda** (sottocategoria "Other") → nessun effetto;
  - **casa con `quantity` null** → conta 1;
  - **spazzolino essenziale**: radice `spazzolin`, casa "Spazzolino elettrico" → tolto, giaLa `ess:spazzolin`;
  - **due case** genitori(0) → Roma → mare(2): T-shirt intera 6, tratto[0] null, tratto[1] 4, genitori 1, mare 5 → porta `max(0−0, 4−1, 6−6) = 3`.

  `casa_lungo.test.ts` legge l'oracolo e confronta `riduciConCase` con `atteso` (deep equal).
- [ ] **Step 2:** `deno test --no-check --no-lock --cached-only --allow-read supabase/functions/_shared/valigia/test/casa_lungo.test.ts` → FAIL, modulo inesistente.
- [ ] **Step 3:** implementa `casa_lungo.ts`, che non tocca nessun altro modulo.
- [ ] **Step 4:** stesso comando → PASS.
- [ ] **Step 5:** commit `feat(generatore): passo puro della casa di arrivo sui capi e sugli essenziali`.

### Task 2: tratti e generatore

**Files:**
- Modify: `supabase/functions/_shared/valigia/genera.ts` (`generaValigia`)
- Modify: `supabase/functions/_shared/valigia/casa_lungo.ts` (aggiunge `scenarioFino`)
- Test: `supabase/functions/_shared/valigia/test/genera.test.ts`

**Interfaces:**
- **Consumes:** `riduciConCase`, `CasaLungo`, `RigaGiaLa`, `Prudenza` (Task 1).
- **Produces:**
  - `scenarioFino(sc: Record_, geo: Record_, meteo: Record_, tappa: number): [Record_, Record_, Record_] | null`. Restituisce null con `tappa <= 0`. Altrimenti lo scenario con le tappe `0..tappa-1`: i giorni sommati, `legs`/`geo.per_tappa`/meteo per tappa tagliati. Con una sola tappa rimasta si usa la forma di viaggio a tappa unica che `valigiaDa` già conosce.
  - `Servizi.case?: CasaLungo[]`.
  - `Risultato.giaLa?: RigaGiaLa[]` e `Risultato.prudenza?: Prudenza[]`, presenti solo con `case`.

- [ ] **Step 1: test in `genera.test.ts`**, con il modello finto già usato nel file:
  - (a) senza `case`, il `Risultato` è deep-equal a quello di prima: confrontalo con una copia calcolata dalla stessa chiamata con `case: undefined`, e i campi `giaLa`/`prudenza` sono assenti;
  - (b) con una casa a `dalla_tappa` 0 che ha tutte le T-shirt, la valigia non ha T-shirt, `giaLa` le riporta, e `fabbisogni` e `motivi` sono calcolati sulla valigia ridotta (nessun motivo per la T-shirt tolta);
  - (c) `scenarioFino` su uno scenario a 3 tappe con `tappa` 2 dà 2 tappe e la somma dei giorni giusta; con `tappa` 0 dà null.
- [ ] **Step 2:** `deno test … genera.test.ts` → FAIL.
- [ ] **Step 3:** in `generaValigia`, se `s.case?.length`:
  - calcola i tratti con `valigiaDa(risposta.testo, …scenarioFino(...))` per ogni casa;
  - poi `riduciConCase`;
  - poi motivi, perché e fabbisogni sulla valigia ridotta.
- [ ] **Step 4:** PASS. Poi confronto col banco: `valuta_con_banco.ts` e i test esistenti di `_shared/valigia/test` sono invariati (888/888).
- [ ] **Step 5:** commit `feat(generatore): tratti prima di ogni casa, sullo stesso testo del modello`.

### Task 3: posti coperti dalle case

**Files:**
- Modify: `supabase/functions/_shared/valigia/casa_lungo.ts` (`chiudiPostiConCase`)
- Test: `supabase/functions/_shared/valigia/test/casa_lungo_posti.test.ts`

**Interfaces — Produces:** `chiudiPostiConCase(posti: Record_[], case_: CasaLungo[], tappe: string[], usate: Map<string, number>): { posti: Record_[]; giaLa: RigaGiaLa[] }`

**Regole:**
- **Chiave del posto.** È `capo:` + tipo del posto. Per le famiglie è `ess:<famiglia>`; per la famiglia `igiene`, qualunque oggetto della casa con radice d'igiene.
- **Quando si chiude.** La casa, togliendo le copie già usate da `riduciConCase` (`usate` per chiave), ne ha almeno quante il posto ne chiede. Inoltre tutte le tappe del posto (`posto.tappe`, se c'è) vengono dopo il suo `dalla_tappa`; un posto senza tappe richiede `dalla_tappa` 0.
- **Cosa resta nella risposta.** Il posto chiuso esce da `posti` ed entra in `giaLa` con `posto` intero.

- [ ] **Step 1: test**, ciascuno con il suo esito:
  - giacca da sci mancante e genitori a 0 con la giacca → posto chiuso, `giaLa.posto.id` uguale;
  - stesso caso ma con il posto in una tappa prima della casa → resta;
  - "Necessaire" (igiene) e casa con "Dentifricio" → chiuso;
  - copie insufficienti (posto 3, casa 1) → resta;
  - copie già usate da un capo → non contano due volte.
- [ ] **Step 2:** FAIL. **Step 3:** implementa. **Step 4:** PASS.
- [ ] **Step 5:** commit `feat(generatore): le voci di Cosa manca coperte da una tua casa`.

### Task 4: `pack-trip` con `case_lungo`

**Files:**
- Modify: `supabase/functions/_shared/valigia/ingresso.ts` (`validaCaseLungo`)
- Modify: `supabase/functions/pack-trip/index.ts`
- Modify: `supabase/functions/_shared/valigia/kit.ts`, solo se serve (vedi la regola sui kit sotto)
- Test: `supabase/functions/_shared/valigia/test/ingresso.test.ts`, `supabase/tests/operation-state/pack_trip_test.ts`

**Interfaces:**
- **Consumes:** Task 1-3.
- **Produces:**
  - campo di risposta `gia_la: RigaGiaLa[]`, presente solo se il corpo ha `case_lungo`;
  - una riga di log `[pack-trip] prudenza` con i tipi.

**Regole:**
- **`validaCaseLungo(x, nTappe)`.** Accetta `undefined` (→ null) o un array di al massimo `MAX_TAPPE` elementi `{ house_id: uuid, nome: stringa ≤ MAX_TESTO, dalla_tappa: intero 0..nTappe-1 }`. Gli `house_id` duplicati si fondono tenendo il `dalla_tappa` più basso. Il resto è `IngressoNonValido`.
- **Handler.**
  - Si toglie `house_id` uguale a `b.house_id`.
  - Si verificano le case con `from("houses").select("id").eq("user_id", u.id).in("id", ids)`: se ne manca una, 400 `'case_lungo' non valido`, **prima del credito**.
  - Si leggono gli oggetti delle case (`is_deleted` false, limite `MAX_CAPI` + 1 per casa; oltre il limite la casa si ignora con un log).
  - Le case vanno in `Servizi.case`. Dopo `postiApp` si applica `chiudiPostiConCase`.
- **Kit (regola mia).**
  - Un oggetto di kit aggiunto (`kit.aggiunti`) si sposta in `gia_la` solo se tutte le case sono a `dalla_tappa` 0 e le case hanno copie libere di quel tipo (dopo capi e posti). Altrimenti resta, per prudenza.
  - Così l'app adotta i kit come oggi, senza cambiare `adopted_proposal.dart`. Va annotato nel registro come Ruling.

- [ ] **Step 1: test.**
  - `ingresso.test.ts`:
    - corpo senza campo → null;
    - duplicati fusi;
    - `dalla_tappa` fuori dall'intervallo → errore;
    - più di 8 elementi → errore.
  - `pack_trip_test.ts`:
    - casa di un altro utente (la query delle case restituisce vuoto) → 400, nessuna RPC del credito;
    - senza `case_lungo` → la risposta non ha la chiave `gia_la`.
- [ ] **Step 2:** FAIL. **Step 3:** implementa. **Step 4:** PASS. Poi tutta `supabase/tests/operation-state` e `_shared/valigia/test`, e `deno check` di `pack-trip`, che deve mostrare solo l'errore di `claude.ts` già presente su develop.
- [ ] **Step 5:** commit `feat(pack-trip): case lungo il viaggio e gia_la nella risposta`. Push di `feat/casa-di-arrivo-server`.

### Task 5: banco (python)

**Files:**
- Create: `casa_lungo.py`, `test_casa_lungo.py`, `casa_lungo_casi.json` (copia identica di `oracolo_casa_lungo.json`), nel repo del banco

**Interfaces — Produces:** `riduci_con_case(intera, tratti, case, armadio) -> dict(valigia=…, gia_la=…, prudenza=…)`. Stesse regole del Task 1, nomi in snake_case.

- [ ] **Step 1:** `test_casa_lungo.py` legge `casa_lungo_casi.json` e confronta ogni caso.
- [ ] **Step 2:** `python -m pytest test_casa_lungo.py -q` → FAIL. **Step 3:** implementa. **Step 4:** PASS, e la suite del banco resta come prima (774 passati, 4 falliti già noti per `assertions_2.json`).
- [ ] **Step 5:** commit e push di `feat/casa-di-arrivo`.

### Task 6: app — modello, lettura e richiesta

**Files:**
- Modify: `lib/features/trips/model/ai_packing.dart` (classe `AiAlreadyThere`, campo `alreadyThere`)
- Modify: `lib/features/trips/services/pack_trip_service.dart` (`parsePackTripResponse`)
- Modify: `lib/features/trips/model/pack_trip_request.dart` (`packTripBody` con `case_lungo`)
- Modify: `lib/features/trips/services/ai_packing_launcher.dart` (passa viaggio e case)
- Test: `test/features/trips/services/pack_trip_service_test.dart`, `test/features/trips/model/pack_trip_request_test.dart` (o il file di test esistente di `packTripBody`)

**Interfaces — Produces:**

```dart
@freezed class AiAlreadyThere { String houseId; String houseName; String type; int copies;
  @Default([]) List<String> houseItemIds; String? itemId; AiSlot? slot; }   // itemId = capo.item_id, slot = posto
AiPackingResult.alreadyThere: @Default(<AiAlreadyThere>[]) List<AiAlreadyThere>
List<Map<String, Object>> caseLungo({required TripModel trip, required String packingHouseId, required Set<String> myHouseIds})
```

- `caseLungo`:
  - con le tappe: una voce per casa, con l'indice della prima tappa in cui compare;
  - senza tappe: la meta (`destinationHouseId`) con `dalla_tappa` 0;
  - esclusa `packingHouseId` e le case che non sono dell'utente.
- `packTripBody` riceve `caseLungo` e aggiunge `case_lungo` solo se non è vuota.

- [ ] **Step 1: test.**
  - Parsing:
    - `gia_la` con un capo e con un posto → `alreadyThere` con `itemId` / `slot`;
    - JSON salvato senza `alreadyThere` → lista vuota (Review Focus 4).
  - `caseLungo`:
    - viaggio verso i genitori → `[{house_id, nome, dalla_tappa: 0}]`;
    - si parte dai genitori → vuota (Review Focus 1);
    - genitori → montagna → genitori → una sola voce a 0 (Review Focus 5);
    - corpo senza case → nessuna chiave `case_lungo`.
- [ ] **Step 2:** FAIL. **Step 3:** implementa, poi `build_runner` e il checkout dei `.g.dart` cambiati solo nell'hash. **Step 4:** PASS.
- [ ] **Step 5:** commit `feat(app): case lungo il viaggio nella richiesta e gia_la nella valigia`.

### Task 7: app — "Ce l'hai già a [casa]" e "Portalo comunque"

**Files:**
- Create: `lib/features/trips/view/widgets/ai/already_there_section.dart`
- Modify: la pagina della valigia che mostra la proposta AI. Si trova seguendo dove compare `AiPackRows`/`kitSuggestions`: il gruppo va dopo gli oggetti in valigia.
- Modify: `lib/features/trips/providers/trip_provider.dart` (`bringAnyway(tripId, AiAlreadyThere)`)
- Modify: `lib/core/analytics/core_analytics_service.dart` (`trackAlreadyThereBringAnyway({type})`, `already_there` nel finale della valigia)
- Modify: `assets/translations/it-IT.json`, `en-US.json`, chiavi `trips.already_there.*`
- Test: un test widget nuovo `test/features/trips/view/already_there_section_test.dart` e `test/features/trips/providers/trip_provider_test.dart`

**Interfaces:**
- **Consumes:** `AiAlreadyThere`, `alreadyThere` (Task 6).
- **Produces:** `TripNotifier.bringAnyway(String tripId, AiAlreadyThere entry) → Future<void>`. Dentro `serializeEdit`:
  - con `itemId`, aggiunge le copie all'oggetto in valigia (originHouseId = casa di partenza), creando la riga se non c'è;
  - con `slot`, rimette la voce in `aiResult.slots`;
  - toglie la voce da `alreadyThere`.

**Testi:**
- it: `"Ce l'hai già a {}"`, `"Portalo comunque"`;
- en: `"Already at {}"`, `"Bring it anyway"`.

- [ ] **Step 1: test.**
  - Widget: due case → due gruppi con il nome della casa e le righe "T-shirt ×2"; il tocco su "Portalo comunque" chiama `bringAnyway` una volta, anche con un doppio tocco.
  - Notifier:
    - `bringAnyway` con `itemId` → la valigia ha le copie e `alreadyThere` non ha più la voce;
    - con `slot` → la voce torna in `slots`;
    - un solo `updateTrip`.
  - Analytics: l'evento ha il tipo.
- [ ] **Step 2:** FAIL. **Step 3:** implementa con componenti DS (gruppo e righe come "Dal tuo armadio", `DsTextButton`). **Step 4:** PASS.
- [ ] **Step 5:** commit `feat(app): Ce l'hai già a [casa] con Portalo comunque`.
- [ ] **Step 6:** suite completa, `flutter analyze` e scenari di screenshot se il gruppo compare in uno scenario esistente. Push di `feat/casa-di-arrivo-app`.

### Fine

- [ ] Revisione finale indipendente su server, banco e app (un revisore, modello più capace).
- [ ] Correzioni con test che fallisce prima.
- [ ] Link PR precompilati, poi l'ordine per Davide: deploy di `pack-trip` (DEV, prova, PROD), poi la build. Aggiornare handoff e memoria.
