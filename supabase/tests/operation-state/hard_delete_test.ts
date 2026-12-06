import { assertEquals } from "./support.ts";

type State = {
  userId: string;
  failAt?: string;
  calls: string[];
  deleted: Set<string>;
  authDeleted: boolean;
};
const state: State = {
  userId: "owner-1",
  calls: [],
  deleted: new Set(),
  authDeleted: false,
};
(globalThis as any).__operationState = state;
(Deno as any).env.set("SUPABASE_URL", "http://fake.invalid");
(Deno as any).env.set("SUPABASE_SERVICE_ROLE_KEY", "fake-service-key");
let handler: (request: Request) => Promise<Response>;
(Deno as any).serve = (fn: typeof handler) => {
  handler = fn;
};
await import("../../functions/hard-delete-account/index.ts");

// tgram finto: la fetch globale risponde come deciso dal test e lascia una
// traccia in state.calls, così si vede l'ordine rispetto a deleteUser.
let tgram: () => Response = () => Response.json({ rows_deleted: 3 });
globalThis.fetch = ((url: string, init: RequestInit) => {
  state.calls.push(`tgram:${JSON.parse(String(init.body)).user_id}`);
  return Promise.resolve(tgram());
}) as unknown as typeof fetch;

function daCapo(opzioni: { failAt?: string; tgram?: () => Response; chiave?: string | null } = {}) {
  state.calls = [];
  state.deleted.clear();
  state.authDeleted = false;
  state.failAt = opzioni.failAt;
  tgram = opzioni.tgram ?? (() => Response.json({ rows_deleted: 3 }));
  if (opzioni.chiave === null) Deno.env.delete("TGA_SERVER_KEY");
  else Deno.env.set("TGA_SERVER_KEY", opzioni.chiave ?? "srv_prova");
}

const post = (token = "valid") =>
  new Request("http://local/hard-delete-account", {
    method: "POST",
    headers: token ? { Authorization: `Bearer ${token}` } : {},
  });

const coda = () => state.calls.filter((c) => c.includes("tgram_cancellazioni_da_finire"));

Deno.test("un token invalido non avvia nulla", async () => {
  daCapo();
  const response = await handler(post("other"));
  assertEquals(response.status, 401);
  assertEquals(state.calls, []);
});

Deno.test("una sola deleteUser con l'ID del JWT, nessuna delete esplicita", async () => {
  daCapo();
  const response = await handler(post());
  assertEquals(response.status, 200);
  assertEquals(await response.json(), { deleted: true });
  assertEquals(state.calls.filter((c) => c.startsWith("auth:delete")), ["auth:delete:owner-1"]);
  assertEquals(state.calls.some((c) => c.startsWith("delete:")), false);
  assertEquals(state.deleted.size, 0);
});

Deno.test("tgram prima dell'account", async () => {
  daCapo();
  await handler(post());
  const iTgram = state.calls.indexOf("tgram:owner-1");
  const iAuth = state.calls.indexOf("auth:delete:owner-1");
  assertEquals(iTgram >= 0 && iTgram < iAuth, true);
});

Deno.test("tgram ok: niente coda", async () => {
  daCapo();
  await handler(post());
  assertEquals(coda(), []);
});

Deno.test("tgram che fallisce: ID in coda e account cancellato", async () => {
  daCapo({ tgram: () => new Response("nope", { status: 404 }) });
  const response = await handler(post());
  assertEquals(response.status, 200);
  assertEquals(state.authDeleted, true);
  const valori = coda().find((c) => c.startsWith("values:"));
  assertEquals(valori !== undefined, true);
  const riga = JSON.parse(valori!.slice("values:tgram_cancellazioni_da_finire:".length));
  assertEquals(riga.user_id, "owner-1");
  assertEquals(riga.ultimo_errore, "HTTP 404");
  assertEquals(coda().includes("upsert:tgram_cancellazioni_da_finire"), true);
});

Deno.test("chiave tgram assente: ID in coda e account cancellato", async () => {
  daCapo({ chiave: null });
  const response = await handler(post());
  assertEquals(response.status, 200);
  assertEquals(state.calls.some((c) => c.startsWith("tgram:")), false);
  assertEquals(coda().includes("upsert:tgram_cancellazioni_da_finire"), true);
  assertEquals(state.authDeleted, true);
});

Deno.test("coda che non si scrive: si va avanti lo stesso", async () => {
  daCapo({ tgram: () => new Response("", { status: 500 }), failAt: "upsert:tgram_cancellazioni_da_finire" });
  const response = await handler(post());
  assertEquals(response.status, 200);
  assertEquals(state.authDeleted, true);
});

Deno.test("deleteUser che fallisce: 500 e niente cancellato", async () => {
  daCapo({ failAt: "auth:delete" });
  const response = await handler(post());
  assertEquals(response.status, 500);
  assertEquals(state.authDeleted, false);
  assertEquals(state.deleted.size, 0);
});

Deno.test("utente già cancellato in Auth: 200", async () => {
  daCapo({ failAt: "auth:delete:missing" });
  const response = await handler(post());
  assertEquals(response.status, 200);
});

Deno.test("risposta persa: al nuovo tentativo l'utente non esiste più in Auth, 200", async () => {
  daCapo({ failAt: "auth:getUser:missing" });
  const response = await handler(post());
  assertEquals(response.status, 200);
  assertEquals(await response.json(), { deleted: true });
  assertEquals(state.calls.some((c) => c.startsWith("auth:delete") || c.startsWith("tgram:")), false);
});

Deno.test("Auth che non risponde: 503, così l'app riprova invece di credere al token", async () => {
  daCapo({ failAt: "auth:getUser:down" });
  const response = await handler(post());
  assertEquals(response.status, 503);
  assertEquals(state.calls.some((c) => c.startsWith("auth:delete") || c.startsWith("tgram:")), false);
});
