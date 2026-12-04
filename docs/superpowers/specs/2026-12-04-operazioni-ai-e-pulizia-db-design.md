# Operation ID per le chiamate AI e pulizia del database

4 dicembre 2026. Parte dalla spec Codex `2026-11-10-backend-operation-state.md`.

## Perché

Oggi un nuovo tentativo dopo una risposta persa (timeout, rete caduta, app che riprova) consuma un secondo credito. Il rimborso non è idempotente: ripetuto, toglie un uso del mese dopo o restituisce due volte un regalo. Con l'operation ID, un'azione dell'utente costa al massimo un credito, qualunque cosa succeda alla rete.

Davide ha chiesto anche di semplificare il database, visto che si fa già una migrazione.

## Decisioni di Davide (3 dicembre)

- Si parte da `pack-trip` (valigia AI) e `item-metadata` con la foto. **La cancellazione dell'account si fa dopo**, con un protocollo suo.
- Il risultato salvato per i nuovi tentativi resta **24 ore**. La ricevuta resta per sempre, senza il contenuto.
- La ricevuta sta in una tabella nuova, solo server.
- I contatori d'uso restano in `usage_counters` e non vanno in `users`. Ci va anche il geocoding.
- `openai-proxy` è dismessa: le colonne `gpt_usage_*` si possono togliere.

## Come funziona

**App.** Ogni azione dell'utente nasce con un `operation_id` (uuid) e lo manda nel corpo della richiesta.
- *Riprova* dopo un errore riusa lo stesso ID.
- Un'azione nuova usa un ID nuovo: "Prepara", "Rigenera", una foto nuova.
- Nella valigia l'ID vive nel lavoro in corso (`AiPackingRun`). Nello scan vive nell'analisi in corso, uno per foto.
- Non serve salvarlo sul telefono: chiudere l'app perde già il lavoro (decisione dell'8 novembre).

**Server.** La tabella `public.ai_operations` ha una riga per `(user_id, operation_id)`:
- `kind`: `pack_trip` o `item_photo`;
- `request_hash`: sha256 della richiesta in forma canonica, senza l'ID e senza immagine o token in chiaro;
- `status`: `running`, `succeeded` o `failed`;
- `attempt`: il numero del tentativo, usato come gettone per scrivere l'esito;
- `lease_until`;
- `credit`: il credito tenuto in quel momento (fonte, finestra del mese o regalo), oppure null;
- `refunds`;
- `result` e `result_expires_at`;
- le date.

RLS è attiva e non c'è nessuna policy: la tabella la toccano solo le funzioni.

**Tre funzioni SQL.** Sono `SECURITY DEFINER` e le chiama solo il service role. Ognuna lavora in una transazione con la riga bloccata.

`ai_operation_begin(user, id, kind, hash, now, lease_seconds)` → `{state, attempt?, result?}`:

| Situazione | Esito |
|---|---|
| ID nuovo | riga `running` e credito consumato **nella stessa transazione** → `started` |
| ID nuovo, crediti finiti | nessuna riga → `no_credit` |
| stesso ID, altra richiesta o altro `kind` | `conflict` |
| `succeeded` con il risultato ancora salvato | `done` con il risultato, senza consumare |
| `succeeded` con il risultato scaduto | `expired`: l'ID non si riapre |
| `running` con lease valido | `busy` |
| `running` con lease scaduto | il tentativo passa al numero successivo e tiene il credito già preso → `started` |
| `failed`, già rimborsato | nuovo tentativo con un credito nuovo → `started`; senza crediti → `no_credit` |

`ai_operation_finish(user, id, attempt, result, now)`:
- scrive solo se il tentativo è ancora quello in corso;
- tiene il risultato 24 ore;
- restituisce false se un altro tentativo ha preso il posto.

`ai_operation_fail(user, id, attempt, now)`:
- rimborsa il credito tenuto, una volta sola;
- se il tentativo non è quello in corso non fa niente.

**Rimborso del mese.** Si toglie un uso solo se la finestra del contatore è ancora quella del consumo, salvata in `credit`. Se il mese è ricominciato non si tocca niente, invece di togliere un uso del mese nuovo. Vale anche per le app vecchie, che passano da `consume_ai_credit`/`refund_ai_credit`: anche quelle si correggono.

**Manutenzione.** Un cron ogni 15 minuti:
- cancella i risultati più vecchi di 24 ore;
- rimborsa le operazioni ferme in `running` da oltre 10 minuti dopo la fine del lease, cioè un worker morto senza che l'app abbia riprovato.

**Edge Functions.**
- Con `operation_id` nel corpo si passa da `begin`. Le risposte:
  - `done` → 200 con il risultato salvato;
  - `busy` → si riprova `begin` ogni 2 secondi fino a 60 per la valigia e 25 per la foto, sotto i timeout dell'app (90 e 60 secondi), poi 409 "Operation in progress";
  - `conflict` → 422: un 409 farebbe riprovare l'app con lo stesso ID all'infinito;
  - `expired` → 410;
  - `no_credit` → 429.
- Il lease dura 420 secondi, più dei 400 secondi massimi di una Edge Function sui piani a pagamento.
- `ai_operation_finish` si riprova fino a tre volte: una ricevuta rimasta in corso verrebbe rimborsata dalla manutenzione, e il risultato sarebbe gratis.
- Senza ID tutto resta come oggi: le app vecchie continuano a funzionare.
- In `pack-trip` anche la lettura dei profili Jev passa dentro la parte protetta: se fallisce, il credito torna. Oggi non torna, e il test di Codex che lo documenta è rosso.

