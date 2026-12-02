# Valigia AI: "Aggiungi tutti" e foglio della voce più lineare

Disegno del 2 dicembre 2026, deciso con Davide in chat. Base: `develop` con #134, #137, #138 e `fix/indietro-revisione`.

## Perché

Il bisogno di chi scarica l'app è uno: *devo fare la valigia per questo viaggio*. Al primo avvio l'utente non ha niente salvato; la valigia AI arriva con importanti e suggeriti, ma oggi ogni voce va decisa una per una (riempirla con le proprie cose, "da comprare" o la X) e gli importanti bloccano la lista da spuntare. Con 20 voci sono decine di tocchi prima di avere una valigia usabile.

Obiettivo: in pochi minuti e con meno tocchi possibili una valigia utilizzabile. La personalizzazione resta, ma non è più l'unica strada.

## Principio

**Accetta tutto, poi sostituisci.** I suggerimenti di PackLog sono già una valigia valida; si personalizza solo quello che si vuole, quando si vuole.

**Le tue cose nei tuoi viaggi** (regola dell'app, ribadita da Davide): ciò che entra in un viaggio è sempre un oggetto vero di una casa. Niente oggetti che vivono solo nel viaggio.

## Fatti del codice su cui poggia

- Al primo avvio non si crea una casa: dopo il login si va a "Dove vai?". La casa nasce nel foglio della valigia AI (`ai_packing_sheet.dart`, `_finish`): senza case ne crea una principale. Quindi a valigia generata `trip.aiResult.houseId` esiste sempre.
- Riempire una voce oggi crea l'oggetto in quella casa e lo mette nel viaggio (`slot_fill_flow.dart`, `onFill`); la voce registra `addedItems` e cala `remaining`. A `remaining == 0` la voce è `fulfilled`: esce da "Cosa manca" e l'oggetto compare in valigia come oggetto dell'utente.
- `aiPackingResult` è JSON in una colonna di testo: un campo nuovo su `AiSlot` con default non richiede migrazioni né su Drift né su Supabase.

## Cosa si costruisce

### 1. "Aggiungi tutti" nella pagina "Cosa manca"

- **CTA fissa in fondo** alla pagina (`/trips/:id/needs`), come "Fatto" nel dettaglio del viaggio: *"+ Aggiungi tutti (14)"*. L'utente prima vede le voci, decide, poi trova l'azione in fondo (scelta di Davide). Visibile solo se c'è almeno una voce aperta proposta (importante o utile, `isSuggested`). Le voci "da comprare" non sono incluse.
- Il numero scende mentre l'utente personalizza: chi vuole mettere le sue cose in 4 voci le riempie, poi "Aggiungi tutti (10)" copre il resto. È la risposta al caso "10 così, 10 personalizzati" senza un bottone su ogni card.
- Tocco → dialog di conferma DS: titolo *"Aggiungi 14 oggetti suggeriti da PackLog?"*, testo *"Li salviamo nella tua casa e in questa valigia. Potrai sostituirli con le tue cose quando vuoi."*, Annulla / Aggiungi. **N conta le voci**, non i pezzi ("Calzini ×5" vale 1).
- Conferma → per ogni voce inclusa, in un'unica modifica del viaggio:
  - crea nella casa della valigia un oggetto con nome = `slot.name`, categoria = `slot.category`, quantità = `slot.remaining`;
  - lo aggiunge al viaggio e alla voce (`addedItems`), `remaining` a 0;
  - registra l'id in un campo nuovo della voce: `suggestedItemIds` (lista, default vuota), che segna gli oggetti nati da un suggerimento.
- Dopo: la pagina torna da sola al dettaglio del viaggio con l'avviso *"14 oggetti aggiunti alla tua casa e alla valigia"* (scelta mia, vista nel prototipo); "Cosa manca" è vuota, la testata passa a "N di M in valigia" e si spunta subito.
- Errore a metà: la scrittura del viaggio è una sola; gli oggetti creati nella casa senza viaggio aggiornato si tolgono. Messaggio d'errore DS esistente con Riprova.

### 2. Il foglio della voce, una strada sola dall'alto in basso

Il foglio che si apre toccando una voce aperta (bottone "Aggiungi il tuo" di un importante o la riga di un suggerito) diventa:

```
Calzini ×5                                   ✕
Hai già qualcosa di simile? Scrivilo qui: lo salviamo
nella tua casa e in questo viaggio.
( Es. 2 t-shirt nere                     ↑ )
  ↳ mentre scrivi: Dal tuo armadio, i tuoi oggetti che corrispondono
Già messi: Calzini neri ×3
───────────────
[      ✦ Accetta il suggerimento       ]   tonale
[          Segna da comprare           ]   con bordo
```

- **Un campo solo**: è il Rapid Fire di oggi, identico (pillola alta 50, bordo grigio `outlineVariant`, arancio solo sulla freccia d'invio). Mentre si scrive, sotto compaiono gli oggetti della casa che corrispondono (tocco = si mettono). Invio crea l'oggetto nuovo. Sparisce la ricerca separata dietro "Cerca nell'inventario". Con la casa vuota resta solo il campo.
- **Il foglio si apre senza tastiera** (oggi `autofocus: true`): chi vuole solo accettare vede subito i bottoni; chi vuole scrivere tocca il campo.
- **Un testo d'aiuto** invece dei due di oggi: *"Hai già qualcosa di simile? Scrivilo qui: lo salviamo nella tua casa e in questo viaggio."* Neutro rispetto a genere e numero della voce.
- **In fondo due bottoni impilati, a tutta larghezza, nessuno arancione**, ognuno su una riga:
  - **"✦ Accetta il suggerimento"** (tonale): fa per questa voce quello che "Aggiungi tutti" fa per tutte (oggetto con il nome della voce per le copie rimaste, segnato in `suggestedItemIds`) e chiude il foglio con l'avviso *"In valigia e nella tua casa: Calzini"*;
  - **"Segna da comprare"** (con bordo), nascosto se la voce è già da comprare.
- **Regola dei testi dei bottoni** (Davide): un verbo che dice cosa succede. Per questo "Da comprare" diventa **"Segna da comprare"** anche sulle card importanti di "Cosa manca". "Il suggerimento" e non "il suggerito/quello di PackLog": è un nome, vale per ogni voce.
- Copie a metà: se l'utente mette 3 calzini su 5, la voce resta aperta con 2; "Accetta il suggerimento" copre le 2 rimaste.
- Le card restano senza bottone "Aggiungi" (si confonderebbe con "aggiungi il tuo"; con "Aggiungi tutti" in fondo accettare una voce sola è un caso raro).

### 3. Personalizzare un oggetto nato da un suggerimento

Dopo "Aggiungi tutti" le voci sono in valigia: si personalizza toccando l'oggetto in valigia. Il foglio dell'oggetto (`ai_pack_item_sheet.dart`), **solo per gli oggetti in `suggestedItemIds`**, aggiunge:

- **il nome modificabile**: scrivere "Calzini neri da trekking" rinomina lo stesso oggetto, nella casa e nel viaggio. Resta un oggetto solo, niente doppioni. È il caso tipico di chi parte da zero;
- **"Scegli dal tuo armadio"**, se la casa ha altri oggetti della stessa categoria: scegliere "K-Way blu" mette quello nel viaggio al posto del generico, e il generico **si toglie anche dalla casa** se non è in nessun altro viaggio (scelta A di Davide). Avviso DS con **Annulla**: *"Giacca impermeabile tolta dalla casa"*; Annulla rimette tutto com'era.

Dopo una rinomina l'oggetto smette di essere un generico (esce da `suggestedItemIds`): è roba dell'utente.

## Fuori

- Niente oggetti solo nel viaggio.
- Nessun cambio a generazione, crediti, prompt o Edge Functions.
- Nessuna migrazione.
- La pagina "Cosa manca" non cambia aspetto oltre alla CTA in fondo e a "Segna da comprare".

## Vincoli

- Solo componenti DS, token del tema, stringhe it/en in `assets/translations` (`ui-design-system`, memoria "UI: DS e componenti semplici"). Widget piccoli a una responsabilità.
- Doppio tocco: i bottoni nuovi sono DS, quindi già protetti da `TapGuard`.
- Offline: tutto passa dalle scritture locali di oggi (Drift), la sync segue come per una voce riempita a mano.
- Analytics: un evento `suggestions_added_all` con il numero di voci, e `suggestion_accepted` per "Accetta il suggerimento", nel catalogo esistente.

## Prototipo

Navigabile, approvato da Davide il 2 dicembre: https://claude.ai/artifact/XaoWHWreXNDh8KkcdAxFEw (variante B del foglio). I testi nuovi del prototipo sono quelli di questo documento.

## Scelte mie (da controllare)

1. "Aggiungi tutti" esclude le voci già segnate "da comprare".
2. Dopo "Aggiungi tutti" si personalizza dalla valigia (foglio dell'oggetto), non da "Cosa manca", che è vuota.
3. "Scegli dal tuo armadio" mostra solo oggetti della stessa categoria della voce.
4. Il generico si toglie dalla casa solo se non è in altri viaggi; altrimenti resta e l'avviso non compare.
5. Il segno "nato da un suggerimento" vive nella voce (`suggestedItemIds` nel JSON del risultato), non nella tabella degli oggetti: niente migrazioni.

## Come si prova

- Test unitari della trasformazione del viaggio per "Aggiungi tutti" e "Accetta il suggerimento" (voci incluse/escluse, quantità, `suggestedItemIds`, `remaining`).
- Test di widget: bottone e dialog con il numero giusto; foglio con un campo solo e i risultati dell'armadio; rinomina; sostituzione con Annulla.
- Un flusso Maestro nuovo: utente nuovo → valigia AI → "Aggiungi tutti" → lista spuntabile.
- Suite completa verde a ogni commit.

## Ordine

Tre PR piccole verso `develop`, in quest'ordine: (1) "Aggiungi tutti" + campo `suggestedItemIds`; (2) foglio della voce; (3) personalizzazione dalla valigia.
