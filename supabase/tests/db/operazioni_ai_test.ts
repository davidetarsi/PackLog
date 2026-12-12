// Operation ID delle chiamate AI (migrazione operazioni_ai): una azione
// dell'utente costa al massimo un credito, qualunque cosa succeda alla rete.
import { type Client, client, disponibile, nuovoUtente, ricrea, uguali, valore } from "./db.ts";

const acceso = await disponibile();
if (acceso) await ricrea();

const T0 = "2026-12-04T10:00:00Z";
const piu = (iso: string, secondi: number) => new Date(Date.parse(iso) + secondi * 1000).toISOString();
const GIORNO = 24 * 3600;

function prova(nome: string, fn: (c: Client) => Promise<void>) {
  Deno.test({
    name: nome,
    ignore: !acceso,
    sanitizeResources: false,
    sanitizeOps: false,
    fn: async () => {
      const c = await client();
      try {
        await c.query("UPDATE public.app_config SET value = '30' WHERE key = 'ai_monthly_cap'");
        await fn(c);
      } finally {
        await c.end();
      }
    },
  });
}

type Esito = { state: string; attempt?: number; result?: unknown };

function begin(c: Client, u: string, op: string, o: { kind?: string; hash?: string; now?: string; lease?: number } = {}) {
  return valore<Esito>(c, "SELECT public.ai_operation_begin($1, $2, $3, $4, $5, $6)", [
    u, op, o.kind ?? "pack_trip", o.hash ?? "h1", o.now ?? T0, o.lease ?? 180,
  ]);
}
const finish = (c: Client, u: string, op: string, attempt: number, result: unknown, now = T0) =>
  valore<boolean>(c, "SELECT public.ai_operation_finish($1, $2, $3, $4, $5)", [u, op, attempt, JSON.stringify(result), now]);
const fail = (c: Client, u: string, op: string, attempt: number, now = T0) =>
  valore<boolean>(c, "SELECT public.ai_operation_fail($1, $2, $3, $4)", [u, op, attempt, now]);
const manutenzione = (c: Client, now: string) =>
  c.query("SELECT public.ai_operations_maintenance($1)", [now]);
const usiDelMese = (c: Client, u: string) =>
  valore<number>(c, "SELECT coalesce((SELECT count FROM public.usage_counters WHERE user_id = $1 AND kind = 'ai'), 0)", [u]);
const nuovoId = () => crypto.randomUUID();

async function regalo(c: Client, u: string, scade = piu(T0, 30 * GIORNO)): Promise<string> {
  return await valore<string>(c,
    "INSERT INTO public.ai_credit_grants (user_id, credits, reason, expires_at, granted_at) VALUES ($1, 5, 'prova', $2, $3) RETURNING id",
    [u, scade, T0]);
}
const usatiDelRegalo = (c: Client, g: string) =>
  valore<number>(c, "SELECT used FROM public.ai_credit_grants WHERE id = $1", [g]);

prova("un ID nuovo parte e consuma un credito del mese", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  uguali(await begin(c, u, op), { state: "started", attempt: 1 });
  uguali(await usiDelMese(c, u), 1);
  const riga = (await c.query("SELECT status, credit FROM public.ai_operations WHERE operation_id = $1", [op])).rows[0];
  uguali(riga.status, "running");
  uguali(riga.credit.source, "monthly");
});

prova("risposta persa: lo stesso ID restituisce il risultato senza un secondo credito", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  uguali(await finish(c, u, op, 1, { valigia: "pronta" }), true);
  uguali(await begin(c, u, op, { now: piu(T0, 60) }), { state: "done", result: { valigia: "pronta" } });
  uguali(await usiDelMese(c, u), 1);
});

prova("due begin insieme con lo stesso ID: un solo credito, il secondo aspetta", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  const altro = await client();
  try {
    await c.query("BEGIN");
    await begin(c, u, op);
    const secondo = begin(altro, u, op);
    await new Promise((r) => setTimeout(r, 300));
    await c.query("COMMIT");
    uguali(await secondo, { state: "busy" });
  } finally {
    await altro.end();
  }
  uguali(await usiDelMese(c, u), 1);
});

prova("lo stesso ID con un'altra richiesta o un altro tipo è un conflitto", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  uguali(await begin(c, u, op, { hash: "h2" }), { state: "conflict" });
  uguali(await begin(c, u, op, { kind: "item_photo" }), { state: "conflict" });
  uguali(await usiDelMese(c, u), 1);
});

