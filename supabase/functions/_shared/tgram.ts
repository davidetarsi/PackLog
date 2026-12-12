// Cancellazione dei dati di un utente su tgram-analytics (GDPR art. 17), per
// hard-delete-account e per il cron tgram-cancellazioni. Contratto:
// docs/superpowers/specs/2026-12-06-contratto-tgram-cancellazione.md.
// Un solo tentativo: chi chiama decide se mettere l'ID in coda. Non lancia mai.

export type EsitoTgram = { ok: true; righe: number } | { ok: false; errore: string };

const SERVER_PREDEFINITO = "https://api.tgram-analytics.com";

export async function cancellaUtenteTgram(
  userId: string,
  opzioni: { fetch?: typeof fetch; timeoutMs?: number } = {},
): Promise<EsitoTgram> {
  // La chiave segreta di progetto (srv_…), mai la proj_ dell'app.
  const chiave = Deno.env.get("TGA_SERVER_KEY");
  if (!chiave) return { ok: false, errore: "TGA_SERVER_KEY mancante" };
  const server = Deno.env.get("TGA_SERVER_URL") || SERVER_PREDEFINITO;
  const chiama = opzioni.fetch ?? fetch;
  try {
    const res = await chiama(`${server}/api/v1/user-data/delete`, {
      method: "POST",
      headers: { "Authorization": `Bearer ${chiave}`, "Content-Type": "application/json" },
      // L'ID nel corpo, non nell'URL: non finisce nei log di accesso.
      body: JSON.stringify({ user_id: userId }),
      signal: AbortSignal.timeout(opzioni.timeoutMs ?? 5000),
    });
    if (!res.ok) {
      await res.body?.cancel();
      return { ok: false, errore: `HTTP ${res.status}` };
    }
    const corpo = await res.json();
    return { ok: true, righe: Number(corpo?.rows_deleted ?? 0) };
  } catch (e) {
    return { ok: false, errore: e instanceof Error ? e.message : String(e) };
  }
}
