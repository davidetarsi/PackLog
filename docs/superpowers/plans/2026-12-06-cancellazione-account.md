# Cancellazione dell'account — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** "Elimina account" toglie tutto una volta sola e per intero (database con una sola `deleteUser`, tgram con coda da ritentare ogni 24 h), e l'app non lascia mai sul telefono i dati di un account che non c'è più.

**Architecture:** Server: `hard-delete-account` chiama tgram (`_shared/tgram.ts`), mette l'ID in `tgram_cancellazioni_da_finire` se tgram fallisce, poi `auth.admin.deleteUser` (cascata). Un cron giornaliero (pg_cron + pg_net) chiama la Edge Function `tgram-cancellazioni` che svuota la coda. App: `AccountDeletionService` con il segno "cancellazione in corso" in SharedPreferences, ripreso all'avvio da `AuthNotifier`.

**Tech Stack:** Supabase (Postgres 17, pg_cron, pg_net, Vault), Edge Functions Deno, Flutter + Riverpod + Drift.

**Spec:** `docs/superpowers/specs/2026-12-06-cancellazione-account-design.md`; contratto tgram `docs/superpowers/specs/2026-12-06-contratto-tgram-cancellazione.md` (entrambi su `wip/stato-3-novembre` di PackLog-proposte).

## Global Constraints