prova("il rimborso vale una volta sola", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  uguali(await fail(c, u, op, 1), true);
  uguali(await usiDelMese(c, u), 0);
  uguali(await fail(c, u, op, 1), false);
  uguali(await usiDelMese(c, u), 0);
  uguali(await valore(c, "SELECT refunds FROM public.ai_operations WHERE operation_id = $1", [op]), 1);
});

prova("fallito e poi riuscito: una carica netta", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  await fail(c, u, op, 1);
  uguali(await begin(c, u, op, { now: piu(T0, 30) }), { state: "started", attempt: 2 });
  uguali(await finish(c, u, op, 2, { ok: true }, piu(T0, 60)), true);
  uguali(await usiDelMese(c, u), 1);
});

prova("crediti finiti: no_credit e nessuna ricevuta", async (c) => {
  await c.query("UPDATE public.app_config SET value = '1' WHERE key = 'ai_monthly_cap'");
  const u = await nuovoUtente(c), op1 = nuovoId(), op2 = nuovoId();
  await begin(c, u, op1);
  uguali(await begin(c, u, op2), { state: "no_credit" });
  uguali(await valore(c, "SELECT count(*)::int FROM public.ai_operations WHERE operation_id = $1", [op2]), 0);
});

prova("un tentativo fallito senza crediti resta fallito", async (c) => {
  await c.query("UPDATE public.app_config SET value = '1' WHERE key = 'ai_monthly_cap'");
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  await fail(c, u, op, 1);
  await begin(c, u, nuovoId());
  uguali(await begin(c, u, op, { now: piu(T0, 30) }), { state: "no_credit" });
  uguali(await valore(c, "SELECT status FROM public.ai_operations WHERE operation_id = $1", [op]), "failed");
});

prova("regalo: il credito torna al regalo da cui è stato preso", async (c) => {
  await c.query("UPDATE public.app_config SET value = '1' WHERE key = 'ai_monthly_cap'");
  const u = await nuovoUtente(c), g = await regalo(c, u);
  await begin(c, u, nuovoId());
  const op = nuovoId();
  uguali(await begin(c, u, op), { state: "started", attempt: 1 });
  uguali(await usatiDelRegalo(c, g), 1);
  await fail(c, u, op, 1);
  uguali(await usatiDelRegalo(c, g), 0);
  uguali(await usiDelMese(c, u), 1);
});

prova("regalo scaduto: non si usa, e un rimborso dopo la scadenza non sbaglia", async (c) => {
  await c.query("UPDATE public.app_config SET value = '1' WHERE key = 'ai_monthly_cap'");
  const u = await nuovoUtente(c);
  const scaduto = await regalo(c, u, piu(T0, -GIORNO));
  const valido = await regalo(c, u, piu(T0, 2 * 3600));
  await begin(c, u, nuovoId());
  const op = nuovoId();
  await begin(c, u, op);
  uguali([await usatiDelRegalo(c, scaduto), await usatiDelRegalo(c, valido)], [0, 1]);
  // Il regalo scade mentre il modello lavora: il credito torna lo stesso.
  uguali(await fail(c, u, op, 1, piu(T0, 3 * 3600)), true);
  uguali(await usatiDelRegalo(c, valido), 0);
});

/** Due begin insieme sulla stessa riga: uno parte, l'altro trova busy. */
async function dueInsieme(c: Client, u: string, op: string, now: string) {
  const altro = await client();
  try {
    await c.query("BEGIN");
    const primo = await begin(c, u, op, { now });
    const secondo = begin(altro, u, op, { now });
    await new Promise((r) => setTimeout(r, 300));
    await c.query("COMMIT");
    return [primo, await secondo];
  } finally {
    await altro.end();
  }
}

prova("fallita e riprovata due volte insieme: un solo nuovo credito", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  await fail(c, u, op, 1);
  uguali(await dueInsieme(c, u, op, piu(T0, 30)), [{ state: "started", attempt: 2 }, { state: "busy" }]);
  uguali(await usiDelMese(c, u), 1);
});

prova("presa scaduta e ripresa due volte insieme: un solo nuovo tentativo", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  uguali(await dueInsieme(c, u, op, piu(T0, 500)), [{ state: "started", attempt: 2 }, { state: "busy" }]);
  uguali(await usiDelMese(c, u), 1);
});