**Messaggi nell'app.**
- 409 di attesa: è come la rete, "riprova", senza Sentry.
- 410 e 422 con lo stesso ID usato per un'altra richiesta: al prossimo *Riprova* l'ID è nuovo, nella valigia e nello scan.

## Pulizia del database (migrazione separata)

Ho letto le migrazioni del repo, non il database vero: prima di applicarla va fatto il confronto con le tabelle di DEV e PROD.

1. **Colonne morte**, che nessuna funzione e nessuna app, compresa la 1.3.1 sul Play, legge o scrive:
   - `increment_gpt_usage` e `decrement_gpt_usage`. Le colonne `users.gpt_usage_count` e `gpt_usage_cap` **restano**: le app 1.1.x le leggono nel profilo (lo ha trovato la revisione). Si tolgono quando su Play non resta nessuna installazione 1.1.x;
   - `trips.primary_vibe`, `extra_events`, `avg_temperature` e `weather_tags`;
   - `sync_status` su `houses`, `spaces`, `luggages`, `items`, `trips`, `kits` e `kit_items`. Sul server vale sempre `synced`.
2. **Geocoding.** `users.geocode_usage_count`, `geocode_window_started_at` e `increment_geocode_count` lasciano il posto a `increment_usage(…, 'geocode', …)`. Restano gli stessi 200 al giorno.
3. **`promo_redemptions` sparisce dentro `ai_credit_grants`.** "Un codice per account" diventa un indice unico parziale `(user_id) WHERE reason = 'promo'`. Cambiano `get_ai_usage` e `redeem_promo_code`, mentre le risposte all'app restano le stesse, compreso il limite di 10 tentativi al giorno (`too_many_attempts`). Se un utente ha due regali promo, la migrazione si ferma con un messaggio chiaro.

Restano come sono, con il loro motivo:
- `item_jev_profiles` la scrive solo il server: dentro `items`, la sync la sovrascriverebbe;
- `trips.items` è la valigia, non l'armadio;
- kit e cataloghi.

Più avanti: la meta del viaggio è salvata sia nelle colonne `location_*` sia nelle tappe.

## Ordine di rilascio (Davide)

1. Migrazione `operazioni_ai` su DEV, poi deploy di `pack-trip` e `item-metadata` su DEV, prova, poi PROD.
2. Build dell'app con gli ID, dopo il punto 1. L'app funziona anche col server vecchio, che ignora il campo.
3. Pulizia: **prima** il deploy di `geocode-proxy`, **poi** la migrazione `pulizia_schema`, prima su DEV e poi su PROD. Prima va fatto il confronto con le tabelle vere, con due controlli in più che non devono restituire righe:
   ```sql
   select user_id, count(*) from public.ai_credit_grants where reason = 'promo' group by user_id having count(*) > 1;
   select id, user_id from public.ai_credit_grants where reason = 'promo' and code is null;
   ```

## Prove

- **SQL vero** su Postgres 17 locale (`supabase/tests/db/`), con le migrazioni del repo e uno stub di `auth`. Casi:
  - begin e consumo atomici;
  - due `begin` insieme con lo stesso ID → un solo credito;
  - risposta persa → `done` senza secondo credito;
  - rimborso doppio → nessun effetto;
  - cambio del mese → nessun uso tolto;
  - lease scaduto → presa in carico senza secondo credito;
  - tentativo fallito e poi riuscito → una carica netta;
  - regalo scaduto;
  - `conflict`, `expired` e manutenzione;
  - per la pulizia: geocoding, promo (`already_redeemed`, una sola volta anche con due chiamate insieme) e `get_ai_usage` uguale a prima.
- **Handler** con Supabase e Anthropic finti (`supabase/tests/operation-state/`): i percorsi con e senza ID.
- **App**: test del servizio e dei provider, cioè lo stesso ID su *Riprova* e uno nuovo su un'azione nuova.

## Scelte mie (da rivedere)

- Lease di 420 secondi; attesa massima di 60 secondi per la valigia e di 25 per la foto.
- Manutenzione ogni 15 minuti; rimborso delle operazioni orfane dopo 10 minuti dalla fine del lease.
- `item-metadata` dal nome resta fuori: non consuma crediti, ha solo il tetto giornaliero.
- Nessun salvataggio dell'ID sul telefono.
- Tre PR: backend operazioni, pulizia del database, app.

## Revisione finale (4 dicembre)

È stata fatta da un revisore indipendente. Ha trovato:
- **un problema critico**: la pulizia perdeva il limite ai tentativi dei codici promo. È rimesso, con un test;
- **due problemi importanti**: le colonne `gpt_usage_*` lette dalle app 1.1.x (restano) e i doppi regali promo (la migrazione si ferma con un messaggio chiaro, più le due query qui sopra);
- **alcuni punti minori**: lease, attese, `finish` riprovato, 422 per lo stesso ID usato per un'altra richiesta, più test.

Tutti corretti, ciascuno con un test. Resta un limite noto: le prove SQL girano solo dove c'è un Postgres, quindi non in CI.
