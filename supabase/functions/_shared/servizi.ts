// Cio' che serve alle Edge Functions (pack-trip, trip-weather, item-metadata):
// risposte HTTP, utente dal JWT, limiti d'uso per utente, crediti AI,
// Open-Meteo con la cache in tabella. Il client Supabase e' passato da fuori
// (service role).
import type { Risposta, Servizi } from "./clima/meteo.ts";

// deno-lint-ignore no-explicit-any
type Db = any;

export const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function json(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

export const errore = (status: number, messaggio: string) => json(status, { error: messaggio });

/** L'utente del JWT (difesa in profondita': il gateway lo verifica gia'). */
export async function utente(db: Db, req: Request): Promise<{ id: string } | Response> {
  const h = req.headers.get("Authorization");
  if (!h) return errore(401, "Missing authorization");
  const { data: { user }, error } = await db.auth.getUser(h.startsWith("Bearer ") ? h.slice(7) : h);
  if (error || !user) return errore(401, "Invalid token");
  return { id: user.id };
}

/** Un tetto d'uso da public.app_config (scelta di prodotto: si cambia senza
 *  rifare il deploy); se la chiave manca o non e' un intero positivo, `predefinito`. */
export async function tetto(db: Db, chiave: string, predefinito: number): Promise<number> {
  const { data, error } = await db.from("app_config").select("value").eq("key", chiave).maybeSingle();
  if (error) console.error(`[app_config] ${chiave}:`, error.message);
  const n = Number(data?.value);
  return Number.isInteger(n) && n > 0 ? n : predefinito;
}

/** Un uso in piu' nella finestra scorrevole; false se il tetto e' raggiunto. */
export async function consumaUso(db: Db, userId: string, tipo: string, tetto: number,
  finestraMinuti: number): Promise<boolean | Response> {
  const { data, error } = await db.rpc("increment_usage", {
    p_user_id: userId, p_kind: tipo, p_now: new Date().toISOString(),
    p_cap: tetto, p_window_minutes: finestraMinuti,
  });
  if (error) {
    console.error(`[${tipo}] increment_usage RPC error:`, error.message, error.code);
    return errore(500, "Rate-limit check failed");
  }
  return !!data;
}

/** Da dove e' stato preso un credito AI (consume_ai_credit), da ridare con
 *  restituisciCreditoAi se la chiamata al modello fallisce. */
export type ConsumoAi = { source: "monthly" } | { source: "bonus"; grant_id: string };

/** Un credito AI (foto o valigia): prima la quota mensile, poi i crediti extra
 *  dei codici promo. null se non ne restano (-> 429). */
export async function consumaCreditoAi(db: Db, userId: string): Promise<ConsumoAi | null | Response> {
  const { data, error } = await db.rpc("consume_ai_credit", { p_user_id: userId, p_now: new Date().toISOString() });
  if (error) {
    console.error("[ai] consume_ai_credit RPC error:", error.message, error.code);
    return errore(500, "Usage check failed");
  }
  return data ?? null;
}

/** Ridà il credito di una chiamata al modello fallita. */
export async function restituisciCreditoAi(db: Db, userId: string, consumo: ConsumoAi): Promise<void> {
  const { error } = await db.rpc("refund_ai_credit", { p_user_id: userId, p_consumo: consumo });
  if (error) console.error("[ai] COUNTER_ROLLBACK_FAILED:", error.message);
}

// ── Operation ID (public.ai_operations) ─────────────────────────────────────
// Le app nuove mandano `operation_id` e lo riusano su "Riprova": la ricevuta
// fa costare un'azione al massimo un credito anche se la risposta si perde.
// Senza `operation_id` (app vecchie) si resta su consumaCreditoAi.

/** Il tipo di un'operazione con ricevuta (ai_operations.kind). */
export type TipoOperazione = "pack_trip" | "item_photo";

/** La presa in carico: piu' del tempo massimo di una Edge Function (400 s sui
 *  piani a pagamento), cosi' un tentativo vivo non viene sostituito. */
const LEASE_SECONDI = 420;

/** Quanto aspettare un altro tentativo in corso della stessa operazione prima
 *  di rispondere 409: meno del timeout dell'app (90 s la valigia, 60 s la foto
 *  con l'upload), che altrimenti scade prima. `totaleMs` e `passoMs` li
 *  cambiano le prove. */
export const attesaOperazione: {
  massimaMs: Record<TipoOperazione, number>;
  totaleMs?: number;
  passoMs: number;
} = { massimaMs: { pack_trip: 60_000, item_photo: 25_000 }, passoMs: 2_000 };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** L'operation_id del corpo: null se manca, 400 se non e' un uuid. */
export function idOperazione(b: Record<string, unknown>): string | null | Response {
  if (b.operation_id == null) return null;
  return typeof b.operation_id === "string" && UUID.test(b.operation_id)
    ? b.operation_id.toLowerCase()
    : errore(400, "'operation_id' must be a UUID");
}

/** Il JSON con le chiavi ordinate: la stessa richiesta da' sempre lo stesso testo. */
function canonica(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(canonica).join(",")}]`;
  if (v && typeof v === "object") {
    const o = v as Record<string, unknown>;
    return `{${Object.keys(o).sort().map((k) => `${JSON.stringify(k)}:${canonica(o[k])}`).join(",")}}`;
  }
  return JSON.stringify(v) ?? "null";
}

/** L'impronta della richiesta (sha256 esadecimale della forma canonica, senza
 *  l'operation_id): nella ricevuta va solo questa, mai immagini o token. */
export async function impronta(b: Record<string, unknown>): Promise<string> {
  const { operation_id: _id, ...resto } = b;
  const h = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(canonica(resto)));
  return [...new Uint8Array(h)].map((x) => x.toString(16).padStart(2, "0")).join("");
}

/** Un tentativo preso in carico, da chiudere con chiudiOperazione o fallisciOperazione. */
export type Operazione = { id: string; tentativo: number };

/** Prende in carico l'operazione (ai_operation_begin, credito compreso).
 *  Ritorna il tentativo da fare, il risultato gia' salvato ({ risultato }) o la
 *  risposta da dare: 429 crediti finiti, 410 scaduta, 422 stesso ID per un'altra
 *  richiesta, 409 un altro tentativo ancora in corso dopo l'attesa, 500. */
export async function iniziaOperazione(db: Db, userId: string, id: string, tipo: TipoOperazione,
  hash: string): Promise<Operazione | { risultato: unknown } | Response> {
  const fine = Date.now() + (attesaOperazione.totaleMs ?? attesaOperazione.massimaMs[tipo]);
  for (;;) {
    const { data, error } = await db.rpc("ai_operation_begin", {
      p_user_id: userId, p_operation_id: id, p_kind: tipo, p_request_hash: hash,
      p_now: new Date().toISOString(), p_lease_seconds: LEASE_SECONDI,
    });
    if (error) {
      console.error("[ai] ai_operation_begin RPC error:", error.message, error.code);
      return errore(500, "Usage check failed");
    }
    switch (data?.state) {
      case "started":
        return { id, tentativo: data.attempt };
      case "done":
        return { risultato: data.result };
      case "no_credit":
        return errore(429, "AI usage limit reached");
      case "expired":
        return errore(410, "Operation expired");
      case "conflict":
        return errore(422, "Operation id reused for another request");
      case "busy":
        if (Date.now() >= fine) return errore(409, "Operation in progress");
        await attesa(attesaOperazione.passoMs);
        continue;
      default:
        console.error("[ai] ai_operation_begin: stato sconosciuto", JSON.stringify(data));
        return errore(500, "Usage check failed");
    }
  }
}

/** Chiude il tentativo con il risultato, che resta per i nuovi tentativi. Su
 *  un errore riprova (tre volte in tutto): una ricevuta rimasta in corso la
 *  rimborserebbe la manutenzione, e il risultato sarebbe gratis. Un errore non
 *  toglie comunque la risposta all'utente: si scrive solo nel log. */
export async function chiudiOperazione(db: Db, userId: string, op: Operazione, risultato: unknown): Promise<void> {
  for (let n = 1; ; n++) {
    const { data, error } = await db.rpc("ai_operation_finish", {
      p_user_id: userId, p_operation_id: op.id, p_attempt: op.tentativo,
      p_result: risultato, p_now: new Date().toISOString(),
    });
    if (!error) {
      if (!data) console.warn("[ai] ai_operation_finish: tentativo superato", op.id, op.tentativo);
      return;
    }
    console.error(`[ai] ai_operation_finish RPC error (${n}/3):`, error.message);
    if (n === 3) return;
    await attesa(attesaOperazione.passoMs);
  }
}

/** Chiude il tentativo con un errore: il credito torna, una volta sola. */
export async function fallisciOperazione(db: Db, userId: string, op: Operazione): Promise<void> {
  const { error } = await db.rpc("ai_operation_fail", {
    p_user_id: userId, p_operation_id: op.id, p_attempt: op.tentativo, p_now: new Date().toISOString(),
  });
  if (error) console.error("[ai] COUNTER_ROLLBACK_FAILED:", error.message);
}

const attesa = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

/** Con una chiave commerciale Open-Meteo risponde dagli host "customer-". */
function conChiave(url: string, chiave: string | undefined): string {
  return chiave ? url.replace("https://", "https://customer-") : url;
}

/** I servizi del meteo: rete con tre tentativi sulle cadute, cache in
 *  public.weather_cache (le normali climatiche non scadono, le previsioni
 *  valgono il giorno in cui sono state chieste). */
export function serviziMeteo(db: Db, chiaveOpenMeteo?: string, fetchFn: typeof fetch = fetch): Servizi {
  return {
    async scarica(url, params): Promise<Risposta> {
      const u = new URL(conChiave(url, chiaveOpenMeteo));
      for (const [k, v] of Object.entries(params)) u.searchParams.set(k, String(v));
      if (chiaveOpenMeteo) u.searchParams.set("apikey", chiaveOpenMeteo);
      for (let n = 0; ; n++) {
        try {
          const r = await fetchFn(u, { signal: AbortSignal.timeout(30000) });
          return { status: r.status, json: () => r.json() };
        } catch (e) {
          if (n === 2) throw e;
          await attesa(1000 * (n + 1));
        }
      }
    },
    async leggiCache(chiave) {
      const { data, error } = await db.from("weather_cache").select("data").eq("key", chiave).maybeSingle();
      if (error) console.error("[meteo] cache read:", error.message);
      return data?.data ?? null;
    },
    async scriviCache(chiave, valore) {
      const { error } = await db.from("weather_cache")
        .upsert({ key: chiave, data: valore, created_at: new Date().toISOString() });
      if (error) console.error("[meteo] cache write:", error.message);
    },
    // Il servizio gira in UTC: il giorno locale del bench e quello UTC coincidono.
    oggiUtc: () => new Date().toISOString().slice(0, 10),
    oggi: () => new Date().toISOString().slice(0, 10),
    attendi: (t) => attesa(1000 * (t + 1)),
  };
}

/** Il corpo JSON della richiesta, o una risposta 400. */
export async function corpo(req: Request, maxByte = 64 * 1024): Promise<Record<string, unknown> | Response> {
  const testo = await req.text();
  if (testo.length > maxByte) return errore(413, "Body too large");
  try {
    const x = JSON.parse(testo);
    return x && typeof x === "object" && !Array.isArray(x) ? x : errore(400, "Body must be a JSON object");
  } catch {
    return errore(400, "Invalid JSON");
  }
}
