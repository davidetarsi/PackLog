import "@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "@supabase/supabase-js";
import { cancellaUtenteTgram } from "../_shared/tgram.ts";

// Ripresa giornaliera delle cancellazioni su tgram-analytics che
// hard-delete-account non è riuscita a fare. La chiama solo il cron
// `tgram-cancellazioni` (migrazione cancellazioni_tgram) con l'header
// `x-cron-secret`: niente JWT, si deploya con --no-verify-jwt.
// Una riga sparisce appena tgram conferma; dopo MAX_TENTATIVI resta e si
// logga ogni giorno, per un controllo a mano (di solito la chiave è sbagliata).

const MAX_TENTATIVI = 30;
// 20 righe da al massimo 5 s ciascuna stanno nei 150 s di una Edge Function;
// le altre il giorno dopo.
const BLOCCO = 20;

const supabaseUrl = Deno.env.get("SUPABASE_URL");
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!supabaseUrl || !serviceKey) {
  throw new Error("Missing required env vars: SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY");
}
const db = createClient(supabaseUrl, serviceKey);

const json = (status: number, corpo: unknown) =>
  new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { error: "Method not allowed" });
  const segreto = Deno.env.get("CRON_SECRET");
  if (!segreto || req.headers.get("x-cron-secret") !== segreto) {
    return json(401, { error: "Unauthorized" });
  }

  const { data: righe, error } = await db
    .from("tgram_cancellazioni_da_finire")
    .select("user_id, tentativi")
    // Prima le righe nuove: quelle bloccate da molti tentativi (di solito
    // una chiave sbagliata) non devono tenere fuori le altre.
    .order("tentativi")
    .order("creata_il")
    .limit(BLOCCO);
  if (error) {
    console.error("[tgram-cancellazioni] lettura fallita:", error.message);
    return json(500, { error: "Queue read failed" });
  }

  let fatte = 0;
  let rimaste = 0;
  for (const riga of (righe ?? []) as { user_id: string; tentativi: number }[]) {
    const esito = await cancellaUtenteTgram(riga.user_id);
    if (esito.ok) {
      const { error: e } = await db.from("tgram_cancellazioni_da_finire").delete().eq("user_id", riga.user_id);
      if (e) console.error("[tgram-cancellazioni] riga non tolta:", riga.user_id, e.message);
      fatte++;
      continue;
    }
    rimaste++;
    const tentativi = riga.tentativi + 1;
    const { error: e } = await db
      .from("tgram_cancellazioni_da_finire")
      .update({ tentativi, ultimo_errore: esito.errore })
      .eq("user_id", riga.user_id);
    if (e) console.error("[tgram-cancellazioni] tentativo non registrato:", riga.user_id, e.message);
    if (tentativi >= MAX_TENTATIVI) {
      console.error(`[tgram-cancellazioni] ${riga.user_id} ancora da cancellare dopo ${tentativi} tentativi:`, esito.errore);
    }
  }
  console.log("[tgram-cancellazioni] fatte:", fatte, "rimaste:", rimaste);
  return json(200, { fatte, rimaste });
});
