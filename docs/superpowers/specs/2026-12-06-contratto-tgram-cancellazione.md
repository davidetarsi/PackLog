# Contratto: cancellazione dati utente su tgram-analytics

Per la funzione Supabase `hard-delete-account` di PackLog.

> **Stato:** l'endpoint esiste solo nel ramo locale `feat/cancella-utente`
> del clone `/srv/claude/workspaces/tgram-server`. Non c'è finché l'amico non
> unisce la PR e non la pubblica sul servizio ospitato
> (`https://api.tgram-analytics.com`). Fino ad allora la chiamata risponde 404.

## Richiesta

| | |
|---|---|
| URL | `https://api.tgram-analytics.com/api/v1/user-data/delete` |
| Metodo | `POST` |
| Header | `Authorization: Bearer <TGA_SERVER_KEY>` |
| | `Content-Type: application/json` |
| Corpo | `{"user_id": "<id utente Supabase>"}` |

- `user_id`: lo stesso `user.id` (UUID di `auth.users`) che `hard-delete-account`
  ha già in mano. L'app lo manda a tgram con `TGA.identify(sessionId,
  {'user_id': userId, ...})` (`analytics_service.dart`, `identifyUser`), quindi
  la chiave è proprio `user_id`, che è anche il default del server.
- `property`: facoltativo, default `"user_id"`. PackLog non deve passarlo.
- L'ID va nel corpo e non nell'URL, così non finisce nei log di accesso.

## Chiave

- `TGA_SERVER_KEY` è una chiave segreta di progetto (`srv_` + 64 caratteri
  esadecimali). **Non** è la `proj_` che sta nell'app: con quella il server
  risponde 401.
- Si crea dal bot Telegram: `/projects` → PackLog → **Settings** →
  **🔐 Server key** → Create. Si vede una volta sola, poi viene mascherata.
  Crearne una nuova revoca la precedente.
- Va messa nei segreti Supabase, **su DEV e su PROD**:
  `supabase secrets set TGA_SERVER_KEY=srv_...`. In app non deve mai entrare.

## Risposte

| Codice | Quando | Corpo |
|---|---|---|
| **200** | sempre se la chiave è valida, anche se non c'era niente da cancellare | vedi sotto |
| 401 | header mancante, chiave sconosciuta o chiave `proj_` al posto della `srv_` | `{"detail": "..."}` + header `WWW-Authenticate: Bearer` |
| 422 | `user_id` assente o vuoto, oppure più lungo di 512 caratteri | errore di validazione FastAPI |
| 429 | troppe chiavi sbagliate dallo stesso IP (10 al secondo) | `{"detail": "Rate limit exceeded"}` |
| 413 | corpo oltre 1 MB | `{"detail": "Request body too large"}` |
| 5xx | errore del server o del database | |

Corpo della 200:

```json
{
  "status": "deleted",
  "property": "user_id",
  "events_deleted": 41,
  "pageviews_deleted": 12,
  "sessions_deleted": 3,
  "rows_deleted": 53
}
```

- `rows_deleted` = `events_deleted` + `pageviews_deleted`.
- **Idempotente.** Richiamarla dà 200 con tutti zeri. Gli zeri non sono un
  errore: l'utente può non aver mai dato il consenso alle statistiche, oppure
  i suoi dati sono già scaduti per retention.
- In caso di 5xx, 429 o errore di rete si può ritentare senza rischi. In caso
  di 401 no: la chiave è sbagliata e va sistemata a mano.

## Cosa viene cancellato

Tutte le sessioni (un avvio dell'app = una sessione, id casuale) in cui almeno
un evento ha `properties.user_id` uguale all'ID. Si cancellano sia gli eventi
custom sia i pageview, compresi quelli partiti in quella sessione *prima* del
login. Gli eventi di test vengono cancellati anche loro.

## Esempio per `hard-delete-account` (Deno)

```ts
const tgaServerKey = Deno.env.get("TGA_SERVER_KEY");

async function deleteTgramData(userId: string): Promise<number | null> {
  if (!tgaServerKey) {
    console.warn("[hard-delete] TGA_SERVER_KEY not set, tgram skipped");
    return null;
  }
  for (let attempt = 1; attempt <= 3; attempt++) {
    try {
      const res = await fetch(
        "https://api.tgram-analytics.com/api/v1/user-data/delete",
        {
          method: "POST",
          headers: {
            "Authorization": `Bearer ${tgaServerKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ user_id: userId }),
          signal: AbortSignal.timeout(10_000),
        },
      );
      if (res.ok) {
        const body = await res.json();
        return body.rows_deleted as number;
      }
      if (res.status === 401 || res.status === 422) {
        console.error("[hard-delete] tgram refused:", res.status);
        return null; // inutile ritentare
      }
    } catch (e) {
      console.error("[hard-delete] tgram call failed:", e);
    }
    await new Promise((r) => setTimeout(r, 500 * attempt));
  }
  return null;
}
```

**Da decidere (Davide):** se tgram fallisce, cosa fa la cancellazione
dell'account? Ci sono due strade:

- **(a) Si va avanti comunque e si logga.** L'utente ottiene la cancellazione
  dell'account, ma i dati tgram restano finché non scade la retention del
  progetto.
- **(b) Si salva una richiesta da ritentare.** Per esempio una riga in una
  tabella `pending_erasures` con il solo `user_id`, ripresa da un cron.

Io partirei da (a) e aggiungerei (b) solo se i fallimenti si vedono davvero.
La chiamata non dipende dall'ordine delle altre: basta la stringa `userId`,
quindi si può fare anche dopo `auth.admin.deleteUser`.
