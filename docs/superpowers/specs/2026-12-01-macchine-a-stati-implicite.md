# Macchine a stati implicite in PackLog

Rapporto del 1° dicembre 2026, su `develop` 3759d06f più il ramo `feat/tocco-singolo`.
Obiettivo (prompt di Davide): trovare le macchine a stati implicite e scegliere la strada che migliora insieme esperienza d'uso (UX), di sviluppo (DX) e degli agenti (AX), senza rompere niente. È anche il piano del passo 2.

## Cosa conta come "macchina a stati implicita"

Un flusso che attraversa fasi (fermo, in corso, pronto, errore...) ma le tiene in variabili sparse: più `bool` che devono restare coerenti fra loro, contatori, campi nullable usati come segnale, blocchi statici. Le combinazioni impossibili (per esempio "sto salvando" e "ho finito" insieme) sono scrivibili, quindi prima o poi succedono.

Non contano gli stati di sola vista (filtro attivo, sezione aperta, tooltip già mostrato): sono indipendenti tra loro e non hanno transizioni proibite.

## Già esplicito (non si tocca)

| Zona | Dove |
|---|---|
| Valigia AI, ciclo di vita | `AiPackingRunState` in `trips/providers/ai_packing_run_provider.dart` |
| Stato pubblico della sync | `SyncRunState` in `core/sync/sync_run_state.dart` (Codex, 10 nov) |
| Login | `AuthState` |
| Meteo del viaggio | `TripWeatherPlan`, `TripWeatherState` |
| Disponibilità dell'AI | `AiAvailability` |
| Stati calcolati della valigia | `ai_packing.dart`, `trip_items_status_provider.dart` (Codex, 10 nov) |
| Doppio tocco | `TapGuard` nei componenti DS (`feat/tocco-singolo`) |

## Inventario

Punteggio: **valore** = quanto sbaglia oggi o può sbagliare (crediti, dati, schermate bloccate); **rischio** = quanto è delicato cambiarlo.

| # | Flusso | Stato oggi | Problema concreto | Valore | Rischio |
|---|---|---|---|---|---|
| 1 | **Scan AI** (`ai_input/providers/ai_import_notifier.dart`, `view/ai_results_screen.dart`, `helpers/start_ai_scan.dart`) | `AiImportState` con `isLoading` usato sia per l'analisi sia per il salvataggio, `errorMessage` e `failureReason` separati; nella schermata 7 `bool` (`_pickerOpen`, `_exitDialogOpen`, `_allowProgrammaticPop`, `_exitStarted`, `_saveRequested`, `_alreadyHereOpen`, `_onboardingTooltipShown`); un blocco statico `_activeAiScanContext` in un altro file | Non si distingue "analizzo" da "salvo"; le fasi della schermata (scelta casa, conferma uscita, già presente, salvataggio, uscita) si escludono a vicenda ma nessuno lo garantisce; il blocco globale vive fuori da Riverpod | Alto (crediti, capi salvati) | Medio |
| 2 | **Attesa della valigia** (`trips/view/ai_packing_wait_screen.dart`, `view/widgets/wait/wait_step_sequence.dart`) | `_leaving`, `_loadingSteps`, `_doneTripId`, `_handoff`; nella sequenza `_lit`, `_closed`, `_arrived`, `_readDone`, `_turnDone`, `_disposed` | La sequenza dei passi è una macchina a tempo scritta a mano: l'arrivo della valigia e i tempi minimi di lettura si incrociano in 5 variabili | Medio | Medio (animazioni, già testate) |
| 3 | **Ricerca luoghi** (`shared/widgets/location_autocomplete_field.dart`) | `_debounceTimer`, `_isSearching`, `_searchError`, `_searchedQuery`, `_requestId`, `_writingChoice` | Fasi attesa / ricerca / risultati / errore / scelta in corso; la protezione dalle risposte vecchie è un contatore | Medio (usata da casa e viaggio) | Basso |
| 4 | **Editor dei kit** (`kits/view/kit_editor_screen.dart`) | `_hydrated`, `_busy`, `_errorMessage`, `_errorCanRetry` | Caricamento / pronto / salvataggio / errore con o senza riprova in 4 campi | Medio | Basso |
| 5 | **Rapid Fire** (`items/widgets/rapid_fire_input.dart`) | `_isExpanded`, `_isSubmitting`, `_copiesDismissed`, `_tipVisible`, `_forcedCategory` | Chiuso / aperto / invio in corso, più due suggerimenti; è il campo dei bug del 16 nov | Medio | Medio (usato in casa, kit, voce da riempire) |
| 6 | **Voce da riempire** (`trips/view/widgets/slots/slot_fill_sheet.dart`) | `_pendingFills` (contatore), `_saving`, "completata" ricavata | Scritture in volo contate a mano; chiusura automatica a fine copie | Medio | Medio |
| 7 | **Spostamento in blocco** (`items/view/bulk_move_sheet.dart`) | `_isLoadingSpaces`, `_isFinishing` | Due fasi che si escludono | Basso | Basso |
| 8 | **Consenso** (`core/consent/consent_service.dart`) | `_loaded`, `_syncedRemote`, `_givenAt`, `_policyVersion` | Caricato / dato / sincronizzato in flag; tocca la privacy | Basso-medio | Basso |
| 9 | **Orchestratore della sync, interno** (`core/sync/sync_orchestrator.dart`) | `_running`, `_sessionReady`, `_needsRestore`, `_pullPending`, `_pushPending`, `_resetRetriesPending`, `_pendingPullUserId` | Lo stato pubblico è già esplicito; dentro restano le richieste in attesa come flag | Basso (coperto da molti test, anche le sequenze casuali) | Alto |
| 10 | **Operazioni AI lato server** | nessun identificativo di operazione | Un retry dopo una risposta persa consuma due crediti; il rimborso non è idempotente (`docs/superpowers/specs/2026-11-10-backend-operation-state.md`) | Alto | Alto (migrazione, DEV) |

