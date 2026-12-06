# Scaletta per il computer (6 dicembre 2026)

Tutto ciò che tocca a Davide, in ordine. Ogni passo dice il comando e come
capire che è andato bene. Si segue un punto alla volta; se un passo non dà
l'esito scritto, ci si ferma e si guarda insieme.

`<DEV>` e `<PROD>` sono i project ref di Supabase (la parte prima di
`.supabase.co`). Nessuna chiave va incollata in chat.

## 0. Preparazione (5 minuti)

1. Terminale nella cartella del repo, `git checkout develop && git pull`.
2. `supabase login` (se serve), `supabase link --project-ref <DEV>`, poi
   `supabase migration list`.
   - Esito: una tabella con le migrazioni locali e remote. Segnarsi quali
     mancano in "Remote". Dovrebbero mancare almeno `20261204090000`,
     `20261206090000`, `20261206100000`. Se mancano anche `20261103090000`
     (kit) o `20261108090000` (valigia_modifiche), dimmelo prima di andare
     avanti: vuol dire che DEV era indietro da novembre.
3. Stessa cosa con `<PROD>` (link e list), solo per sapere da dove si
   parte; poi di nuovo `supabase link --project-ref <DEV>`.

## 1. Unire le PR in develop

Ordine provato il 5 dicembre (nessun conflitto). Dopo ogni unione la CI
fa solo la build DEV dell'APK, non tocca Supabase.

1. `feat/operazioni-ai`
2. `feat/casa-di-arrivo-server` (contiene la 1)
3. `feat/operazioni-ai-app`
4. `feat/casa-di-arrivo-app`
5. `refactor/voce-stati`
6. `feat/valigia-personalizza`
7. `perf/test-lenti`
8. `fix/test-tassonomia-catalogo`
9. `test/prova-fluidita`
10. `feat/amplitude-spento`
11. `feat/cancellazione-account` (contiene la 1)
12. `fix/cancellazione-minori` (contiene la 11)
13. `fix/cartolina-schermi-piccoli`

Non ancora: `feat/pulizia-db` (aspetta i controlli del passo 2.7).
Banco (`checklist-script-packlog`): `feat/allinea-app-dicembre` → main, poi
`feat/casa-di-arrivo`.

Esito: develop verde in CI. Se un'unione chiede di risolvere conflitti,
fermati e dimmelo.

## 2. Supabase DEV

Dalla cartella del repo su develop aggiornato.

1. **Segreti delle funzioni.**
   - Genera il segreto del cron: `openssl rand -hex 32` e tienilo aperto in
     un posto sicuro (serve anche al punto 2).
   - `supabase secrets set --project-ref <DEV> CRON_SECRET=<valore>`
   - `supabase secrets set --project-ref <DEV> TGA_SERVER_KEY=<chiave srv_ del progetto tgram>`
     (la chiave "server" del progetto su tgram-analytics, non quella
     dell'app; se l'amico non ha ancora l'endpoint online va messa lo
     stesso, le cancellazioni restano in coda).
   - Esito: `supabase secrets list --project-ref <DEV>` mostra i due nomi.
2. **Vault** (SQL editor del progetto DEV):
   ```sql
   select vault.create_secret('https://<DEV>.supabase.co', 'project_url');
   select vault.create_secret('<stesso valore di CRON_SECRET>', 'tgram_cron_secret');
   ```
   Esito: `select name from vault.decrypted_secrets;` elenca i due nomi.
3. **Migrazioni:** con DEV collegato (`supabase link --project-ref <DEV>`),
   `supabase db push`.
   - Applica in ordine tutte quelle mancanti: `operazioni_ai`,
     `cancellazioni_tgram` (attiva pg_net e programma il cron alle 03:30),
     `cron_tgram_tempi`.
   - Esito: `migration list` senza buchi; nel SQL editor
     `select jobname, schedule from cron.job;` mostra `tgram-cancellazioni`
     con `30 3 * * *`.
