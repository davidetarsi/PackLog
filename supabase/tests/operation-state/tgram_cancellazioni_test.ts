import { assertEquals } from "./support.ts";

const state: any = {
  userId: "owner-1",
  calls: [],
  deleted: new Set(),
  authDeleted: false,
  queryResults: {},
};
(globalThis as any).__operationState = state;
(Deno as any).env.set("SUPABASE_URL", "http://fake.invalid");
(Deno as any).env.set("SUPABASE_SERVICE_ROLE_KEY", "fake-service-key");
(Deno as any).env.set("TGA_SERVER_KEY", "srv_prova");
(Deno as any).env.set("CRON_SECRET", "segreto-cron");
let handler: (request: Request) => Promise<Response>;
(Deno as any).serve = (fn: typeof handler) => {
  handler = fn;
};
await import("../../functions/tgram-cancellazioni/index.ts");

// tgram finto: risponde per utente.
let risposte: Record<string, number> = {};
globalThis.fetch = ((_url: string, init: RequestInit) => {
  const u = JSON.parse(String(init.body)).user_id;
  const status = risposte[u] ?? 200;
  return Promise.resolve(
    status === 200 ? Response.json({ rows_deleted: 1 }) : new Response("", { status }),
  );
}) as unknown as typeof fetch;

function daCapo(righe: { user_id: string; tentativi: number }[], esiti: Record<string, number> = {}) {
  state.calls = [];
  state.deleted.clear();
  state.failAt = undefined;
  state.queryResults = { tgram_cancellazioni_da_finire: { data: righe, error: null } };
  risposte = esiti;
}

const post = (segreto?: string) =>
  new Request("http://local/tgram-cancellazioni", {
    method: "POST",
    headers: segreto === undefined ? {} : { "x-cron-secret": segreto },
  });

Deno.test("senza segreto o con il segreto sbagliato: 401 e nessuna lettura", async () => {
  for (const s of [undefined, "sbagliato", ""]) {
    daCapo([{ user_id: "a", tentativi: 0 }]);
    assertEquals((await handler(post(s))).status, 401);
    assertEquals(state.calls, []);
  }
});

Deno.test("CRON_SECRET non impostato: 401 anche con un header vuoto", async () => {
  Deno.env.delete("CRON_SECRET");
  try {
    daCapo([{ user_id: "a", tentativi: 0 }]);
    assertEquals((await handler(post(""))).status, 401);
    assertEquals(state.calls, []);
  } finally {
    Deno.env.set("CRON_SECRET", "segreto-cron");
  }
});

Deno.test("riga riuscita tolta, riga fallita con un tentativo in più", async () => {
  daCapo([{ user_id: "a", tentativi: 0 }, { user_id: "b", tentativi: 2 }], { b: 500 });
  const response = await handler(post("segreto-cron"));
  assertEquals(response.status, 200);
  assertEquals(await response.json(), { fatte: 1, rimaste: 1 });
  const i = state.calls.indexOf("filter:tgram_cancellazioni_da_finire:user_id:a");
  assertEquals(state.calls[i + 1], "delete:tgram_cancellazioni_da_finire");
  const aggiornamento = state.calls.find((c: string) => c.startsWith("values:tgram_cancellazioni_da_finire:"));
  const valori = JSON.parse(aggiornamento.slice("values:tgram_cancellazioni_da_finire:".length));
  assertEquals(valori.tentativi, 3);
  assertEquals(valori.ultimo_errore, "HTTP 500");
  assertEquals(state.calls.includes("filter:tgram_cancellazioni_da_finire:user_id:b"), true);
});

Deno.test("al trentesimo tentativo fallito: errore nel log con l'ID", async () => {
  daCapo([{ user_id: "vecchio", tentativi: 29 }], { vecchio: 503 });
  const errori: string[] = [];
  const originale = console.error;
  console.error = (...a: unknown[]) => errori.push(a.join(" "));
  try {
    await handler(post("segreto-cron"));
  } finally {
    console.error = originale;
  }
  assertEquals(errori.some((e) => e.includes("vecchio")), true);
});

Deno.test("prima le righe con meno tentativi, a blocchi che stanno nel tempo di una funzione", async () => {
  daCapo([]);
  await handler(post("segreto-cron"));
  const ordini = state.calls.filter((c: string) => c.startsWith("order:"));
  assertEquals(ordini[0], "order:tgram_cancellazioni_da_finire:tentativi");
  assertEquals(state.calls.includes("limit:tgram_cancellazioni_da_finire:20"), true);
});
