# Cancellazione dell'account — disegno

Approvato da Davide il 6 dicembre 2026 (conversazione). Parte dalla spec Codex `docs/superpowers/specs/2026-11-10-backend-operation-state.md` (repo PackLog, develop), sezione hard delete.

## Perché

Quando l'utente tocca "Elimina account" (GDPR art. 17) deve sparire tutto, una volta sola e per intero, anche se la rete cade o l'app viene chiusa a metà. Oggi non è così:

- `hard-delete-account` cancella sei tabelle una alla volta, poi `public.users`, poi l'account Auth. Un errore a metà lascia dati tolti e account vivo.
- Dopo una risposta persa il nuovo tentativo riceve 401 e l'app non sa se l'account c'è ancora.
- In `profile_screen.dart` il telefono si svuota (`wipeAllUserData`) dopo il `signOut` interno a `deleteAccount`: un'app chiusa fra i due lascia sul telefono i dati di un account che non esiste più.
- I dati di analytics legati all'ID utente restano su servizi esterni.

## Obiettivi

- Lato server: o tutto o niente per i dati nel database; i dati su tgram tolti anche se tgram non risponde subito.
- Lato app: nessun esito ambiguo presentato come certo; il telefono si svuota sempre quando l'account non c'è più, anche dopo una chiusura a metà.
- Si può ripetere senza danni in ogni punto.

## Non obiettivi

- Cancellare i dati già su Amplitude: Amplitude si spegne (ramo `feat/amplitude-spento`, interruttore `amplitudeEnabled`, codice tenuto); le richieste su dati vecchi si gestiscono a mano dal pannello o con la scadenza del progetto.
- Sentry: tiene gli errori con il solo ID per 90 giorni e li cancella da sé; nessuna chiamata.
- Altri telefoni con lo stesso account: i dati locali restano finché quell'app non prova a rinnovare la sessione; a quel punto esce. Le scritture verso il server falliscono comunque (FK verso `auth.users`).
- Nessuna richiesta di nuovo login prima di cancellare.

## Approcci considerati