Fuori dall'elenco, con motivo: i moduli con solo `_isSaving` (casa, spazio, bagaglio, valigia a mano): `TapGuard` copre già il doppio invio e una macchina a stati aggiungerebbe solo codice. Gli stati di vista di `house_detail_screen` (filtro, ricerca, Rapid Fire aperto) e di `already_here_sheet`: indipendenti, senza transizioni proibite.

## La decisione

**Rendere esplicite le macchine a stati solo nei flussi 1-8, con lo stesso schema, una PR per flusso; il 9 resta com'è; il 10 è il passo 3 del piano, con Davide.**

Lo schema, uguale per tutti (è quello che già usano `AiPackingRunState` e `SyncRunState`):

1. una `sealed class` per le fasi, con i dati che valgono solo in quella fase dentro la fase stessa (per esempio il progresso dell'analisi solo in `Analyzing`);
2. una funzione pura di transizione (stato + evento → stato nuovo) nel provider o nello `State`, senza `BuildContext`: si testa con test unitari, una riga per transizione permessa e una per quelle proibite;
3. la vista legge la fase con uno `switch` esaustivo: aggiungere una fase senza gestirla non compila;
4. l'interfaccia verso l'esterno non cambia (stessi parametri dei widget, stessi metodi pubblici del provider), così i chiamanti e i test esistenti restano validi.

Perché alza tutte e tre:

- **UX:** le combinazioni impossibili spariscono (salvare durante l'analisi, uscire mentre si salva, due fogli insieme); ogni fase ha la sua schermata e il suo errore con "Riprova".
- **DX:** un flusso si legge da un file solo; le transizioni si testano senza montare la schermata; il compilatore segnala le fasi dimenticate.
- **AX:** un agente vede l'elenco finito di fasi e di passaggi invece di ricostruirlo da 7 variabili; i test unitari delle transizioni gli dicono subito se ha rotto qualcosa.

## Come non rompere niente

Per ogni flusso, in quest'ordine:

1. **Test di caratterizzazione** sul comportamento di oggi, prima di toccare il codice (quelli che mancano).
2. Introduzione della `sealed class` e della funzione di transizione **accanto** ai campi vecchi, poi passaggio della vista, poi rimozione dei campi vecchi: tre commit, suite verde a ogni commit.
3. Suite completa + analisi; per scan e valigia anche i flussi Maestro 02 e 03 sul Mac di Davide.
4. Nessun cambio di testi, aspetto o comportamento voluto: se un test di caratterizzazione mostra un bug, lo si segnala a Davide e si corregge in un commit separato.

## Ordine di lavoro

1. **Scan AI** (#1): valore più alto, tocca crediti e capi salvati.
2. **Editor dei kit** (#4) e **ricerca luoghi** (#3): piccoli, rischio basso, fissano lo schema.
3. **Voce da riempire** (#6) e **Rapid Fire** (#5).
4. **Attesa della valigia** (#2).
5. **Spostamento in blocco** (#7) e **consenso** (#8).
6. Passo 3 del piano: identificativo di operazione lato server (#10), con migrazione e prove su DEV insieme a Davide.

Il ramo dello scan parte da `feat/tocco-singolo`, perché ne tocca gli stessi file (`ai_results_screen.dart`, `ai_result_card.dart`): va unito dopo.
