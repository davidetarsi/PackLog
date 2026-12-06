import { attesaOperazione } from "../../functions/_shared/servizi.ts";
import { ricevuteFinte, rpcChiamate } from "./ricevute.ts";
import { assertEquals } from "./support.ts";

const state: any = {
  userId: "owner-1",
  calls: [],
  deleted: new Set(),
  authDeleted: false,
  rpcResults: {
    consume_ai_credit: { data: { source: "monthly" }, error: null },
    refund_ai_credit: { data: null, error: null },
  },
};
(globalThis as any).__operationState = state;
(Deno as any).env.set("SUPABASE_URL", "http://fake.invalid");
(Deno as any).env.set("SUPABASE_SERVICE_ROLE_KEY", "fake-service-key");
(Deno as any).env.set("ANTHROPIC_API_KEY", "fake-model-key");
let handler: (request: Request) => Promise<Response>;
(Deno as any).serve = (fn: typeof handler) => {
  handler = fn;
};
await import("../../functions/item-metadata/index.ts");

Deno.test("errore upstream dopo consume tenta refund; un fallimento refund non è recuperato dall'handler", async () => {
  state.calls = [];
  const response = await handler(
    new Request("http://local/item-metadata", {
      method: "POST",
      headers: {
        Authorization: "Bearer valid",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ image_base64: "AA", lang: "it" }),
    }),
  );
  assertEquals(response.status, 502);
  assertEquals(
    state.calls.filter((call: string) => call.includes("rpc:")).map((
      call: string,
    ) => call.split(":")[1]),
    [
      "consume_ai_credit",
      "refund_ai_credit",
    ],
  );
  state.rpcResults.refund_ai_credit = {
    data: null,
    error: { message: "fake refund outage" },
  };
  state.calls = [];
  const failedRefundResponse = await handler(
    new Request("http://local/item-metadata", {
      method: "POST",
      headers: {
        Authorization: "Bearer valid",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ image_base64: "AA", lang: "it" }),
    }),
  );
  assertEquals(failedRefundResponse.status, 502);
  assertEquals(
    state.calls.filter((call: string) => call.includes("refund_ai_credit"))
      .length,
    1,
  );
});

Deno.test("risposta 200 scartata e retry identico applicano due consume nel fake", async () => {
  state.calls = [];
  state.creditsConsumed = 0;
  (globalThis as any).__anthropicResponse = {
    content: [{ type: "text", text: "null" }],
    usage: { input_tokens: 1, output_tokens: 1 },
    stop_reason: "end_turn",
  };
  const makeRequest = () =>
    new Request("http://local/item-metadata", {
      method: "POST",
      headers: {
        Authorization: "Bearer valid",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ image_base64: "AA", lang: "it" }),
    });
  const first = await handler(makeRequest());
  assertEquals(first.status, 200);
  await first.text(); // Il test client scarta il contenuto: il 200 è perso per l'applicazione.
  const retried = await handler(makeRequest());
  assertEquals(retried.status, 200);
  assertEquals(state.creditsConsumed, 2);
  assertEquals(
    state.calls.filter((call: string) => call.includes("consume_ai_credit"))
      .length,
    2,
  );
  assertEquals(
    state.calls.some((call: string) => call.includes("refund_ai_credit")),
    false,
  );
  delete (globalThis as any).__anthropicResponse;
});

// ── Con operation_id (app nuove) ────────────────────────────────────────────

const OP = "6a1f6f3e-1d2b-4c3a-9e8f-0a1b2c3d4e5f";
const fotoConId = (corpo: Record<string, unknown> = {}) =>
  new Request("http://local/item-metadata", {
    method: "POST",
    headers: { Authorization: "Bearer valid", "Content-Type": "application/json" },
    body: JSON.stringify({ image_base64: "AA", lang: "it", operation_id: OP, ...corpo }),
  });

Deno.test("con operation_id: risposta persa e retry identico costano un solo credito", async () => {
  state.calls = [];
  state.creditsConsumed = 0;
  ricevuteFinte(state);
  (globalThis as any).__anthropicResponse = {
    content: [{ type: "text", text: "null" }],
    usage: { input_tokens: 1, output_tokens: 1 },
    stop_reason: "end_turn",
  };
  const first = await handler(fotoConId());
  assertEquals(first.status, 200);
  const corpo = await first.text(); // persa per l'app
  const retried = await handler(fotoConId());
  assertEquals(retried.status, 200);
  assertEquals(await retried.text(), corpo);
  assertEquals(state.creditsConsumed, 1);
  assertEquals(rpcChiamate(state), ["ai_operation_begin", "ai_operation_finish", "ai_operation_begin"]);
  delete (globalThis as any).__anthropicResponse;
});

Deno.test("con operation_id: errore del modello chiude il tentativo con il rimborso", async () => {
  state.calls = [];
  state.creditsConsumed = 0;
  ricevuteFinte(state);
  const response = await handler(fotoConId({ operation_id: crypto.randomUUID() }));
  assertEquals(response.status, 502);
  assertEquals(rpcChiamate(state), ["ai_operation_begin", "ai_operation_fail"]);
  assertEquals(state.creditsConsumed, 0);
});

Deno.test("con operation_id: la stessa ricevuta per un'altra foto è un conflitto", async () => {
  state.calls = [];
  const ricevute = ricevuteFinte(state);
  ricevute.set(OP, { hash: "altra", kind: "item_photo", status: "succeeded", attempt: 1, result: {} });
  const response = await handler(fotoConId());
  assertEquals(response.status, 422);
});

Deno.test("con operation_id: scaduta 410, crediti finiti 429, in corso 409", async () => {
  for (const [stato, atteso] of [["expired", 410], ["no_credit", 429], ["busy", 409]] as const) {
    state.calls = [];
    state.rpcResults.ai_operation_begin = { data: { state: stato }, error: null };
    // busy: la funzione riprova fino al limite d'attesa (qui zero), poi 409.
    attesaOperazione.totaleMs = 0;
    const response = await handler(fotoConId({ operation_id: crypto.randomUUID() }));
    assertEquals(response.status, atteso);
  }
  attesaOperazione.totaleMs = undefined;
});

Deno.test("operation_id non valido: 400 prima di qualunque credito", async () => {
  state.calls = [];
  const response = await handler(fotoConId({ operation_id: "non-un-uuid" }));
  assertEquals(response.status, 400);
  assertEquals(rpcChiamate(state), []);
});

Deno.test("dal nome l'operation_id non serve: niente ricevuta", async () => {
  state.calls = [];
  state.rpcResults.increment_usage = { data: true, error: null };
  (globalThis as any).__anthropicResponse = {
    content: [{ type: "text", text: "null" }],
    usage: { input_tokens: 1, output_tokens: 1 },
    stop_reason: "end_turn",
  };
  await handler(
    new Request("http://local/item-metadata", {
      method: "POST",
      headers: { Authorization: "Bearer valid", "Content-Type": "application/json" },
      body: JSON.stringify({ name: "felpa blu", lang: "it", operation_id: OP }),
    }),
  );
  assertEquals(rpcChiamate(state).includes("ai_operation_begin"), false);
  delete (globalThis as any).__anthropicResponse;
});
