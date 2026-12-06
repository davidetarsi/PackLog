# PackLog — passaggio di consegne

Aggiornato: 6 dicembre 2026. Qui c'è solo ciò che è ancora aperto, più come riprendere. Ciò che è chiuso resta nella storia di git e nella memoria. Si aggiorna a ogni lavoro chiuso o decisione presa.

## Per riprendere

In una sessione nuova: "leggi `/srv/claude/workspaces/PackLog-proposte/docs/superpowers/handoff.md` e la memoria, poi riprendi dal primo punto aperto".

- La memoria è in `/home/claude/.claude/projects/-srv-claude-workspaces-PackLog/memory/`, si parte da `MEMORY.md`. Prima di cambiare regole o asserzioni del banco si rilegge `decisioni-prodotto-bench.md`.
- Questo file sta sul ramo `wip/stato-3-novembre` del repo PackLog-proposte. Lì `docs/` è ignorato da git: si committa con `git add -f docs/superpowers/handoff.md`. La copia in PackLog-giri-dev è ferma al 9 novembre e non va usata.
- Promemoria chiesto da Davide: da domenica 6 dicembre, al primo messaggio sull'app, ricordargli prima di tutto le azioni dell'operation ID (punto a1). Si toglie da qui quando le ha fatte.
- Se un agente si è fermato per il limite settimanale, la sua cartella resta com'è: si riprende con `SendMessage` allo stesso agente, oppure con un agente nuovo che legge questo file.
- Sul VPS non c'è `gh`: le PR le apre Davide dai link di confronto. Migrazioni e deploy li fa sempre Davide, prima su DEV e poi su PROD (progetti separati).

## Aperto adesso

### a) Cose di Davide

**Scaletta per il computer (6 dic):** `scaletta-computer-dicembre.md` mette in ordine PR, segreti, Vault, migrazioni, deploy, prove DEV, fluidità, Maestro e PROD, con comandi ed esiti attesi. Bozza di privacy e Data Safety: `privacy-dicembre-bozza.md` (si pubblica con la release). PR nuova `fix/cartolina-schermi-piccoli` (worktree PackLog-cartolina): la cartolina del viaggio scorre se l'altezza non basta (overflow a 360×640 trovato dalla prova di fluidità).

**a0-bis. Ordine aggiornato (6 dic sera, provato: unione di tutte senza conflitti, analyzer pulito, app 2917 verdi, handler 50, DB 33).** #156 → #154 → #157 → #148 → #151 → #158 → #160 → #150 → #152 → #147 → #153 → #159 → #161 → #163 → #162 → #164 (l'ultima senza `[skip ci]`, così parte una build sola). #149 si chiude senza unire (doppione di #155). #155 dopo i controlli sul DB. Corretti per l'unione: #152 (trip_provider.g.dart come in develop, per #162), #160 (unito #151, conflitto nel finto Supabase), #157 (finto con `operationId`), #155 (unita #160, test della cascata senza promo_redemptions).

**a0. Ordine di unione delle PR aperte (5 dic, provato).** Tutte verso develop (o main per il banco), nessuna impilata: link precompilati in scratchpad `pr/tutte/links.txt` (temporaneo; si rigenerano con `pr/tutte/genera.py`). Unione di prova di tutti i rami sopra develop 0d7d9424 nel worktree PackLog-prova-merge: nessun conflitto, analyzer pulito, app 2872 test verdi, test del server verdi tranne `tassonomia_catalogo` (rosso anche su develop). La CI non fa deploy di Supabase: unire in develop avvia solo la build DEV dell'APK.
1. `feat/operazioni-ai` → 2. `feat/casa-di-arrivo-server` (contiene la 1, conflitto già risolto) → 3. `feat/operazioni-ai-app` → 4. `feat/casa-di-arrivo-app` → 5. `refactor/voce-stati` → 6. `feat/valigia-personalizza` → 7. `perf/test-lenti` → 8. `feat/pulizia-db` (contiene la 1; solo dopo i controlli sul DB, punto a1).
- Banco: `feat/allinea-app-dicembre` → main, poi `feat/casa-di-arrivo` (la contiene).
- Deploy: `pack-trip` una volta sola, dopo la migrazione dell'operation ID, con dentro anche la casa di arrivo.
- Dal 6 dic: `feat/amplitude-spento` e `feat/cancellazione-account` (dopo la 1). In qualsiasi ordine: `fix/test-tassonomia-catalogo` (d8a6d3b9, worktree PackLog-tassonomia; il test rosso su develop) e `test/prova-fluidita` (9f969491, worktree PackLog-fluidita; vedi b). Link in scratchpad `minori/link.txt` e `fluidita/link.txt`.

