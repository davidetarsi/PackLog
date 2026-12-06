import "@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "@supabase/supabase-js";
import { cancellaUtenteTgram } from "../_shared/tgram.ts";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// Initialized outside handler for reuse in warm invocations
const supabaseUrl = Deno.env.get("SUPABASE_URL");
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!supabaseUrl || !serviceKey) {
  throw new Error(
    "Missing required env vars: SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY",
  );
}
const supabaseAdmin = createClient(supabaseUrl, serviceKey);

function errorResponse(status: number, message: string): Response {
  return new Response(JSON.stringify({ error: message }), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

/**
 * GDPR Article 17 — Right to Erasure
 *
 * Cancella l'account dell'utente autenticato e tutti i suoi dati. Effetto
 * irreversibile. Disegno: docs/superpowers/specs/2026-12-06-cancellazione-account-design.md.
 *
 * 1. tgram-analytics per primo: se non risponde, l'ID va in
 *    `tgram_cancellazioni_da_finire` e il cron `tgram-cancellazioni` lo
 *    riprova ogni giorno. Un errore di tgram non blocca mai la cancellazione.
 * 2. Una sola `auth.admin.deleteUser`: ogni tabella con `user_id` ha
 *    `REFERENCES auth.users ON DELETE CASCADE`, e la DELETE su auth.users con
 *    le sue cascate è un'unica istruzione Postgres: o va via tutto o niente
 *    (provato in supabase/tests/db/cancellazione_account_test.ts). Niente
 *    DELETE tabella per tabella: un errore a metà lasciava dati tolti e
 *    account vivo.
 *
 * Si può ripetere: tgram è idempotente e un utente già cancellato in Auth
 * risponde 200. Lo `user.id` viene dal JWT, MAI da body o params.
 *
 * Returns: { deleted: true }
 */
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return errorResponse(405, "Method not allowed");
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return errorResponse(401, "Missing authorization");

  const {
    data: { user },
    error: authError,
  } = await supabaseAdmin.auth.getUser(
    authHeader.startsWith("Bearer ") ? authHeader.slice(7) : authHeader,
  );
  // Risposta persa: il token è ancora firmato bene ma l'utente non c'è più,
  // quindi la cancellazione di prima è andata a buon fine.
  if (authError && utenteInesistente(authError)) {
    console.log("[hard-delete] user already deleted");
    return new Response(JSON.stringify({ deleted: true }), {
      status: 200,
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  }
  // Auth giù o lento: non è un token sbagliato, l'app deve riprovare.
  if (authError && (authError.status ?? 0) >= 500) {
    console.error("[hard-delete] auth unavailable:", authError.message);
    return errorResponse(503, "Auth unavailable");
  }
  if (authError || !user) return errorResponse(401, "Invalid token");

  const userId = user.id;
  console.log("[hard-delete] starting deletion for user_id:", userId);

  // 1. tgram: un solo tentativo; se fallisce, l'ID in coda per il cron.
  const tgram = await cancellaUtenteTgram(userId);
  if (tgram.ok) {
    console.log("[hard-delete] tgram rows deleted:", tgram.righe);
  } else {
    console.warn("[hard-delete] tgram failed, queued:", tgram.errore);
    try {
      const { error } = await supabaseAdmin
        .from("tgram_cancellazioni_da_finire")
        .upsert({ user_id: userId, ultimo_errore: tgram.errore }, { onConflict: "user_id" });
      if (error) console.error("[hard-delete] tgram queue write failed:", error.message);
    } catch (e) {
      console.error("[hard-delete] tgram queue write exception:", e);
    }
  }

  // 2. L'account: la cascata porta via tutto il resto.
  const { error: deleteAuthError } = await supabaseAdmin.auth.admin.deleteUser(
    userId,
  );
  if (deleteAuthError && !utenteInesistente(deleteAuthError)) {
    console.error("[hard-delete] deleteUser failed:", deleteAuthError.message);
    return errorResponse(500, "Auth account deletion failed");
  }

  console.log("[hard-delete] success for user_id:", userId);
  return new Response(JSON.stringify({ deleted: true }), {
    status: 200,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
});

/** Un tentativo precedente ha già cancellato l'account (risposta persa). */
function utenteInesistente(e: { status?: number; code?: string; message?: string }): boolean {
  return e.code === "user_not_found" || e.status === 404 ||
    /user not found|user from sub claim in jwt does not exist/i.test(e.message ?? "");
}
