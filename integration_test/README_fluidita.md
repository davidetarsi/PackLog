# Prova di fluidità

Misura i tempi dei fotogrammi di tre flussi dell'app sul telefono vero, in
modalità profile. Serve a confrontare prima/dopo un cambiamento (per esempio
animazioni nuove) sullo stesso telefono.

| Flusso (nome nei risultati) | Cosa fa, da solo |
| --- | --- |
| `foglio_posti` | Viaggio "Seoul": tocca "Cosa manca", scorre la pagina dei posti, apre Magliette, cerca "T-shirt" nell'armadio, la aggiunge, chiude il foglio e torna su. |
| `kit` | Casa Milano: apre il "Kit aereo", l'editor nel foglio, tutte le pillole, sceglie una pillola, aggiunge Calzini dall'armadio, Salva, torna alla casa. |
| `attesa_valigia_ai` | "Matrimonio Giulia" → Rigenera → foglio della valigia AI. Si misura da "Prepara la valigia" fino alla valigia aperta in revisione. La risposta è finta e arriva sempre dopo 8 secondi. |

I dati sono di prova e stanno in memoria: nessun login, nessuna chiamata a
Supabase o ai modelli, nessun credito AI consumato. Il database e le
preferenze vere dell'app sul telefono non vengono letti né scritti.

## Il comando

Telefono collegato col debug USB attivo. Dalla cartella del progetto:

```bash
flutter devices   # l'id del telefono è la seconda colonna
flutter drive --profile --flavor dev \
  --driver=test_driver/perf_driver.dart \
  --target=integration_test/fluidita_test.dart \
  -d <id telefono>
```

- `--profile` è obbligatorio: in debug i tempi non valgono niente.
- `--flavor dev` serve perché l'app ha i flavor dev e prod: senza, la build
  Android non sa quale APK fare.
- Dura qualche minuto (la build, poi circa un minuto di prova). L'app si muove
  da sola: non toccare il telefono. La tastiera non compare: il testo lo scrive
  il test.

**Attenzione:** il comando installa al posto della PackLog Dev del telefono
(`com.davidetarsi.packlog.dev`) la sua versione di prova. Se la firma è
diversa da quella installata (per esempio la Dev scaricata da Play), Flutter
prima la disinstalla: i dati locali della Dev si perdono, quelli sincronizzati
tornano col login. La PackLog di produzione non viene toccata.

## Dove sono i risultati

Ogni esecuzione ha la sua cartella `build/fluidita/<data-ora>/`:

- `riassunto.tsv`: una riga per flusso con i numeri qui sotto (si apre con
  Numbers o Excel). Gli stessi numeri sono stampati alla fine del comando.
- `<flusso>.timeline_summary.json`: tutti i numeri del riassunto di Flutter.
- `<flusso>.timeline.json`: la timeline completa; si apre in
  <https://ui.perfetto.dev> per vedere quale fotogramma è lento e perché.

## Come leggere i numeri

Ogni fotogramma ha due tempi: **build** (thread UI: build, layout e paint di
Flutter, cioè il nostro codice) e **raster** (thread raster: il disegno vero,
sulla GPU; qui pesano ombre, sfocature, trasparenze). A 60 Hz un fotogramma
ha 16,7 ms: se build o raster li superano, il fotogramma salta e si vede uno
scatto.

1. **Tempo medio di build e di raster** (`build medio ms`, `raster medio ms`):
   il carico tipico. Dice se un cambiamento appesantisce tutto, ma la media
   nasconde gli scatti e comprende anche i fotogrammi tranquilli fra un gesto
   e l'altro.
2. **90° percentile** (`build 90° ms`, `raster 90° ms`): nove fotogrammi su
   dieci stanno sotto questo tempo. È il numero più stabile per i confronti.
   Il 99° e il peggiore sono i picchi (di solito il primo fotogramma di una
   pagina o di un foglio).
3. **Fotogrammi oltre 16 ms** (`build oltre 16 ms`, `raster oltre 16 ms`):
   quanti fotogrammi hanno sforato, cioè gli scatti che si vedono. L'obiettivo
   è zero o quasi; uno o due all'apertura di una pagina sono normali.

Su un telefono a 90 o 120 Hz il tempo vero per fotogramma è più corto
(11 o 8,3 ms), ma Flutter conta comunque "oltre 16 ms": lì conta di più il
90° percentile. Il confronto prima/dopo sullo stesso telefono resta valido.

## Confronto prima/dopo

1. **Stesso telefono, stesse condizioni**: in carica, risparmio energetico
   spento, animazioni di sistema a 1x (Opzioni sviluppatore), stessa frequenza
   dello schermo, altre app chiuse.
2. **Stesso commit di partenza**: "prima" è il commit da cui parte il
   cambiamento, "dopo" è lo stesso commit col cambiamento sopra. Entrambi
   devono contenere questa prova: il modo semplice è unire questa PR in
   `develop` e far partire da lì il ramo da misurare.
3. **Tre ripetizioni** per parte: lancia il comando tre volte su "prima" e tre
   su "dopo". Ogni esecuzione ha la sua cartella; rinominale (`prima-1`,
   `dopo-1`, ...) per non confonderle.
4. Per ogni flusso confronta il valore di mezzo delle tre ripetizioni di:
   90° percentile di build e raster, fotogrammi oltre 16 ms. Differenze di
   1 ms o di un paio di fotogrammi sono rumore; un peggioramento che c'è in
   tutte e tre le ripetizioni è vero.

Se il cambiamento tocca i bottoni o le pagine dei flussi, la prova può non
trovarli più: si vede senza telefono con `flutter test test/fluidita`, che
gira gli stessi passi (in `integration_test/fluidita/flussi.dart`) come test
di widget. Se un flusso fallisce sul telefono, gli altri scrivono comunque i
loro numeri.
