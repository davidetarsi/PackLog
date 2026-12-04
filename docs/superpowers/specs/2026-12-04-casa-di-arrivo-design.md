# Casa di arrivo: la valigia AI conta gli oggetti delle tue case lungo il viaggio

4 dicembre 2026. Brainstorming con Davide nella stessa giornata.

## Perché

Chi vive fra due case non deve portarsi quello che ha già dove va. È il caso del fuorisede che torna dai genitori, di chi ha la casa al mare, della coppia a distanza. Oggi la valigia AI pesca solo dall'armadio di partenza e propone tutto, anche lo spazzolino che dai genitori c'è già.

È la promessa ai fuorisede: la prova di marketing "tra due case" è ferma finché questa funzione non esiste (posizionamento, 11 novembre). Nel codice il buco è già visto: il viaggio sa quando passa da una tua casa (la meta e le tappe hanno l'id della casa), ma `pack-trip` riceve solo la casa di partenza.

## Le regole (decise da Davide)

- **Una casa è un contenitore di oggetti**, non solo un indirizzo. Se il viaggio passa da una tua casa, come meta o come una delle tappe, gli oggetti di quella casa contano.
- **Gli oggetti di una casa si possono usare da quella tappa in poi**, anche nelle tappe successive. Esempio: 10 giorni dai genitori e poi 3 in montagna. La giacca da sci che tieni dai genitori la prendi lì, quindi non parte con te.
- **Le copie contano.** Se servono 5 magliette e là ce ne sono 2, ne porti 3.
- **Il ritorno non ci riguarda.** La valigia dice cosa serve avere durante il viaggio. Cosa l'utente riporta a casa è affar suo.

In una formula, per ogni oggetto proposto:

> copie da portare = il più grande fra (copie che servono **prima** di arrivare alla prima tua casa del percorso) e (copie che servono in tutto il viaggio **meno** le copie dello stesso tipo nelle tue case lungo il percorso)

Con più case lungo il percorso vale lo stesso principio, casa per casa: quello che porti dalla partenza deve bastare fino a ogni casa, contando solo le case già raggiunte. Per ogni tipo:

> copie da portare = il più grande, per ogni tratto j (prima della prima casa, fra la prima e la seconda, …, fino alla fine), di (copie che servono dall'inizio alla fine del tratto j) − (copie nelle case raggiunte prima del tratto j)

Con una casa sola torna la formula di sopra. Esempio: genitori → Roma → casa al mare. Un capo che serve a Roma e si trova solo al mare parte con te.

Esempi:
- **Viaggio di una sola tappa, a casa dei genitori.** Prima della casa non serve niente, quindi porti solo quello che là manca.
- **Due giorni a Roma, poi i genitori.** Le magliette per Roma partono con te. Per i giorni dai genitori usi le loro.
- **Genitori e poi montagna.** Quello che serve solo in montagna e c'è dai genitori non parte.

## Cosa vede l'utente

Nella valigia c'è un gruppo nuovo, dopo gli oggetti in valigia:

```
Ce l'hai già a Casa dei genitori (4)
  T-shirt ×2          Portalo comunque
  Ciabatte            Portalo comunque
  Spazzolino          Portalo comunque
```

- Ogni riga dice cosa non parte, quante copie e in quale casa sono. Con più case, un gruppo per casa.
- **"Portalo comunque"** rimette in valigia le copie tolte, prese dall'armadio di partenza. Se la riga veniva da una voce di "Cosa manca", la voce torna in "Cosa manca" com'era.
- **Anche "Cosa manca" lo usa.** Se nella casa c'è un oggetto adatto, la voce esce da "Cosa manca" e compare in "Ce l'hai già a [casa]", invece di chiedere di comprarlo o aggiungerlo.

## Obiettivi, non obiettivi, anti-obiettivi

**Obiettivi.**
- Valigia giusta per i viaggi verso una tua casa e per quelli che ci passano, anche a più tappe.
- Si vede cosa è rimasto a casa e si può annullare con un tocco.

**Non obiettivi.**
- La valigia di ritorno e "cosa riportare".
- La valigia fatta a mano, senza AI.
- Riempire l'armadio della seconda casa: si usa quello che c'è.
- Kit della casa di arrivo: contano i suoi oggetti, i kit restano quelli della casa di partenza, come oggi.

**Anti-obiettivi.**
- Cambiare la valigia di chi non viaggia verso le sue case: deve restare identica a oggi, al byte.
- Una seconda chiamata al modello o un secondo credito.
- Lasciare a casa qualcosa che serve prima di arrivarci.
- Togliere in silenzio: ogni oggetto lasciato a casa si vede.

## Vincoli

- **Un credito, come oggi.** Il fabbisogno "prima della casa" si calcola con le stesse regole e sullo stesso testo del modello, senza chiamarlo di nuovo.
- **Le app vecchie non cambiano.** Il server applica la funzione solo se il corpo ha il campo nuovo, quindi la risposta senza quel campo resta quella di sempre.
- **Il banco è la specifica del generatore.** App e banco devono restare 888/888 sulle valigie di oggi, che non passano da case. Il passo sui capi entra anche nel banco, con gli stessi casi di prova. Il passo sui posti no, perché il banco non ha i posti.
- **Nessuna migrazione.** Il risultato sta già nel JSON `ai_packing_result` del viaggio.
- **L'operation ID non è un vincolo.** Non è ancora in develop (`feat/operazioni-ai`), ma l'impronta copre tutto il corpo, quindi include `case_lungo` da sola: questo lavoro non dipende da lì.
- Solo componenti DS e stringhe it/en; tocco singolo sui bottoni ([[feedback-tocco-singolo-ovunque]]).

## Approcci considerati

**A. Nel generatore, sul server (scelto da Davide).**
- L'app manda a `pack-trip` le tue case lungo il percorso, con la tappa a cui ci arrivi.
- Il generatore legge i loro oggetti, calcola il fabbisogno prima della casa e restituisce cosa resta là.
- È l'unico modo di fare bene le tappe miste, perché solo il generatore sa cosa serve tappa per tappa (giorni, lavatrice, attività, meteo). Si prova nel banco.
- Costa generatore, banco, app e un deploy.

**B. Nell'app, dopo la valigia.** Scartato: l'app vede solo i totali e sbaglierebbe le tappe miste. Inoltre metà della logica della valigia starebbe fuori dal generatore.

**Via di mezzo**, con il server che dà i numeri per tappa e l'app che sottrae. Scartata: costa come A e divide la logica.

## Come (deciso)

**Richiesta.** Campo facoltativo `case_lungo` in `pack-trip`:

```
case_lungo: [{ house_id, nome, dalla_tappa }]
```

- `dalla_tappa` è l'indice della prima tappa in quella casa. Per un viaggio a una sola tappa vale 0.
- L'app lo compila dal viaggio: la meta o le tappe con `house_id` di una tua casa, esclusa la casa da cui fai la valigia.

**Server.** Prima di qualunque consumo di credito:
- verifica che le case siano dell'utente;
- legge i loro oggetti, non cancellati, con lo stesso tetto di quantità dell'armadio.

**Generatore, in due passi.**
1. **Sui capi**, cioè sulla valigia del generatore, la parte che esiste anche nel banco (proposta: modulo `casa_lungo.ts` in `_shared/valigia/`).
   - Calcola la valigia dell'intero viaggio e quella di ogni tratto "fino alla casa j" con `valigiaDa`, sullo stesso testo del modello: nessuna chiamata in più.
   - **Confronto per tipo, non per oggetto.** Somma le copie dello stesso tipo nella valigia intera, nei tratti e nelle case, applica la formula e toglie le copie in eccesso dagli oggetti di quel tipo, partendo dal meno preferito.
   - Il tipo è quello della scheda AI degli oggetti delle case: stesso `sub_fine`, altrimenti stessa sottocategoria. "Other" non vale come stesso tipo. Le copie sono la `quantity` dell'oggetto.
   - **I totali si contano prima del tetto delle copie che hai a casa.** Esempio: servono 7 magliette, a casa ne hai 4 e là 2. Dalla partenza ne servono 5, ne porti 4 e "Cosa manca" ne chiede 1.
   - **I capi `in_partenza` non restano mai a casa**: li indossi per arrivarci.
   - **Prudenza (decisa da Davide il 4 dicembre).** Nei viaggi a più tappe il modello sceglie i capi per tutto il viaggio senza dire per quale tappa servono. Se il tratto prima della casa li comprende, partono con te, anche quando servirebbero solo dopo. Esempio: in Roma → genitori → montagna la giacca da sci può partire. Una regola che leghi i capi alle tappe si valuta dopo, con le misure qui sotto.
   - **Igiene per nome (decisa da Davide).**
     - I prodotti per l'igiene non hanno un tipo nella scheda AI, quindi si confrontano per nome: stessa parola principale, senza maiuscole né accenti, singolare e plurale uguali. Per esempio "Spazzolino" con "spazzolino elettrico".
     - Vale sia per i prodotti presi dall'armadio di partenza sia per le voci d'igiene di "Cosa manca".
     - Un sinonimo non riconosciuto ("dentifricio" e "pasta dentifricia") non fa danni: la voce resta dov'era.
   - **I kit di partenza seguono la stessa regola.** Un oggetto di kit che c'è già là va in "Ce l'hai già" con "Portalo comunque". L'adozione della valigia nell'app (`adopted_proposal.dart`, il massimo fra proposta e kit) deve togliere anche le copie dei kit che stanno in `gia_la`.
2. **Sui posti** di "Cosa manca", dopo `postiApp`: questa parte esiste solo in TypeScript, perché il banco non ha i posti. Se la casa copre il tipo del posto per le copie che servono dopo il suo arrivo, il posto esce da `posti` e va in `gia_la`.

**Risposta.** Campo nuovo, presente solo con `case_lungo`:

```
gia_la: [{ house_id, copie, tipo, item_ids_casa: [...], capo?: {…}, posto?: {…} }]
```

- `capi` e `posti` restano quelli già ridotti.
- `capo` è la riga di `capi` com'era prima della riduzione (`item_id` di partenza, motivo, `in_partenza`): "Portalo comunque" la rimette così com'è.
- `posto` è la voce intera com'era in `posti` (nome, livello, motivo, `aggiungi`, requisiti): "Portalo comunque" la rimette in "Cosa manca" così com'è.

**App.**
- `AiPackingResult` riceve la lista `alreadyThere`, salvata nel JSON della valigia.
- Il dettaglio del viaggio mostra il gruppo per casa con "Portalo comunque".
- Misure:
  - un evento analytics `already_there_bring_anyway` con il tipo dell'oggetto;
  - nell'evento di fine valigia (`ai_suitcase_finished`), quanti oggetti sono rimasti a casa;
  - sul server, una riga di log per ogni capo che una casa avrebbe coperto ma parte per prudenza, con il tipo.
  Servono a capire quanto sbagliamo e se vale una regola più fine sulle tappe.

## Lasciato a chi costruisce

- Come estrarre il "tratto prima" dagli argomenti del generatore (scenario, `geo.per_tappa`, meteo per tappa).
- Il caso in cui il tratto prima è vuoto (la casa è la prima tappa): il fabbisogno prima è zero, salvo i capi `in_partenza`.
- Ordine e testo esatto dei gruppi, nello stile di "Dal tuo armadio".
- Come "Portalo comunque" scrive nella valigia: con la stessa scrittura serializzata delle voci (`serializeEdit`).
- Nomi dei campi in Dart e chiavi di traduzione.

## Prove

- **Generatore (deno) e banco (python), con gli stessi casi in un file condiviso, per il passo sui capi** (i posti solo in deno):
  - una tappa a casa con copie parziali e totali;
  - Roma e poi genitori;
  - genitori e poi montagna (la giacca da sci resta);
  - capi `in_partenza`;
  - posto chiuso dalla casa;
  - oggetti della casa senza scheda AI, che non contano;
  - due case lungo il percorso (genitori → Roma → mare);
  - 7 magliette, 4 a casa, 2 là;
  - un oggetto di kit che c'è già là;
  - spazzolino dall'armadio di partenza e voce d'igiene chiusi dallo spazzolino dei genitori;
  - Roma → genitori → montagna: la giacca da sci parte per prudenza, con la riga di log.
- **888/888 invariato** su app e banco.
- **Handler:** `case_lungo` con una casa di un altro utente → 400 prima del credito; senza `case_lungo` → risposta identica a oggi.
- **App:**
  - parsing di `gia_la`;
  - corpo con `case_lungo` costruito dal viaggio (meta, tappe, casa di partenza esclusa);
  - "Portalo comunque" rimette le copie o riapre la voce, con un solo tocco.

## Rilascio (Davide)

Deploy di `pack-trip` (DEV, prova, PROD), poi la build dell'app. L'app nuova con il server vecchio non riceve `gia_la` e mostra la valigia di sempre.

## Scelte mie (da rivedere)

- Il tipo si confronta con `sub_fine` o con la sottocategoria della scheda AI; gli oggetti senza scheda non contano.
- I capi `in_partenza` non restano mai a casa.
- Kit della casa di arrivo esclusi; i kit di partenza seguono la regola.
- Confronto per tipo, totali prima del tetto delle copie, formula casa per casa con più case.
- Un gruppo per casa, dopo gli oggetti in valigia.
- Evento analytics su "Portalo comunque".
- La regola entra anche nel banco, con casi condivisi.
- Le misure: evento su "Portalo comunque", conteggio nell'evento di fine valigia, log della prudenza sul server.