**a1. Operation ID AI e pulizia del DB.** Disegno `specs/2026-12-04-operazioni-ai-e-pulizia-db-design.md`, memoria `operation-id-ai.md`, registro in `PackLog-opid/.superpowers/sdd/2026-12-04-operazioni-ai/progress.md`. Tre rami pushati, revisione finale fatta e corretta, PR da aprire:
- `feat/operazioni-ai` → develop (81f0730e, worktree PackLog-opid): migrazione `20261204090000_operazioni_ai.sql` (ai_operations, begin/finish/fail, manutenzione cron) e pack-trip e item-metadata con `operation_id`. Davide: migrazione su DEV, deploy di pack-trip e item-metadata su DEV, prova, poi PROD.
- `feat/pulizia-db` → develop, contiene `feat/operazioni-ai` (574b5c81, worktree PackLog-pulizia): migrazione `20261204100000_pulizia_schema.sql` e geocode-proxy su usage_counters. Davide: confronto con le tabelle vere di DEV e PROD e le due query del disegno, e dire se `openai-proxy` è ancora deployata. **Prima** il deploy di geocode-proxy, **poi** la migrazione.
- `feat/operazioni-ai-app` → develop (db2b7b2f, worktree PackLog-opid-app): ID nella valigia e nello scan; compatibile col server di oggi.
- Controllare su Play quante installazioni 1.1.x restano: finché ci sono, le colonne `users.gpt_usage_*` non si possono togliere, perché quelle app le leggono (la migrazione le lascia).
- Link di confronto: https://github.com/davidetarsi/PackLog/compare/develop...feat/operazioni-ai, https://github.com/davidetarsi/PackLog/compare/feat/operazioni-ai...feat/pulizia-db, https://github.com/davidetarsi/PackLog/compare/develop...feat/operazioni-ai-app (da mandare con titolo e testo precompilati, vedi Riferimenti; quelli già pronti sono in scratchpad `pr/links-opid.txt`, temporaneo).