4. **Deploy delle funzioni:**
   ```bash
   supabase functions deploy pack-trip --project-ref <DEV>
   supabase functions deploy item-metadata --project-ref <DEV>
   supabase functions deploy hard-delete-account --project-ref <DEV>
   supabase functions deploy tgram-cancellazioni --no-verify-jwt --project-ref <DEV>
   ```
   Esito: `supabase functions list --project-ref <DEV>` le mostra con la
   versione nuova. Annota se c'è ancora `openai-proxy` (serve al 2.7).
5. **Prova del cron senza aspettare le 03:30:**
   ```bash
   curl -s -X POST https://<DEV>.supabase.co/functions/v1/tgram-cancellazioni \
     -H "x-cron-secret: <CRON_SECRET>"
   ```
   Esito: `{"fatte":0,"rimaste":0}` (coda vuota). Senza header: 401.
6. **Prove con la build DEV** (APK dalla CI dopo il passo 1):
   - valigia AI su un viaggio nuovo: arriva, e il saldo crediti scende
     una volta sola;
   - scan di un capo;
   - viaggio verso una propria casa: compare "Ce l'hai già a [casa]" e
     "Portalo comunque" lo rimette;
   - cartolina del viaggio su un telefono piccolo: nessuna striscia
     gialla e il bottone in fondo si raggiunge scorrendo;
   - **per ultima**, con un account Google di prova (non il tuo):
     Profilo → Elimina account. Esito: si torna al login, e nel SQL editor
     `select count(*) from auth.users where email = '<email di prova>';`
     dà 0. Se l'endpoint tgram non è ancora online,
     `select * from tgram_cancellazioni_da_finire;` mostra una riga con
     quell'ID: è giusto così, la riprende il cron.
7. **Controlli per la pulizia del DB** (sia DEV sia PROD, solo lettura):
   ```sql
   select user_id, count(*) from public.ai_credit_grants
     where reason = 'promo' group by user_id having count(*) > 1;
   select id, user_id from public.ai_credit_grants
     where reason = 'promo' and code is null;
   select table_name, column_name from information_schema.columns
     where table_schema = 'public' order by table_name, ordinal_position;
   ```
   Mandami i risultati (non contengono chiavi). Da lì decidiamo se unire
   `feat/pulizia-db`; in quel caso: deploy di `geocode-proxy` **prima**,
   poi la migrazione `pulizia_schema`.

## 3. Telefono: prova di fluidità

Attenzione: sostituisce la PackLog Dev sul telefono e, se la firma è
diversa, la disinstalla (dati locali della Dev persi).

```bash
flutter drive --profile --flavor dev \
  --driver=test_driver/perf_driver.dart \
  --target=integration_test/fluidita_test.dart -d <id del telefono>
```

Esito: `build/fluidita/<data-ora>/riassunto.tsv`. Mandamelo e lo leggo
io. `flutter devices` dà l'id.

## 4. Maestro sulla build DEV

Flussi in `.maestro/`: lanciare `05_valigia_aggiungi_tutti.yaml`, poi
rilanciare 01, 02 e 03. Prima di ogni giro guardare il saldo crediti.
Il 02 vuole un viaggio con valigia AI già fatta.

## 5. PROD e rilascio

Solo quando DEV è a posto:
1. `supabase link --project-ref <PROD>`, poi passi 2.1–2.4 con `<PROD>` al posto di `<DEV>` (un `CRON_SECRET` nuovo,
   diverso da quello di DEV; `project_url` con l'URL di PROD).
2. Prova 2.5 su PROD.
3. Release develop → main (la CI pubblica sul canale interno di Play).

## 6. Fuori dal computer

- Privacy e Data Safety: bozza in `privacy-dicembre-bozza.md`; si
  pubblicano insieme alla release del passo 5, non prima.
- Proposta e patch dell'API di cancellazione all'amico di tgram.
- Play Console: quante installazioni 1.1.x restano (per togliere le
  colonne `gpt_usage_*` più avanti).
