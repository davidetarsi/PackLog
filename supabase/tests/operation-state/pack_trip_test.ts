import { impronta } from "../../functions/_shared/servizi.ts";
import { ricevuteFinte, rpcChiamate } from "./ricevute.ts";
import { assertEquals } from "./support.ts";

const state: any = {
  userId: "owner-1",
  calls: [],
  deleted: new Set(),
  authDeleted: false,
  rpcResults: {
    consume_ai_credit: { data: { source: "monthly" }, error: null },
  },
  queryResults: {
    items: {
      data: [{
        id: "item-1",
        name: "maglia",
        category: "vestiti",
        quantity: 1,
      }],
      error: null,
    },
  },
};
(globalThis as any).__operationState = state;
for (
  const [key, value] of Object.entries({
    SUPABASE_URL: "http://fake.invalid",
    SUPABASE_SERVICE_ROLE_KEY: "fake-service-key",
    ANTHROPIC_API_KEY: "fake-model-key",
  })
) {
  (Deno as any).env.set(key, value);
}
(Deno as any).env.set("TYPESAFE_API_KEY", "fake-jev-key");
let handler: (request: Request) => Promise<Response>;
(Deno as any).serve = (fn: typeof handler) => {
  handler = fn;
};
await import("../../functions/pack-trip/index.ts");

Deno.test("trip non valido viene rifiutato prima del consumo", async () => {
  state.calls = [];
  const response = await handler(
    new Request("http://local/pack-trip", {
      method: "POST",
      headers: {
        Authorization: "Bearer valid",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        house_id: "00000000-0000-0000-0000-000000000001",
        lang: "it",
        trip: {},
      }),
    }),
  );
  assertEquals(response.status, 400);
  assertEquals(
    state.calls.some((call: string) => call.includes("consume_ai_credit")),
    false,
  );
});

// Una data che resta nel futuro: un viaggio passato e' rifiutato con 400.
const fraUnaSettimana = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString().slice(0, 10);
const viaggio = {
  data_inizio: fraUnaSettimana,
  giorni: 1,
  destinazione: { nome: "Roma", paese: "Italia", lat: 41.9, lon: 12.5 },
  attivita: [],
  bagaglio: "zaino",
  alloggio: "hotel",
  lavatrice: false,
};
const richiesta = (corpo: Record<string, unknown> = {}) =>
  new Request("http://local/pack-trip", {
    method: "POST",
    headers: { Authorization: "Bearer valid", "Content-Type": "application/json" },
    body: JSON.stringify({
      house_id: "00000000-0000-0000-0000-000000000001",
      lang: "it",
      trip: viaggio,
      ...corpo,
    }),
  });

Deno.test("query profili Jev che fallisce dopo il consumo: 502 e credito restituito", async () => {
  state.calls = [];
  state.creditsConsumed = 0;
  state.failAt = "select:item_jev_profiles";
  const response = await handler(richiesta());
  assertEquals(response.status, 502);
  assertEquals(state.creditsConsumed, 0);
  assertEquals(rpcChiamate(state), ["consume_ai_credit", "refund_ai_credit"]);
  state.failAt = undefined;
});

// ── Casa di arrivo (case_lungo) ─────────────────────────────────────────────

const conCase = (corpo: Record<string, unknown> = {}) =>
  new Request("http://local/pack-trip", {
    method: "POST",
    headers: { Authorization: "Bearer valid", "Content-Type": "application/json" },
    body: JSON.stringify({
      house_id: "00000000-0000-0000-0000-000000000001",
      lang: "it",
      trip: {
        data_inizio: fraUnaSettimana, giorni: 1,
        destinazione: { nome: "Roma", paese: "Italia", lat: 41.9, lon: 12.5 },
        attivita: [], bagaglio: "zaino", alloggio: "hotel", lavatrice: false,
      },
      ...corpo,
    }),
  });
const rpc = () => state.calls.filter((c: string) => c.startsWith("rpc:")).map((c: string) => c.split(":")[1]);

Deno.test("case_lungo con una casa sconosciuta (di altri o non ancora sincronizzata): ignorata", async () => {
  state.calls = [];
  state.queryResults.houses = { data: [], error: null };
  // Si ferma subito dopo il credito: basta vedere che la valigia va avanti.
  state.failAt = "select:item_jev_profiles";
  let status = 0;
  try {
    status = (await handler(conCase({
      case_lungo: [{ house_id: "6a1f6f3e-1d2b-4c3a-9e8f-0a1b2c3d4e5f", nome: "Casa di altri", dalla_tappa: 0 }],
    }))).status;
  } catch {
    // su develop la lettura dei profili fuori dal try fa rigettare l'handler
  }
  assertEquals(status === 400, false);
  assertEquals(rpc().includes("consume_ai_credit"), true);
  // Nessun oggetto letto per la casa sconosciuta: solo l'armadio di partenza.
  assertEquals(state.calls.filter((c: string) => c === "select:items").length, 1);
  state.failAt = undefined;
  delete state.queryResults.houses;
});

Deno.test("senza case_lungo nessuna casa letta", async () => {
  state.calls = [];
  // Si ferma subito dopo il credito: basta vedere che nessuna casa e' stata letta.
  state.failAt = "select:item_jev_profiles";
  try {
    await handler(conCase());
  } catch {
    // su develop la lettura dei profili fuori dal try fa rigettare l'handler
  }
  assertEquals(state.calls.some((c: string) => c.includes("houses")), false);
  state.failAt = undefined;
});

