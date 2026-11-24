# Build di test "valigia" per l'app dei tester — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Una build di PackLog solo per un test chiuso del Play Store. Chi entra con il suo account Google trova già due armadi di prova e può preparare subito una valigia con l'AI. I suoi dati restano su Supabase DEV e i suoi eventi sono riconoscibili.

**Architecture:** Tutto è acceso da due flag di compilazione (`DEMO_WARDROBE`, `BUILD_CHANNEL`), spenti di default: la build di produzione non cambia. Dopo il primo pull riuscito di un account senza case, un servizio piccolo (`DemoWardrobeSeeder`) crea due case con gli armadi del banco, presi da due asset JSON. Un workflow manuale compila il flavor `prod` (stesso pacchetto del Play Store) puntato a Supabase DEV e lo carica in una traccia di test chiuso dedicata.

**Tech Stack:** Flutter 3.38.5 (CI; in locale `source /srv/claude/workspaces/.strumenti/flutter338.sh`), Riverpod, Drift, mocktail, GitHub Actions, `r0adkll/upload-google-play`.

**Spec:** nessun documento a parte. Le decisioni prese con Davide il 24 nov 2026 sono la sezione qui sotto e valgono come spec.

## Decisioni (la spec)

1. **Login:** quello di sempre, con Google. Niente account condiviso né login finto.
2. **Armadi di prova:** due case, `Marco's home (for men)` (da `wardrobe_mediterraneo.json` del banco, 139 capi) e `Giulia's home (for women)` (da `wardrobe_femminile.json`, 127 capi). Sono gli armadi su cui è tarato il generatore. Il tester sceglie la casa nel foglio "Da quale casa prendi i vestiti".
   **Nomi dei capi in inglese** (decisione di Davide del 24 nov: molti tester non sono italiani). Si traducono sia `name` sia il campo `name` dentro `ai_metadata`; gli altri campi della scheda restano identici al banco.
3. **Quando si creano:** dopo il primo pull riuscito, solo se l'account non ha nessuna casa. Mai due volte per lo stesso account sullo stesso telefono.
4. **Dove vanno i dati:** su Supabase DEV. La build usa i segreti `DEV_SUPABASE_URL` e `DEV_SUPABASE_ANON_KEY`.
5. **Riconoscibilità:**
   - analytics: proprietà di sessione `build_channel: "test"` su tutti gli eventi;
   - Sentry: environment `test`.
6. **Play Store:**
   - flavor `prod`, pacchetto `com.davidetarsi.packlog`;
   - traccia di test chiuso `valigia-test`;
   - versionCode `10000 + numero dell'esecuzione del workflow`, una fascia separata da quella di produzione (oggi 10). Così non tocca la numerazione delle release.
7. **Produzione invariata:** senza i flag, il seeder non parte e l'analytics non cambia. Gli asset dei due armadi restano nell'app (circa 100 KB) ma non vengono usati.

## Global Constraints