**a1-bis. Casa di arrivo (5 dic, FATTO, PR da aprire).** Disegno `specs/2026-12-04-casa-di-arrivo-design.md`, piano `plans/2026-12-04-casa-di-arrivo.md`, registro con i Ruling in `PackLog-arrivo/.superpowers/sdd/2026-12-04-casa-di-arrivo/progress.md`. Revisione finale fatta e corretta (critico: "Cosa manca" richiedeva le cose rimaste a casa).
- `feat/casa-di-arrivo-server` → develop (23929297, worktree PackLog-arrivo): `case_lungo` in pack-trip, `_shared/valigia/casa_lungo.ts`, `gia_la`. Contiene `feat/operazioni-ai` con il conflitto risolto (commenti di testa di `pack-trip/index.ts`, test di `pack_trip_test.ts`). Davide: deploy di `pack-trip` (DEV, prova, PROD), nessuna migrazione propria.
- Il 5 dic su `feat/operazioni-ai` (4ac92a5c) corretto `versione_generatore.test.ts`, che cercava `risposta = json(200, {` diventato `corpoRisposta`.
- `feat/casa-di-arrivo-app` → develop (92b32120, worktree PackLog-arrivo-app): "Ce l'hai già a [casa]" con "Portalo comunque"; compatibile col server di oggi.
- Banco `feat/casa-di-arrivo` → `feat/allinea-app-dicembre` (b5d742f, bench-dicembre): `casa_lungo.py`, stessi 10 casi.
- Minori corretti il 6 dic sugli stessi rami (le PR li prendono da sole): oggetti delle case letti per casa con `.limit(MAX_CAPI + 1)` (server d4c76788), spunta tolta alla riga che riceve copie (app 27f2f507), nome del capo dal catalogo al posto di "capo:T-Shirt" (app 1c09ba1d; gli essenziali mostrano la radice con la maiuscola, es. "Igiene").
- I due minori rimasti (oggetto contato due volte, kit che propongono ciò che la casa ha) corretti il 6 dic: app `fix/casa-di-arrivo-minori` (ab5d4bc3, worktree PackLog-arrivo) e banco `fix/casa-di-arrivo-minori` (b9b9be5). Nomi inglesi del generatore: app `feat/nomi-inglesi-generatore` (e61ce087, worktree PackLog-inglese, versione 2026-12-06), banco `feat/nomi-inglesi`. Un solo deploy di `pack-trip` per casa di arrivo, minori e nomi inglesi. Ordine nel banco: allinea-app-dicembre → casa-di-arrivo → nomi-inglesi → casa-di-arrivo-minori. Link in scratchpad `inglese/link.txt` e `casa-minori/link.txt`.
- Link precompilati in scratchpad `pr/links-arrivo.txt` (temporaneo).

**a2. Altre PR da aprire verso develop.**
- `refactor/voce-stati` (dd448f26, worktree PackLog-voce-fill): voce da riempire con una fase sola, più la correzione della corsa "Accetta il suggerimento" mentre il Rapid Fire crea l'oggetto (approvata da Davide). https://github.com/davidetarsi/PackLog/compare/develop...refactor/voce-stati
- `feat/valigia-personalizza` (87064a4c, worktree PackLog-aggiungi): rinomina della valigia e "Scegli dal tuo armadio" con Annulla. La #142 è finita per errore dentro `feat/valigia-foglio-voce`, quindi il codice non è in develop: serve questa PR verso develop, che si unisce pulita. Nessuna migrazione né deploy. https://github.com/davidetarsi/PackLog/compare/develop...feat/valigia-personalizza
- `perf/test-lenti` (c945eb60, worktree PackLog-test-lenti): solo test, suite da 8m05 a 7m27.
- Banco `feat/allinea-app-dicembre` → main (1a5cf68, bench-dicembre): tipi dal catalogo nei prompt e scan a due casi; confronto app e banco 888/888.

**a3. Maestro sulla build dev** (flussi in `.maestro/`, sul Mac di Davide). Lanciare il nuovo `05_valigia_aggiungi_tutti.yaml` e rilanciare 01, 02 e 03. Il 01 falliva finché la correzione della ripresa non era in develop; ora c'è e deve passare. Il 02 vuole un viaggio con valigia già fatta con AI. Login Google con un account di Davide sull'emulatore; prima di ogni giro guardare il saldo crediti. Il 04 era verde il 18 novembre. Come si usa Maestro: memoria `bug-sync-e-stati-16-nov.md`.

**a4. Release develop → main.** Main è fermo al 19 novembre (1f1fd208), develop ha 46 commit in più (4 dic). Davide la fa dopo il giro sulla build dev con Maestro (a3).

**a5. Due decisioni sulla valigia da zero.** Registro dei Ruling: `PackLog-aggiungi/.superpowers/sdd/2026-12-02-valigia-aggiungi-tutti/progress.md`. Oggi il comportamento è quello scritto, finché Davide non decide.
- I4: "Togli dalla valigia" su un oggetto generico già accettato lo lascia nella casa, con la voce chiusa, come oggi per ogni voce riempita.
- M5: uno scambio con un oggetto che ha meno copie chiude la voce anche se resta corta (scelta del piano).
- Disegno `specs/2026-12-02-valigia-aggiungi-tutti-design.md`, piano `plans/2026-12-02-valigia-aggiungi-tutti.md`, prototipo https://claude.ai/artifact/XaoWHWreXNDh8KkcdAxFEw.