prova("cambio del mese: il rimborso non toglie un uso del mese nuovo", async (c) => {
  const u = await nuovoUtente(c), vecchia = nuovoId();
  await begin(c, u, vecchia);
  const dopo = piu(T0, 31 * GIORNO);
  await begin(c, u, nuovoId(), { now: dopo });
  uguali(await usiDelMese(c, u), 1);
  await fail(c, u, vecchia, 1, piu(dopo, 10));
  uguali(await usiDelMese(c, u), 1);
});

prova("lease valido: busy; lease scaduto: nuovo tentativo senza secondo credito", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  uguali(await begin(c, u, op, { now: piu(T0, 10) }), { state: "busy" });
  uguali(await begin(c, u, op, { now: piu(T0, 200) }), { state: "started", attempt: 2 });
  uguali(await usiDelMese(c, u), 1);
  // Il tentativo vecchio non scrive e non rimborsa più.
  uguali(await finish(c, u, op, 1, { vecchio: true }, piu(T0, 210)), false);
  uguali(await fail(c, u, op, 1, piu(T0, 210)), false);
  uguali(await usiDelMese(c, u), 1);
  uguali(await finish(c, u, op, 2, { nuovo: true }, piu(T0, 220)), true);
  uguali(await begin(c, u, op, { now: piu(T0, 230) }), { state: "done", result: { nuovo: true } });
});

prova("dopo 24 ore il risultato non c'è più e l'ID non si riapre", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  await finish(c, u, op, 1, { ok: true });
  uguali(await begin(c, u, op, { now: piu(T0, 25 * 3600) }), { state: "expired" });
  await manutenzione(c, piu(T0, 25 * 3600));
  uguali(await valore(c, "SELECT result FROM public.ai_operations WHERE operation_id = $1", [op]), null);
  uguali(await valore(c, "SELECT status FROM public.ai_operations WHERE operation_id = $1", [op]), "succeeded");
  uguali(await usiDelMese(c, u), 1);
});

prova("la manutenzione rimborsa le operazioni rimaste a metà", async (c) => {
  const u = await nuovoUtente(c), op = nuovoId();
  await begin(c, u, op);
  await manutenzione(c, piu(T0, 180 + 5 * 60));
  uguali(await valore(c, "SELECT status FROM public.ai_operations WHERE operation_id = $1", [op]), "running");
  await manutenzione(c, piu(T0, 180 + 11 * 60));
  uguali(await valore(c, "SELECT status FROM public.ai_operations WHERE operation_id = $1", [op]), "failed");
  uguali(await usiDelMese(c, u), 0);
});

prova("app vecchie: consume e refund rispettano la finestra del mese", async (c) => {
  const u = await nuovoUtente(c);
  const consumo = await valore<Record<string, unknown>>(c, "SELECT public.consume_ai_credit($1, $2)", [u, T0]);
  uguali(consumo.source, "monthly");
  await valore(c, "SELECT public.consume_ai_credit($1, $2)", [u, piu(T0, 31 * GIORNO)]);
  await c.query("SELECT public.refund_ai_credit($1, $2)", [u, JSON.stringify(consumo)]);
  uguali(await usiDelMese(c, u), 1);
  // Un consumo vecchio senza finestra (app già in giro) si rimborsa come prima.
  await c.query("SELECT public.refund_ai_credit($1, $2)", [u, JSON.stringify({ source: "monthly" })]);
  uguali(await usiDelMese(c, u), 0);
});

prova("i client non toccano né la tabella né le funzioni", async (c) => {
  uguali(await valore(c, "SELECT relrowsecurity FROM pg_class WHERE oid = 'public.ai_operations'::regclass"), true);
  uguali(await valore(c, "SELECT count(*)::int FROM pg_policies WHERE tablename = 'ai_operations'"), 0);
  for (const f of [
    "public.ai_operation_begin(uuid, uuid, text, text, timestamptz, integer)",
    "public.ai_operation_finish(uuid, uuid, integer, jsonb, timestamptz)",
    "public.ai_operation_fail(uuid, uuid, integer, timestamptz)",
    "public.ai_operations_maintenance(timestamptz)",
  ]) {
    for (const ruolo of ["anon", "authenticated"]) {
      uguali(await valore(c, "SELECT has_function_privilege($1, $2, 'execute')", [ruolo, f]), false, `${ruolo} ${f}`);
    }
  }
  uguali(await valore(c, "SELECT count(*)::int FROM cron.job WHERE jobname = 'ai-operations-maintenance'"), 1);
});