- Flag di compilazione: `bool.fromEnvironment('DEMO_WARDROBE', defaultValue: false)` e `String.fromEnvironment('BUILD_CHANNEL', defaultValue: '')`, in `lib/shared/config/app_config.dart` accanto agli altri.
- Nomi delle case: esattamente `Marco's home (for men)` e `Giulia's home (for women)` (decisione di Davide: in inglese, con chiaro per chi è ciascuna). Nessun codice da inserire: gli armadi si creano da soli al primo accesso. La prima è `isPrimary: true`, la seconda no.
- Nomi dei capi negli asset: in inglese (es. `T-shirt bianca` → `White T-shirt`).
- Aggiornamento del 24 nov, dopo la revisione finale (decisioni di Davide):
  - il generatore riconosce le parole inglesi (ramo dell'app `feat/generatore-nomi-inglesi`, banco `feat/nomi-inglesi`): va deployato `pack-trip` su DEV prima del test, altrimenti collant, reggiseni, canottiera e capi `linen`/`summer` vengono trattati male;
  - gli asset ora nascono dagli armadi inglesi del banco (`wardrobe_*_en.json`) con quantità vere per intimo e capi di base (boxer, slip e calzini 7, reggiseni 2, collant 3, T-shirt bianca 3, alcune T-shirt, canotte, camicie e jeans 2).
- Chiave SharedPreferences: `demo_wardrobe_seeded_<userId>`.
- Nessun testo nuovo per l'utente oltre ai nomi delle due case.
- I file `docs/` si aggiungono con `git add -f`. Non committare `analysis_options.yaml` né `pubspec.lock` modificati dall'ambiente.
- UI: solo DS e componenti esistenti. Questo piano non aggiunge schermate.

## Review Focus

1. **Tester che reinstalla o cambia telefono:** le sue case arrivano col pull, quindi nessun secondo armadio. Test in Task 3 ("case già presenti").
2. **Pull non ancora finito al primo avvio:** se gli armadi si creassero prima, arriverebbero doppi. Il seeder parte solo dal trigger di fine pull. Test in Task 4 ("non parte prima del trigger").
3. **Build di produzione:** non deve mai creare armadi. Test in Task 4 ("flag spento").
4. **Due trigger ravvicinati:** l'armadio si crea una volta sola. Test in Task 3 ("due chiamate insieme").
5. **Un errore del seeder:** non deve rompere l'accesso né la sincronizzazione. Test in Task 4 ("errore inghiottito").

---

### Task 1: Flag di build, canale nell'analytics, environment di Sentry

**Files:**
- Modify: `lib/shared/config/app_config.dart` (due costanti nuove)
- Modify: `lib/core/analytics/analytics_service.dart:55-73` (`buildChannel` come `appVersion`)
- Modify: `lib/bootstrap.dart` (imposta `analytics.buildChannel`; environment di Sentry)
- Test: `test/core/analytics/analytics_service_test.dart`

**Interfaces:**
- Produces:
  - `AppConfig.demoWardrobe` (`bool`) e `AppConfig.buildChannel` (`String`).
  - `set buildChannel(String value)` su `AppAnalyticsService`.
  - `@visibleForTesting Map<String, dynamic> get sessionContext` (oggi `_sessionContext`).

- [ ] **Step 1: Test che falliscono** in `analytics_service_test.dart`:
  - `sessionContext senza canale non ha build_channel`: `expect(service.sessionContext.containsKey('build_channel'), isFalse)`;
  - `sessionContext con canale test`: dopo `service.buildChannel = 'test'` → `expect(service.sessionContext['build_channel'], 'test')`;
  - `canale vuoto resta fuori`: `service.buildChannel = ''` → nessuna chiave.
- [ ] **Step 2:** `flutter test test/core/analytics/analytics_service_test.dart` → FAIL (`buildChannel`/`sessionContext` non definiti).
- [ ] **Step 3: Implementare.**
  - Il campo segue lo schema di `_appVersion`; nel contesto `if (_buildChannel?.isNotEmpty ?? false) 'build_channel': _buildChannel`.
  - In `bootstrap.dart`, dove si imposta `appVersion` (riga ~166): `if (AppConfig.buildChannel.isNotEmpty) analytics.buildChannel = AppConfig.buildChannel;`.
  - Nell'init di Sentry: `options.environment = AppConfig.buildChannel.isNotEmpty ? AppConfig.buildChannel : _currentEnvironment.name;`.
- [ ] **Step 4:** stesso comando → PASS; `flutter analyze` → `No issues found!`.
- [ ] **Step 5: Commit** `feat(test-build): flag di build e canale negli eventi`.

### Task 2: I due armadi di prova come asset

**Files:**
- Create: `assets/demo/armadio_marco.json`, `assets/demo/armadio_giulia.json`
- Create: `lib/features/demo/demo_wardrobe.dart`
- Modify: `pubspec.yaml` (`assets/demo/` fra gli asset)
- Test: `test/features/demo/demo_wardrobe_test.dart`

**Interfaces:**
- Produces:
  - `typedef DemoItem = ({String name, int quantity, String aiMetadata});`
  - `List<DemoItem> parseDemoWardrobe(String json)`: lista di oggetti `{name, quantity, ai_metadata}`; `quantity` assente o < 1 vale 1; voci senza `name` o senza `ai_metadata` scartate.
  - `const kDemoWardrobes = [(name: "Marco's home (for men)", asset: 'assets/demo/armadio_marco.json'), (name: "Giulia's home (for women)", asset: 'assets/demo/armadio_giulia.json')];`

- [ ] **Step 1: Creare i due asset** dal banco (`/srv/claude/workspaces/AI-checklist-test-script/wardrobe_mediterraneo.json` → `armadio_marco.json`, `wardrobe_femminile.json` → `armadio_giulia.json`). Per ogni voce si tengono solo `name`, `quantity` e `ai_metadata` (stringa JSON). Si tolgono `id` e `house_id`. `name` e il `name` dentro `ai_metadata` diventano inglesi, con una tabella di traduzione scritta a mano nello script; gli altri campi restano identici. Si fa con uno script Python una tantum, che non va committato.
- [ ] **Step 2: Test che falliscono:**
  - `parseDemoWardrobe` su un JSON di prova con 3 voci, una senza `ai_metadata` e una con `quantity: 0` → 2 voci, `quantity` 1;
  - `gli asset veri si leggono` (con `rootBundle.loadString` in `TestWidgetsFlutterBinding`): Marco 139 voci, Giulia 127. Ogni `aiMetadata` decodifica a una mappa con `category` fra `Upper Body`, `Lower Body`, `Full Body`, `Outerwear`, `Shoes`, `Accessory`, `Essentials`, `Not Clothing`, e con `name` uguale al `name` della voce.
- [ ] **Step 3:** `flutter test test/features/demo/demo_wardrobe_test.dart` → FAIL.
- [ ] **Step 4:** implementare `parseDemoWardrobe` e `kDemoWardrobes`; aggiungere `assets/demo/` a `pubspec.yaml`.
- [ ] **Step 5:** test → PASS. Commit `feat(test-build): armadi di prova del banco come asset`.

### Task 3: `DemoWardrobeSeeder`

**Files:**
- Create: `lib/features/demo/demo_wardrobe_seeder.dart` (classe + provider `demoWardrobeSeederProvider`)
- Test: `test/features/demo/demo_wardrobe_seeder_test.dart`

**Interfaces:**
- Consumes: `parseDemoWardrobe`, `kDemoWardrobes` (Task 2); `HouseRepository.createHouseWithItems(HouseModel, List<ItemModel>)` e `getAllHouses()`; `aiItemCategory(String category, {String? appCategory})`.
- Produces:
  - `class DemoWardrobeSeeder` con costruttore `({required HouseRepository houses, required Future<String> Function(String asset) loadAsset, Future<SharedPreferences>? prefs, DateTime Function()? now})`.
  - `Future<bool> seedIfNeeded(String userId)`: true se ha creato gli armadi.
  - `@Riverpod(keepAlive: true) DemoWardrobeSeeder demoWardrobeSeeder(Ref ref)`.

Regole:
- Chiave `demo_wardrobe_seeded_<userId>` già impostata → false.
- `getAllHouses()` non vuoto → imposta la chiave e restituisce false.
- Altrimenti crea una casa per armadio di `kDemoWardrobes`, in ordine, con un `createHouseWithItems` per casa:
  - case con id `Uuid().v4()`;
  - oggetti con `category: aiItemCategory(meta['category'] as String)`, `quantity`, `aiMetadata` come stringa, `createdAt`/`updatedAt` = `now()`.
- Poi imposta la chiave e restituisce true.
- Una seconda chiamata mentre la prima è in corso restituisce la stessa `Future`.

- [ ] **Step 1: Test che falliscono** (repository finto in memoria, `SharedPreferences.setMockInitialValues({})`, `loadAsset` che restituisce due JSON di prova da 2 e 3 voci):
  - `account vuoto: due case con i nomi giusti` → `createHouseWithItems` chiamato 2 volte, nomi `Marco's home (for men)` e `Giulia's home (for women)`, 2 e 3 oggetti, solo la prima `isPrimary`, risultato true;
  - `case già presenti` (Review Focus 1) → nessuna creazione, risultato false, chiave impostata;
  - `seconda chiamata` → false, nessuna creazione in più;
  - `due chiamate insieme` (Review Focus 4) → `await Future.wait([s.seedIfNeeded('u1'), s.seedIfNeeded('u1')])` → 2 creazioni in tutto, non 4;
  - `un altro utente sullo stesso telefono` → `u2` dopo `u1`, con repository di nuovo vuoto → crea di nuovo;
  - `errore nella seconda casa` → l'eccezione sale e la chiave **non** è impostata.
- [ ] **Step 2:** `flutter test test/features/demo/demo_wardrobe_seeder_test.dart` → FAIL.
- [ ] **Step 3:** implementare. Poi `dart run build_runner build --delete-conflicting-outputs` per il provider.
- [ ] **Step 4:** test → PASS; `flutter analyze` pulito.
- [ ] **Step 5: Commit** `feat(test-build): armadi di prova creati dopo il primo pull`.

### Task 4: Avvio dal trigger di fine pull in `AuthNotifier`

**Files:**
- Modify: `lib/core/auth/auth_provider.dart:38-46` (listener di `syncTriggerProvider`)
- Create: provider `demoWardrobeEnabledProvider` (`bool`, valore `AppConfig.demoWardrobe`) in `demo_wardrobe_seeder.dart`
- Test: `test/core/auth/auth_provider_test.dart`

**Interfaces:**
- Consumes: `demoWardrobeSeederProvider`, `seedIfNeeded(String userId)` (Task 3).
- Produces: `@Riverpod(keepAlive: true) bool demoWardrobeEnabled(Ref ref) => AppConfig.demoWardrobe;`, sovrascrivibile nei test.

Regole:
- Nel listener già esistente, accanto a `_backfillItemMetadata`: se `ref.read(demoWardrobeEnabledProvider)` vale true, lancia `unawaited(_seedDemoWardrobe(context))`.
- `_seedDemoWardrobe` usa la stessa guardia `isCurrent()` di `_backfillItemMetadata`.
- Se il seeder restituisce true: `ref.invalidate(houseNotifierProvider)` e `orchestrator.requestSync()`.
- Ogni eccezione finisce in `debugPrint` e basta.

- [ ] **Step 1: Test che falliscono** (seeder finto con mocktail):
  - `flag spento: mai chiamato` (Review Focus 3) → incremento di `syncTriggerProvider` con utente autenticato, `verifyNever(seedIfNeeded)`;
  - `flag acceso: chiamato dopo il pull` → `verify(seedIfNeeded('user-1')).called(1)`;
  - `non parte prima del trigger` (Review Focus 2) → utente autenticato senza incremento: `verifyNever`;
  - `errore inghiottito` (Review Focus 5) → il seeder lancia; lo stato resta `Authenticated` e nessuna eccezione esce dal test.
- [ ] **Step 2:** `flutter test test/core/auth/auth_provider_test.dart` → FAIL.
- [ ] **Step 3:** implementare e rigenerare il codice.
- [ ] **Step 4:** test → PASS. Suite intera: `flutter test --reporter compact` → `All tests passed!`.
- [ ] **Step 5: Commit** `feat(test-build): gli armadi di prova partono dopo il primo pull`.

### Task 5: Workflow `release_test.yml`

**Files:**
- Create: `.github/workflows/release_test.yml`

Contenuto:
- `on: workflow_dispatch` con input `ref` (default `develop`).
- Stessi passi di `release_prod.yml`: checkout del `ref`, Java 17, Flutter `3.38.5`, keystore dai segreti, controllo di `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON`.
- Build: `flutter build appbundle --flavor prod --target lib/main_prod.dart --release --build-number=$((10000 + GITHUB_RUN_NUMBER))`, con:
  - `SUPABASE_URL=${{ secrets.DEV_SUPABASE_URL }}`, `SUPABASE_ANON_KEY=${{ secrets.DEV_SUPABASE_ANON_KEY }}`;
  - `SENTRY_DSN`, `AMPLITUDE_API_KEY`, `GOOGLE_WEB_CLIENT_ID`, `TGRAM_API_KEY` come in prod;
  - `--dart-define=DEMO_WARDROBE=true --dart-define=BUILD_CHANNEL=test`.
- Upload con `r0adkll/upload-google-play` allo stesso SHA usato da `release_prod.yml`: `packageName: com.davidetarsi.packlog`, `tracks: valigia-test`, `status: completed`, senza `whatsNewDirectory`.
- Niente APK, niente rilascio GitHub, niente bump di `pubspec.yaml`.

- [ ] **Step 1:** scrivere il workflow.
- [ ] **Step 2:** `python3 -c "import yaml,sys; yaml.safe_load(open('.github/workflows/release_test.yml'))"` → nessun errore. Controllare a mano che non compaiano `secrets.SUPABASE_URL` né `secrets.SUPABASE_ANON_KEY` (quelli di PROD): `grep -n "secrets.SUPABASE_" .github/workflows/release_test.yml` → nessuna riga.
- [ ] **Step 3: Commit** `ci(test-build): build di test chiuso puntata a DEV con gli armadi di prova`.

---

## Passi a mano (Davide), prima del primo lancio del workflow

0. **Chi NON mettere fra i tester:** il tuo account e chiunque usi già l'app vera. La build di test ha un numero di versione più alto di quella pubblica (da 10000 in su), quindi chi la riceve **non riceve più gli aggiornamenti normali** finché non disinstalla. In più punta a Supabase DEV: entrando con Google, l'app cancella dal telefono i dati locali dell'account di produzione, e le modifiche non ancora sincronizzate andrebbero perse. Per tornare all'app pubblica il tester deve disinstallare e reinstallare dal Play Store.
1. **Play Console:** creare la traccia di test chiuso `valigia-test`. Il nome deve essere identico, perché l'upload lo cerca. Poi aggiungere la lista dei tester o il gruppo Google indicato dall'app dei tester.
2. **Google Sign-In su DEV:** in Supabase DEV → Authentication → Providers → Google, gli "Authorized Client IDs" devono essere gli stessi di PROD. Lì c'è il client web `GOOGLE_WEB_CLIENT_ID`, e serve perché la build ha il pacchetto di produzione firmato da Play. Senza, il login fallisce.
3. **Tetti AI su DEV:** in `public.app_config` di DEV, per esempio 10 valigie al giorno e un tetto mensile basso. Le chiavi sono le stesse lette da `tetto(...)` in `_shared/servizi.ts`. Serve a tenere la spesa prevedibile.
4. **Funzioni e migrazioni su DEV aggiornate** come per la build dev: `supabase db push`, deploy delle funzioni.
5. **Lancio:** GitHub → Actions → `release_test` → Run workflow, con ref `develop` (o un ramo).
6. **Modulo per i feedback:** un Google Form con le domande del compito. Il link va nel testo per l'app dei tester.
7. **A fine test:**
   - togliere i tester dalla traccia, o metterla in pausa;
   - cancellare dal progetto DEV gli account dei tester (dashboard → Authentication), che si portano dietro i loro dati.

## Testo del compito per l'app dei tester

Deciso il 24 nov: **un viaggio fisso uguale per tutti** (confronto: più persone giudicano la stessa valigia) **più un viaggio libero** (sorprese fuori dal pool del banco). Le date del viaggio fisso vanno aggiornate al momento del lancio: devono cadere entro 14 giorni, per avere la previsione vera.

> **PackLog: let AI pack your suitcase (15 minutes)**
>
> PackLog packs your suitcase based on the weather at your destination and the clothes you own. You don't need to add any clothes: two wardrobes are loaded for you automatically. The app follows your phone's language (English or Italian); the names below are the English ones.
>
> **1. Install and sign in**
> - Install the app from the test link and open it.
> - You'll see three intro screens: tap "Skip" (or "Next" until "Get started").
> - Tap "Sign in with Google" and pick your account.
> - Wait a few seconds: two homes with clothes are added to your account, "Marco's home (for men)" and "Giulia's home (for women)".
>
> **2. Trip 1 (the same for everyone): Lisbon**
> - The app opens on "Where are you going?". Tap the field, type "Lisbon" and pick "Lisbon, Portugal" from the suggestions.
> - Tap "When?" and choose from [date] to [date].
> - Leave the trip name as it is and tap "Pack with AI".
> - On the "AI packing list" page answer the questions:
>   - "What will you do?": tap "Cities and museums" and "Sea";
>   - "Where you sleep": "Hotel";
>   - leave "There is a washing machine" off;
>   - "Which home do you take clothes from": "Marco's home (for men)";
>   - "Which luggage are you taking": leave it as it is.
> - Tap "Pack the suitcase". On "Packing your suitcase" wait about 10 seconds and don't close the app.
>
> **3. Look at the suitcase**
> - Scroll through the whole list and take screenshots of it.
> - Tap "What's missing for this trip" and take a screenshot.
> - Optional: tap any item to see "Why it's in the suitcase".
>
> **4. Trip 2 (your choice)**
> - Go back to the main screen, tap "Create" in the middle of the bottom bar, then "Trip".
> - Choose a real trip you'd like to take: any destination, any dates.
> - Tap "Pack with AI", answer the questions as you really would and choose the home that fits you.
> - Take the same screenshots as in step 3.
>
> **5. Tell us what you think**
> In the form [link], answer for each trip: what would you remove? What's missing? Was anything unclear?
>
> Optional: edit the suitcases the way you really would (remove, add, change quantities).