1. **Correggere l'ordine delle delete esplicite.** Resta il problema del "metà sì metà no": niente transazione fra più chiamate PostgREST. Scartato.
2. **Una sola `auth.admin.deleteUser`, cascata del database (scelto).** Tutte le 14 tabelle con dati utente hanno `user_id … REFERENCES auth.users(id) ON DELETE CASCADE` (`users`, `houses`, `spaces`, `luggages`, `items`, `trips`, `item_jev_profiles`, `usage_counters`, `promo_redemptions`, `ai_credit_grants`, `kits`, `kit_items`, `valigia_modifiche`, `ai_operations`). La DELETE su `auth.users` e le cascate sono un'unica istruzione Postgres: o tutto o niente.
3. **Ricevuta/job riprendibile per tutta la cancellazione** (come l'operation ID). Serve solo se la cascata non copre tutto; qui la copre. Si tiene solo la parte esterna (tgram), vedi sotto.

## Server: `hard-delete-account`

1. Autentica con `auth.getUser` (come oggi); l'ID viene solo dal JWT.
2. **tgram per primo**: chiama l'API di cancellazione di tgram (contratto in `scratchpad/tgram/contratto.md`, da portare qui quando l'amico di Davide l'ha accettata) con l'ID utente. Se fallisce o va in timeout (pochi secondi), inserisce l'ID in `tgram_cancellazioni_da_finire` e prosegue: non blocca mai la cancellazione dell'account.
3. **Account**: `auth.admin.deleteUser(userId)`. Errore → 500 e nessun dato toccato. Già inesistente → 200 (si ripete senza danni).
4. Risposta 200 `{ "deleted": true }`. Le delete esplicite e il conteggio per tabella spariscono; il log dice solo esito e ID.

Ordine tgram → account: se la cancellazione dell'account fallisce e l'utente riprova, la cancellazione su tgram si ripete senza effetti.

### Tabella e cron

- `public.tgram_cancellazioni_da_finire (user_id uuid primary key, creata_il timestamptz default now(), tentativi int default 0, ultimo_errore text)`. Nessuna FK verso `auth.users` (l'utente non c'è più). RLS attiva senza policy, nessun accesso dei client: solo service role.
- Cron **ogni 24 ore** (decisione di Davide): una Edge Function (o una funzione SQL con `pg_net`, da scegliere nel piano secondo ciò che il progetto usa già per i cron) riprova ogni riga; la riga sparisce appena tgram conferma. Dopo N tentativi resta e si logga per un controllo a mano.
- La riga contiene solo l'ID: nessun altro dato personale.
- Segreto nuovo su Supabase: la chiave segreta di tgram per la cancellazione (nome nel piano). Va messo da Davide su DEV e PROD.

## App

Flusso in `ProfileScreen._handleDeleteAccount` e `SupabaseAuthRepository.deleteAccount`:

1. Conferma (dialog di oggi), bottone a tocco singolo.
2. **Prima della chiamata**: ferma la sincronizzazione; salva sul telefono il segno "cancellazione in corso" (preferenza locale, non nel database Drift che verrà svuotato); rinnova la sessione (token fresco: toglie il falso 401 da token scaduto). Se il rinnovo fallisce per rete → errore "riprova", segno tolto, sincronizzazione ripresa.
3. **Chiamata** a `hard-delete-account`:
   - 200 → svuota il telefono (`wipeAllUserData`), poi esce dall'account (Google e Supabase), poi toglie il segno. L'ordine "prima svuota, poi esci" chiude la finestra di oggi.
   - 5xx → nulla cancellato: messaggio "Non è stato possibile eliminare l'account, riprova", segno tolto, sincronizzazione ripresa.
   - rete caduta o timeout → riprova (una volta, automatica) con lo stesso flusso.
   - 401 → prova a rinnovare la sessione: se Supabase risponde che l'utente non esiste o la sessione è revocata, l'account è cancellato → svuota, esce, toglie il segno. Altrimenti chiede di rientrare e riprovare.
4. **Riavvio con il segno presente** (app chiusa a metà): all'avvio, prima del resto, l'app finisce il lavoro: se c'è una sessione valida riprova la chiamata; se la sessione non si rinnova perché l'utente non esiste, svuota ed esce; in ogni caso a fine giro il segno sparisce solo quando il telefono è svuotato o l'account risulta vivo con dati intatti (allora messaggio "la cancellazione non è finita, riprova").
5. Testi it/en nuovi solo per i messaggi nuovi; componenti DS esistenti.

## Test

- Server (handler, fake Supabase di `supabase/tests/operation-state`): tgram ok → nessuna riga in sospeso; tgram fallisce → riga inserita e account cancellato; `deleteUser` fallisce → 500; utente già cancellato → 200; nessuna delete esplicita sulle tabelle.
- DB locale (Postgres 17 di `.strumenti/pg` con lo stub): DELETE su `auth.users` toglie le righe di tutte le 14 tabelle; un errore forzato in una cascata (trigger di prova) lascia tutto com'era.
- Cron: righe riprovate, tolte al successo, tentativi contati al fallimento.
- App: ogni ramo del punto 3 e il riavvio con il segno (punto 4), con repository e sync finti.
- DEV con Davide: una cancellazione vera di un utente di prova, con controllo che le tabelle siano vuote per quell'ID.

## Cosa resta al costruttore

- Nomi del segno locale, del segreto e delle funzioni; come fare il cron (seguire ciò che il progetto già usa per `ai_operations`).
- Timeout della chiamata a tgram e N tentativi del cron.
- Testi dei messaggi, nello stile di quelli esistenti.

## Cosa fa Davide

- Far accettare l'API di cancellazione al server tgram (amico).
- Migrazione della tabella, segreto tgram, deploy di `hard-delete-account` e del cron: prima DEV, prova con un utente di prova, poi PROD; poi build dell'app.
- Aggiornare privacy e Data Safety: Amplitude spento, tgram con cancellazione, Sentry 90 giorni.
