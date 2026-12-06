# Privacy e Data Safety: bozza di dicembre 2026

Parte dalla pagina pubblicata https://packlog.davidetarsi.com/privacy/
(aggiornata al 28 ottobre 2026). Qui ci sono **solo le parti che
cambiano**, con il testo nuovo pronto da incollare. Si pubblica insieme alla
release che contiene `feat/amplitude-spento` e la cancellazione nuova, non
prima: finché in PROD gira l'app vecchia, Amplitude raccoglie ancora.

Cosa cambia nell'app:
- Amplitude è spento (interruttore `AMPLITUDE_ENABLED`, spento di default):
  l'app non gli manda più niente. Il codice e la libreria restano.
- Le statistiche d'uso vanno solo a tgram-analytics, sempre con il consenso.
- "Elimina il mio account" cancella subito tutti i dati sul server in un
  colpo solo e chiede a tgram-analytics di cancellare gli eventi
  dell'utente; se tgram non risponde, si riprova ogni giorno.

## Testo nuovo

**In cima:** "Ultimo aggiornamento: [data della release] 2026".

**Punto 2, riga "Dati di utilizzo"** (sostituisce quella attuale):

> **Dati di utilizzo** (schermate e funzioni usate, eventi dell'App,
> identificativo pseudonimo dell'account): per statistiche aggregate su
> come viene usata l'App. Conservati fino a 24 mesi. Base giuridica:
> consenso, revocabile in qualsiasi momento da Profilo → About →
> Statistiche d'uso.

(Tolti "paese e città approssimativi": li aggiungeva Amplitude. Da
controllare con l'amico se tgram li ricava dall'indirizzo IP; se sì,
rimetterli.)

**Punto 4, voci Amplitude e tgram-analytics** (sostituiscono le due attuali):

> - **tgram-analytics**: statistiche d'uso aggregate, solo con il tuo
>   consenso. Riceve gli eventi dell'App con l'identificativo pseudonimo
>   dell'account. Puoi disattivarle da Profilo → About → Statistiche d'uso.
>   Quando elimini l'account, i tuoi eventi vengono cancellati anche qui.
> - **Amplitude**: usato per le statistiche d'uso fino a [data della
>   release]; dalla versione [x.y.z] l'App non gli invia più dati. I dati
>   raccolti prima restano presso Amplitude fino alla loro scadenza; puoi
>   chiederne la cancellazione a privacy@davidetarsi.com.

**Punto 7, Cancellazione** (sostituisce il paragrafo):

> Puoi eliminare l'account dall'App (Profilo → Account → Elimina il mio
> account), scrivendo a privacy@davidetarsi.com o dal modulo su
> packlog.davidetarsi.com/cancellazione. L'eliminazione dall'App cancella
> subito l'account e tutti i contenuti sincronizzati sui nostri server, e i
> dati sul tuo dispositivo. Gli eventi delle statistiche d'uso presso
> tgram-analytics vengono cancellati entro 30 giorni. I log di
> diagnostica (Sentry) scadono da soli dopo 90 giorni. I dati da
> conservare per legge restano solo per il periodo previsto.

Il resto della pagina non cambia.

## Data Safety (Play Console)

Cambia poco, perché Amplitude e tgram raccolgono lo stesso tipo di dati.

- **Attività nell'app → Interazioni con l'app**: resta "raccolto",
  facoltativo (l'utente può rifiutare), scopo "Analisi". Non condiviso
  (tgram è un fornitore che tratta per conto tuo, quindi per Play non è
  "condivisione").
- **Posizione approssimativa**: se era dichiarata solo per Amplitude
  (paese e città), si può togliere. Prima chiedi all'amico se tgram
  ricava il paese dall'IP.
- **Eliminazione dei dati**: "Gli utenti possono richiedere l'eliminazione
  dei dati" = Sì, con il link a packlog.davidetarsi.com/cancellazione. È
  già così.
- **Tutto il resto** (info personali dell'account Google, foto inviate
  all'AI ed elaborate senza conservarle, log di arresto anomalo e
  diagnostica, dati crittografati in transito): invariato.

Attenzione: la libreria `amplitude_flutter` è ancora nel pacchetto. Play
può riconoscerla dall'APK e chiedere perché Amplitude non è dichiarato. La
strada pulita è dichiarare la verità ("presente, non raccoglie dati") e,
quando decidi che tgram ti basta, togliere la dipendenza: è un ramo
piccolo, lo preparo io quando me lo chiedi.

## Da fare su tgram

- Nelle impostazioni del progetto tgram, `retention_days` a 730 (24 mesi),
  così corrisponde a quello che dice la privacy. Il server lo permette per
  progetto.