**a6. Dogana delle Serate.** La compila Davide: https://claude.ai/artifact/MGmRVPqziRjp8ds1fRa58z (20 viaggi del banco, 62 asserzioni proposte, 28 avvisi da classificare). Le risposte stanno nel db dell'artifact (collezioni `proposte`, `avvisi`, `note`, si leggono con ArtifactData); poi diventano asserzioni del banco. Memoria `dogana-serate-artifact.md`.

**a7. Marketing: video e slide.** In pausa per scelta di Davide (1 dic). Da rifare i 3 video e le 3 slide prima del login, che mostrano l'app vecchia. Scalette in https://claude.ai/artifact/9HX3KqfHYAw99vvEDQQDhR (video per X di 45 secondi e slide nuove, testi IT/EN). Piano delle prove di dicembre e lista completa delle cose da fare: `marketing-prove-dicembre.md`.

### b) Lavori aperti

- **Cancellazione dell'account (FATTA 6 dic, PR da aprire).** Ramo `feat/cancellazione-account` (d2d32f19, worktree PackLog-cancella, contiene `feat/operazioni-ai`): una sola `deleteUser` con la cascata, tgram prima con coda `tgram_cancellazioni_da_finire` e cron giornaliero (pg_net + Vault → funzione `tgram-cancellazioni`), app con `AccountDeletionService` e segno con l'ID dell'account. Revisione finale fatta: 1 critico e 3 importanti corretti; i 9 minori chiusi il 6 dic in `fix/cancellazione-minori` (bc580118, contiene la PR della cancellazione, migrazione nuova `20261206100000_cron_tgram_tempi.sql`; link in scratchpad `cancella/link-minori.txt`). Davide: segreti `TGA_SERVER_KEY` e `CRON_SECRET`, Vault `project_url` e `tgram_cron_secret`, migrazione `20261206090000_cancellazioni_tgram.sql`, deploy `hard-delete-account` e `tgram-cancellazioni --no-verify-jwt`, prova DEV, PROD, build. Link in scratchpad `cancella/link.txt`. `feat/amplitude-spento` ora ha anche l'ID utente a tgram prima dell'init (link `amplitude/link.txt`). API tgram: proposta e patch passate a Davide per l'amico (clone `/srv/claude/workspaces/tgram-server`, ramo locale, mai push).
- **Profilo personale, parte 3.** Freddoloso/caloroso: tre voci che spostano tutte le soglie, compresi gli importanti. Definita, aspetta l'approvazione di Davide. Design `specs/2026-11-08-profilo-personale-design.md`, memoria `profilo-modifiche-valigia.md`. Prima di usare nel generatore gli eventi delle modifiche (`valigia_modifiche`) si guardano i dati; il clima si ricava lato server dal viaggio.
- **Prova di fluidità in modalità profile (pronta il 6 dic, la lancia Davide).** Ramo `test/prova-fluidita` (9f969491, worktree PackLog-fluidita): `integration_test/fluidita_test.dart` con tre `traceAction` (`foglio_posti`, `kit`, `attesa_valigia_ai`), app vera con Drift in memoria e servizi finti (niente rete), driver `test_driver/perf_driver.dart` che scrive `build/fluidita/<data-ora>/riassunto.tsv`; istruzioni in `integration_test/README_fluidita.md`. Comando: `flutter drive --profile --flavor dev --driver=test_driver/perf_driver.dart --target=integration_test/fluidita_test.dart -d <id>`. Attenzione: sostituisce la PackLog Dev sul telefono e, con firma diversa, la disinstalla (dati locali persi). Verificato qui: flussi verdi come test di widget e col binding di integration_test sul flutter-tester, APK profile compila; mai girata su un telefono. Da guardare: overflow di 11 px nel flusso dei posti a 360×640. Memoria `punti-aperti-novembre.md`.