// Gli oggetti di una casa, con la casa scritta nella riga: il fake filtra su house_id.
const oggettiDiCasa = (houseId: string, n: number) =>
  Array.from({ length: n }, (_, i) => ({
    id: `${houseId}-${i}`, name: `capo ${i}`, category: "vestiti", house_id: houseId, quantity: 1,
  }));
const CASA_PARTENZA = "00000000-0000-0000-0000-000000000001";
const CASA_A = "6a1f6f3e-1d2b-4c3a-9e8f-0a1b2c3d4e5f";
const CASA_B = "7b2a7a4f-2e3c-4d4b-8f9a-1b2c3d4e5f60";
const CASA_C = "8c3b8b5a-3f4d-4e5c-9a0b-2c3d4e5f6071";

// Si ferma dopo il credito, come le altre prove: basta contare le righe che le letture hanno ricevuto.
async function leggiCase(case_lungo: string[], oggetti: Record<string, unknown>[]) {
  const prima = state.queryResults.items;
  state.calls = [];
  state.rowsRead = [];
  state.queryResults.houses = { data: case_lungo.map((id) => ({ id })), error: null };
  state.queryResults.items = { data: oggetti, error: null };
  state.failAt = "select:item_jev_profiles";
  try {
    await handler(conCase({ case_lungo: case_lungo.map((house_id) => ({ house_id, nome: "Casa", dalla_tappa: 0 })) }));
  } catch {
    // su develop la lettura dei profili fuori dal try fa rigettare l'handler
  } finally {
    state.failAt = undefined;
    state.queryResults.items = prima;
    delete state.queryResults.houses;
  }
  return state.rowsRead.filter((r: { table: string }) => r.table === "items").map((r: { n: number }) => r.n);
}

Deno.test("case_lungo: gli oggetti di piu' case oltre le 1000 righe arrivano tutti, senza tagli in silenzio", async () => {
  // Tre case da 400 capi (il massimo): 1200 righe, piu' di quante PostgREST ne rende in una lettura.
  const lette = await leggiCase([CASA_A, CASA_B, CASA_C], [
    ...oggettiDiCasa(CASA_PARTENZA, 1),
    ...oggettiDiCasa(CASA_A, 400), ...oggettiDiCasa(CASA_B, 400), ...oggettiDiCasa(CASA_C, 400),
  ]);
  // L'armadio di partenza e poi le tre case, comunque siano lette: nessuna riga persa.
  assertEquals(lette.reduce((somma: number, n: number) => somma + n, 0), 1 + 1200);
});

Deno.test("case_lungo: una casa enorme si legge fino a MAX_CAPI + 1 righe, poi e' ignorata", async () => {
  const lette = await leggiCase([CASA_A, CASA_B], [
    ...oggettiDiCasa(CASA_PARTENZA, 1),
    ...oggettiDiCasa(CASA_A, 1500), ...oggettiDiCasa(CASA_B, 3),
  ]);
  // Come l'armadio di partenza: 401 righe bastano per dire "troppo grande", il resto non si legge.
  assertEquals(lette.reduce((somma: number, n: number) => somma + n, 0), 1 + 401 + 3);
});

// ── Con operation_id (app nuove) ────────────────────────────────────────────

Deno.test("con operation_id: un errore dopo la presa in carico chiude con il rimborso", async () => {
  state.calls = [];
  state.creditsConsumed = 0;
  ricevuteFinte(state);
  state.failAt = "select:item_jev_profiles";
  const response = await handler(richiesta({ operation_id: crypto.randomUUID() }));
  assertEquals(response.status, 502);
  assertEquals(rpcChiamate(state), ["ai_operation_begin", "ai_operation_fail"]);
  assertEquals(state.creditsConsumed, 0);
  state.failAt = undefined;
});

Deno.test("con operation_id: valigia gia' fatta, il retry ha la stessa risposta senza modello", async () => {
  state.calls = [];
  const op = crypto.randomUUID();
  const ricevute = ricevuteFinte(state);
  // La prima chiamata ha generato la valigia; la risposta si e' persa.
  const corpo = { house_id: "00000000-0000-0000-0000-000000000001", lang: "it", trip: viaggio };
  const salvata = { valigia: { ideali: [] }, capi: [], posti: [] };
  ricevute.set(op, { hash: await impronta(corpo), kind: "pack_trip", status: "succeeded", attempt: 1, result: salvata });
  const response = await handler(richiesta({ operation_id: op }));
  assertEquals(response.status, 200);
  assertEquals(await response.json(), salvata);
  assertEquals(rpcChiamate(state), ["ai_operation_begin"]);
  assertEquals(state.calls.some((c: string) => c.includes("item_jev_profiles")), false);
});

Deno.test("con operation_id: un altro viaggio con lo stesso ID e' un conflitto", async () => {
  state.calls = [];
  const op = crypto.randomUUID();
  const ricevute = ricevuteFinte(state);
  ricevute.set(op, { hash: "altro", kind: "pack_trip", status: "succeeded", attempt: 1, result: {} });
  const response = await handler(richiesta({ operation_id: op }));
  assertEquals(response.status, 422);
});