- Ramo `feat/cancellazione-account` da `origin/feat/operazioni-ai` (serve l'harness `supabase/tests/db` e `ai_operations`), worktree `/srv/claude/workspaces/PackLog-cancella`. PR verso develop, si unisce dopo `feat/operazioni-ai`.
- Il task 7 va invece su `feat/amplitude-spento` (worktree PackLog-amplitude): stesso file di analytics.
- Cron **ogni 24 ore** (Davide).
- L'ID utente viene solo dal JWT. La tabella in sospeso contiene solo `user_id` e dati di servizio.
- tgram: `POST {TGA_SERVER_URL|https://api.tgram-analytics.com}/api/v1/user-data/delete`, `Authorization: Bearer <TGA_SERVER_KEY>`, corpo `{"user_id": "<uuid>"}`, 200 idempotente con `rows_deleted`.
- Un errore di tgram non blocca mai la cancellazione dell'account.
- UI: solo componenti DS, testi it/en in `assets/translations`.
- Flutter: `source /srv/claude/workspaces/.strumenti/flutter338.sh`; worktree nuovo → `dart run build_runner build --delete-conflicting-outputs`.
- Deno: `/srv/claude/workspaces/.strumenti/node_modules/.bin/deno`, `DENO_DIR=/srv/claude/workspaces/.strumenti/deno-cache`. Handler: `deno test --no-check --no-lock --cached-only --allow-read --allow-env=SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY,ANTHROPIC_API_KEY,TYPESAFE_API_KEY,OPEN_METEO_API_KEY,GEOAPIFY_KEY,TGA_SERVER_KEY,TGA_SERVER_URL,CRON_SECRET --import-map=supabase/tests/operation-state/import_map.json supabase/tests/operation-state`. DB: Postgres locale in `.strumenti/pg` (porta 54329), `deno test --no-lock --allow-net=localhost:54329 --allow-env --allow-read --allow-sys supabase/tests/db`.

## Review Focus

1. Utente già cancellato in Auth (seconda chiamata dopo risposta persa, con un token ancora accettato) → 200, nessun 500.
2. `TGA_SERVER_KEY` assente o tgram che risponde 404 (endpoint non ancora pubblicato) → riga in coda, account cancellato.
3. App chiusa fra la cancellazione e lo svuotamento → al riavvio il telefono si svuota senza che l'utente faccia nulla.
4. 401 dalla funzione con sessione ancora valida (token scaduto) → un nuovo tentativo, non "account eliminato".
5. Una tabella nuova con `user_id` senza cascata → test che lo segnala.

---

### Task 1: Tabella in sospeso, cron e prova della cascata

**Files:**
- Create: `supabase/migrations/20261206090000_cancellazioni_tgram.sql`
- Modify: `supabase/tests/db/supabase_stub.sql` (schema `net` con `http_post` finta che registra in `net.chiamate`; schema `vault` con tabella `decrypted_secrets(name text, decrypted_secret text)`)
- Modify: `supabase/tests/db/db.ts` (toglie anche la riga `CREATE EXTENSION IF NOT EXISTS pg_net…`)
- Test: `supabase/tests/db/cancellazione_account_test.ts`

**Interfaces:**
- Produces: tabella `public.tgram_cancellazioni_da_finire(user_id uuid primary key, creata_il timestamptz not null default now(), tentativi int not null default 0, ultimo_errore text)`, RLS attiva senza policy, `REVOKE ALL … FROM anon, authenticated`. Job cron `tgram-cancellazioni`, `'30 3 * * *'`, che fa `net.http_post` verso `<vault project_url>/functions/v1/tgram-cancellazioni` con header `x-cron-secret` = vault `tgram_cron_secret`.

- [ ] **Step 1: Test che falliscono**
  - `ogni tabella di public con user_id ha la cascata su auth.users` (query su `pg_constraint`: per ogni tabella con colonna `user_id` o PK `id` di `users`, FK verso `auth.users` con `confdeltype = 'c'`; esclusa `tgram_cancellazioni_da_finire`).
  - `cancellare auth.users toglie le righe dell'utente`: utente con riga `users` (trigger), una casa, un oggetto, una riga `usage_counters`, una `ai_operations`; DELETE su `auth.users` → 0 righe per quell'ID in tutte, righe di un altro utente intatte.
  - `un errore in una cascata non toglie niente`: trigger di prova `BEFORE DELETE ON items` che fa `RAISE EXCEPTION`; la DELETE fallisce e casa, oggetto e utente ci sono ancora.
  - `la tabella in sospeso non si legge né si scrive da authenticated` e `il cron giornaliero è registrato` (`cron.job` con `jobname = 'tgram-cancellazioni'`, `schedule = '30 3 * * *'`).
- [ ] **Step 2:** lancia i test DB → falliscono gli ultimi due (tabella e job assenti); i primi due devono già passare (sono la prova della cascata): se non passano è una scoperta da portare a Davide.
- [ ] **Step 3:** migrazione con `CREATE EXTENSION IF NOT EXISTS pg_net;`, tabella, RLS, revoche, `cron.schedule`. Commento in testa: cosa deve fare Davide (segreti Vault `project_url`, `tgram_cron_secret`).
- [ ] **Step 4:** test DB verdi.
- [ ] **Step 5:** commit `feat(db): coda delle cancellazioni tgram e cron giornaliero`.

### Task 2: Chiamata a tgram condivisa

**Files:**
- Create: `supabase/functions/_shared/tgram.ts`
- Test: `supabase/tests/operation-state/tgram_test.ts`

**Interfaces:**
- Produces: `export type EsitoTgram = { ok: true; righe: number } | { ok: false; errore: string };` e `export async function cancellaUtenteTgram(userId: string, opzioni?: { fetch?: typeof fetch; timeoutMs?: number }): Promise<EsitoTgram>`. Legge `TGA_SERVER_KEY` e `TGA_SERVER_URL` (predefinito `https://api.tgram-analytics.com`) a ogni chiamata. Un solo tentativo, `timeoutMs` predefinito 5000. Non lancia mai.

- [ ] **Step 1: Test che falliscono:** 200 con `rows_deleted: 53` → `{ ok: true, righe: 53 }` e richiesta con URL, metodo POST, `Authorization: Bearer srv_x`, corpo `{"user_id":"u1"}`; 401 → `ok: false`, `errore` contiene `401`; 404 → `ok: false`; fetch che lancia → `ok: false`; chiave assente → `ok: false`, `errore: "TGA_SERVER_KEY mancante"`, fetch mai chiamata.
- [ ] **Step 2:** rossi (modulo assente). **Step 3:** implementazione. **Step 4:** verdi.
- [ ] **Step 5:** commit `feat(functions): cancellazione dei dati su tgram`.

### Task 3: `hard-delete-account` con una sola cancellazione

**Files:**
- Modify: `supabase/functions/hard-delete-account/index.ts`
- Modify: `supabase/tests/operation-state/hard_delete_test.ts` (e lo stub Supabase della cartella, se non sa fare `insert`/`upsert` o `auth.admin.deleteUser` con errore)

**Interfaces:**
- Consumes: `cancellaUtenteTgram` (Task 2).
- Produces: 200 `{ "deleted": true }`; 401 come oggi; 500 `{ "error": "Auth account deletion failed" }` se `deleteUser` fallisce per un motivo diverso da utente inesistente.

- [ ] **Step 1: Test che falliscono:**
  - `nessuna delete esplicita sulle tabelle`: nessuna chiamata `delete:<tabella>`; una `deleteUser` con l'ID del JWT.
  - `tgram ok: niente coda`; `tgram fallisce: riga in coda e account cancellato` (upsert su `tgram_cancellazioni_da_finire` con `user_id` e `ultimo_errore`), anche con chiave assente.
  - `tgram prima dell'account` (ordine delle chiamate).
  - `deleteUser fallisce: 500`; `deleteUser dice utente inesistente: 200`.
  - `coda che non si scrive: si logga e si va avanti` (account cancellato comunque).
- [ ] **Step 2:** rossi. **Step 3:** riscrittura; commento di testa aggiornato (cascata, ordine, coda). **Step 4:** verdi, `deno check --no-lock --config supabase/functions/hard-delete-account/deno.json supabase/functions/hard-delete-account/index.ts` pulito.
- [ ] **Step 5:** commit `feat(hard-delete-account): una sola cancellazione, tgram prima con coda`.

### Task 4: Edge Function `tgram-cancellazioni`

**Files:**
- Create: `supabase/functions/tgram-cancellazioni/index.ts`, `deno.json` (come `hard-delete-account`)
- Modify: `supabase/config.toml` se il progetto ci elenca le funzioni (`verify_jwt = false` per questa)
- Test: `supabase/tests/operation-state/tgram_cancellazioni_test.ts`

**Interfaces:**
- Consumes: `cancellaUtenteTgram`; tabella del Task 1.
- Produces: POST con header `x-cron-secret` uguale a env `CRON_SECRET` (altrimenti 401, anche se `CRON_SECRET` non è impostato). Legge fino a 100 righe per `creata_il`; per ognuna: ok → DELETE della riga; errore → `tentativi + 1`, `ultimo_errore`; con `tentativi >= 30` dopo l'aggiornamento `console.error` con l'ID. Risposta `{ "fatte": n, "rimaste": m }`.

- [ ] **Step 1: Test che falliscono:** senza header o con header sbagliato → 401 e nessuna lettura; due righe, tgram ok per la prima e 500 per la seconda → prima cancellata, seconda con `tentativi` +1 e risposta `{ fatte: 1, rimaste: 1 }`; riga al 29° tentativo che fallisce → log d'errore.
- [ ] **Step 2–4:** rossi, implementazione, verdi, `deno check` pulito.
- [ ] **Step 5:** commit `feat(functions): tgram-cancellazioni ripresa ogni giorno`.

### Task 5: App — servizio di cancellazione

**Files:**
- Modify: `lib/core/auth/auth_repository.dart`, `lib/core/auth/supabase_auth_repository.dart`, `lib/core/auth/auth_exceptions.dart`
- Create: `lib/core/auth/account_deletion_service.dart`
- Test: `test/core/auth/account_deletion_service_test.dart` (repository e preferenze finte: `SharedPreferences.setMockInitialValues`)

**Interfaces:**
- Produces in `AuthRepository` (al posto di `deleteAccount()`):
  - `Future<SessionCheck> refreshSession()` con `enum SessionCheck { valid, gone, offline }` (`gone` = `AuthException` non di rete, es. utente o sessione inesistente; `offline` = `AuthRetryableFetchException`/timeout).
  - `Future<DeleteCall> callHardDelete()` con `enum DeleteCall { ok, unauthorized, serverError, offline }` (timeout 30 s → `offline`).
  - `signOut()` resta.
- Produces `AccountDeletionService(AuthRepository repo, Future<void> Function() wipeLocalData, Future<SharedPreferences> Function() prefs)`:
  - `const kAccountDeletionPendingKey = 'account_deletion_pending'`;
  - `Future<AccountDeletionOutcome> delete()` con `enum AccountDeletionOutcome { deleted, failed, needsLogin }`;
  - `Future<AccountDeletionOutcome?> resumeIfPending()` (`null` se il segno non c'è).
  - `accountDeletionServiceProvider` (keepAlive) con `syncServiceProvider.wipeAllUserData` e `SharedPreferences.getInstance`.
- Algoritmo di `delete()`:
  1. segno a `true`; `refreshSession()`: `offline` → segno tolto, `failed`; `gone` → finisci (passo 4).
  2. `callHardDelete()`: `ok` → passo 4; `serverError` → segno tolto, `failed`; `offline` → un secondo tentativo, poi se ancora `offline` → `failed` **col segno lasciato** (l'esito è ignoto, lo chiude il riavvio).
  3. `unauthorized` → `refreshSession()`: `gone` → passo 4; `valid` → un nuovo `callHardDelete()` (ok → passo 4, altro → segno tolto, `needsLogin`); `offline` → `failed` col segno lasciato.
  4. Fine: `signOut()` (errori ignorati), `wipeLocalData()`, segno tolto → `deleted`.
- `resumeIfPending()`: con il segno, `refreshSession()`: `gone` → passo 4; `valid` → `delete()`; `offline` → `failed`, segno lasciato.

- [ ] **Step 1: Test che falliscono**, uno per ramo: ok; serverError (segno tolto, niente wipe); offline due volte (segno lasciato, niente wipe); offline poi ok; unauthorized + gone (deleted); unauthorized + valid + ok (deleted, due chiamate); unauthorized + valid + unauthorized (needsLogin, segno tolto); refresh iniziale offline (failed, nessuna chiamata); signOut che lancia (deleted lo stesso, wipe fatto); resume senza segno → null; resume con gone → wipe e segno tolto; resume con valid → chiamata rifatta.
- [ ] **Step 2–4:** rossi, implementazione (anche `SupabaseAuthRepository`, con i suoi test se esistono), verdi.
- [ ] **Step 5:** commit `feat(app): servizio di cancellazione dell'account con il segno sul telefono`.

### Task 6: App — profilo e ripresa all'avvio

**Files:**
- Modify: `lib/features/profile/view/profile_screen.dart` (`_handleDeleteAccount`)
- Modify: `lib/core/auth/auth_provider.dart` (`AuthNotifier.build`: `unawaited(ref.read(accountDeletionServiceProvider).resumeIfPending())`)
- Modify: `assets/translations/it.json`, `en.json` (`profile.delete_account_needs_login`)
- Test: i test esistenti del profilo e di `AuthNotifier`

**Interfaces:**
- Consumes: `accountDeletionServiceProvider`, `AccountDeletionOutcome` (Task 5).

- [ ] **Step 1: Test che falliscono:** profilo con servizio finto: `failed` → snackbar `profile.delete_account_failed`; `needsLogin` → snackbar `profile.delete_account_needs_login`; `deleted` → nessuna snackbar, loader chiuso; `AuthNotifier` costruito → `resumeIfPending` chiamato una volta.
- [ ] **Step 2–4:** rossi; `_handleDeleteAccount` usa solo il servizio (il wipe non è più qui); testi: it "Accedi di nuovo e riprova a eliminare l'account." / en "Sign in again and retry deleting your account."; verdi. `flutter analyze` pulito, suite completa verde.
- [ ] **Step 5:** commit `feat(app): il profilo usa il servizio di cancellazione, ripresa all'avvio`.

### Task 7: tgram riceve sempre l'ID utente (ramo `feat/amplitude-spento`)

**Files:**
- Modify: `lib/core/analytics/analytics_service.dart`, il punto di `lib/bootstrap.dart` dove `TGA.init` riesce
- Test: test esistenti di `analytics_service`

**Interfaces:**
- Produces: `identifyUser` chiamato quando tgram non è inizializzato ricorda l'ID; `AppAnalyticsService.onTgramReady()` lo applica con `TGA.identify` appena tgram parte. `clearUser` dimentica l'ID in attesa.

- [ ] **Step 1: Test che falliscono:** identify prima dell'init → dopo `onTgramReady()` l'identify arriva a tgram con `user_id`; identify poi clearUser prima dell'init → niente identify.
- [ ] **Step 2–4:** rossi, implementazione, verdi; suite completa.
- [ ] **Step 5:** commit `fix(analytics): l'ID utente arriva a tgram anche se il login precede l'init`.

### Finale

- Revisione di tutto il ramo con un revisore fresco; correzioni con test rossi→verdi.
- Push di `feat/cancellazione-account` e `feat/amplitude-spento`; link PR precompilati; handoff e memoria.
- Da ricordare a Davide: segreti `TGA_SERVER_KEY` e `CRON_SECRET` (Edge Functions), Vault `project_url` e `tgram_cron_secret` (stesso valore di `CRON_SECRET`), migrazione, deploy di `hard-delete-account` e `tgram-cancellazioni` (`--no-verify-jwt`), prima DEV con un utente di prova, poi PROD; build dell'app; privacy e Data Safety.