### c) Idee in attesa

- **Meta del viaggio salvata due volte** (colonne `location_*` e `legs`): da unificare più avanti. Se ne parla in fondo al disegno di a1 (riga "Più avanti") e in `operation-id-ai.md`.
- **Blocco 4 di Leo:** gli oggetti della casa a griglia con le icone. Prima un brainstorming con mockup. Non esiste in develop (controllato il 4 dic).
- **Costo della scansione:** il prompt è circa 3.450 token e le funzioni non usano la cache del prompt (controllato il 4 dic); si può mettere in cache la parte statica e mandare più nomi per chiamata. Memoria `prova-scan-dev-7-novembre.md`.
- **Dal marketing (11 nov):** valigia per più persone, pesi per l'attrezzatura, notifica al rientro ("cosa non hai usato?").
- **Profilo:** abitudini fisse (costume, K-way, scarpe comode) e "copie uguali" non sono decise; kit più chiari per chi dimentica è un lavoro a parte. Memoria `idea-profilo-personale.md`.

### d) Da verificare

Non sono riuscito a stabilire se queste cose sono chiuse. Chiedere a Davide o controllare, poi togliere o spostare.
- **Rapid Fire in casa, tastiera.** Ramo locale `fix/rapid-fire-tastiera` (worktree PackLog-rf, 3 commit del 3 nov, mai pushato, non in develop): incolla che chiude il campo, flicker alla tastiera, ultima riga sotto le pillole. In develop c'è un gruppo `TapRegion` condiviso che sembra coprire l'incolla e un `HeightReporter` per la barra, ma non ho verificato né l'incolla né flicker e sovrapposizione: provare sul telefono, poi portare il ramo o cancellarlo.
- **Migrazioni e deploy del 9 nov.** La memoria `da-fare-davide.md` elenca `20261108090000_valigia_modifiche.sql` (prima dell'app) e i deploy di `pack-trip`, `hard-delete-account` e `trip-weather`, prima DEV poi PROD, ma non dice se sono fatti. Il codice è in develop. Stesso dubbio sui testi di privacy e Play per le modifiche alla valigia.
- **Riusa.** Tappe dell'originale visibili solo dopo aver scelto le date (a zero notti). Davide lo controllava installando l'app dopo i flussi A, B e C (in develop), insieme al caso di Leo: account nuovo, armadio vuoto, valigia AI. Nessuna conferma.
- **Kit da due telefoni su DEV.** Lo stesso oggetto messo nello stesso kit da due telefoni, poi sync: deve restare una riga sola. L'upsert su `(kit_id, item_id)` non è mai stato provato sul server vero.
- **Costo in crediti di una valigia** (da leggere dal saldo dell'utente di prova) e **casa che torna vuota** se l'altro telefono la rinomina dopo la cancellazione: oggi torna, consigliato lasciarla così. Decisione di Davide non registrata (bug-sync-e-stati-16-nov.md).
- **Lista del marketing.** In `marketing-prove-dicembre.md` nessuna casella è spuntata all'11 nov: scheda Play in inglese con "Android beta", modulo "Notify me for iPhone", Amplitude sulla versione rilasciata, testi della privacy. Non so quali siano fatte.
- **Valigia da zero, cose del registro da dire a Davide.** Rigenerare la valigia toglie `suggestedItemIds`; lo swipe-Annulla nella casa ha la stessa corsa già corretta altrove (C1); accettare un suggerimento non registra `posto_riempito` in `valigia_modifiche` (Ruling I3, da cambiare se lo vuole). Non so se gliele ho dette.
- **Build di test per i tester (24 nov).** Rami solo locali, non in develop: `feat/build-test-valigia` (13 commit, worktree PackLog-buildtest) e `feat/generatore-nomi-inglesi` (2 commit, PackLog-inglese); nel banco `feat/nomi-inglesi` è pushato e 1 commit avanti a main. Non so se il test è partito o è stato lasciato. Memoria `build-test-tester.md`.

## Riferimenti

**Worktree in uso** (in `/srv/claude/workspaces/`):
- Repo PackLog: PackLog-opid, PackLog-pulizia, PackLog-opid-app (operation ID); PackLog-arrivo, PackLog-arrivo-app (casa di arrivo); PackLog-prova-merge (detached, unione di prova del 5 dic: si può rimuovere); PackLog-voce-fill (`refactor/voce-stati`); PackLog-aggiungi (`feat/valigia-personalizza`, con i registri `.superpowers/sdd/`); PackLog-test-lenti; PackLog-banco-check (detached su develop 0d7d9424, aperto il 4 dic, presumibilmente per il confronto app e banco).
- PackLog-proposte (`wip/stato-3-novembre`): specs, piani e questo file.
- Repo del banco (`davidetarsi/checklist-script-packlog`): AI-checklist-test-script (`feat/catalogo`, già in main) e bench-dicembre (`feat/allinea-app-dicembre`).
- Tutti gli altri worktree PackLog-* puntano a rami già in develop o a lavori di ottobre. Prima di rimuoverne uno: `git merge-base --is-ancestor <ramo> origin/develop` e niente file non committati. PackLog-rf, PackLog-buildtest e PackLog-inglese hanno commit solo locali (punto d), non rimuoverli.

**Strumenti** (in `/srv/claude/workspaces/.strumenti/`):
- Flutter 3.38.5: `source /srv/claude/workspaces/.strumenti/flutter338.sh` prima di `build_runner` e `flutter test` in un worktree. Col Flutter 3.47 di sistema l'analyzer si blocca. Non committare `analysis_options.yaml` e `pubspec.lock` modificati dall'ambiente.
- Postgres 17 locale per le prove SQL, in `.strumenti/pg`, porta 54329 solo su localhost. Se non gira, dalla cartella `pg`: `node_modules/@embedded-postgres/linux-x64/native/bin/pg_ctl -D data -l pg.log -o "-p 54329 -k $PWD/sock -c listen_addresses=localhost -c dynamic_shared_memory_type=mmap" start` (senza `mmap` i segmenti in /dev/shm spariscono a fine sessione). `apply.sh <cartella migrazioni> [file.sql]` ricrea il DB `packlog` con lo stub Supabase; `node q.mjs packlog file.sql|-` esegue SQL.
- Deno: `/srv/claude/workspaces/.strumenti/node_modules/.bin/deno`.
- ffmpeg, per i video: `/srv/claude/workspaces/.strumenti/ffmpeg/node_modules/ffmpeg-static/ffmpeg`.

**Dove stanno le carte.** Specs e piani: `/srv/claude/workspaces/PackLog-proposte/docs/superpowers/specs/` e `.../plans/` (nel repo PackLog `docs/` non è tracciato: la fonte è questo ramo). La spec Codex del 10 nov sta in `docs/superpowers/specs/` del repo PackLog, in develop. Banco: `/srv/claude/workspaces/AI-checklist-test-script`.

**Link delle PR.** Ogni link di confronto va dato a Davide con titolo e testo già scritti: `https://github.com/davidetarsi/PackLog/compare/<base>...<ramo>?quick_pull=1&title=...&body=...`, testo codificato con `urllib.parse.quote`, sotto circa 6.000 caratteri, mandato come link markdown con due o tre parole (non il link lungo in chiaro). Base di solito `develop`. Il testo dice cosa cambia, perché, test, migrazioni e deploy, prove consigliate, firma Claude Code. Memoria `feedback-link-pr-precompilati.md`.

**Regole d'ambiente.** Interfaccia solo con design system, tema, `AppMotion`, `AppOpacity` e stringhe tradotte (it-IT ed en-US, c'è un test di parità), widget piccoli a una responsabilità. I bottoni d'azione dicono un verbo. A fine lavoro su Edge Functions o PR ripetere a Davide i `secrets set` e le migrazioni da applicare.
