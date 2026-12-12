import { cancellaUtenteTgram } from "../../functions/_shared/tgram.ts";
import { assertEquals } from "./support.ts";

type Chiamata = { url: string; init: RequestInit };

function fetchFinta(risposta: () => Response | Promise<Response>) {
  const chiamate: Chiamata[] = [];
  const fn = ((url: string, init: RequestInit) => {
    chiamate.push({ url, init });
    return Promise.resolve(risposta());
  }) as unknown as typeof fetch;
  return { fn, chiamate };
}

function conChiave(chiave: string | undefined) {
  if (chiave === undefined) Deno.env.delete("TGA_SERVER_KEY");
  else Deno.env.set("TGA_SERVER_KEY", chiave);
  Deno.env.delete("TGA_SERVER_URL");
}

Deno.test("tgram 200: righe cancellate e richiesta come da contratto", async () => {
  conChiave("srv_x");
  const f = fetchFinta(() => Response.json({ status: "deleted", rows_deleted: 53 }));
  const esito = await cancellaUtenteTgram("u1", { fetch: f.fn });
  assertEquals(esito, { ok: true, righe: 53 });
  assertEquals(f.chiamate.length, 1);
  const { url, init } = f.chiamate[0];
  assertEquals(url, "https://api.tgram-analytics.com/api/v1/user-data/delete");
  assertEquals(init.method, "POST");
  assertEquals((init.headers as Record<string, string>)["Authorization"], "Bearer srv_x");
  assertEquals(JSON.parse(String(init.body)), { user_id: "u1" });
});

Deno.test("tgram 401: non ok, con il codice nell'errore", async () => {
  conChiave("srv_x");
  const f = fetchFinta(() => Response.json({ detail: "no" }, { status: 401 }));
  const esito = await cancellaUtenteTgram("u1", { fetch: f.fn });
  assertEquals(esito.ok, false);
  assertEquals(!esito.ok && esito.errore.includes("401"), true);
});

Deno.test("tgram 404 (endpoint non ancora pubblicato): non ok", async () => {
  conChiave("srv_x");
  const f = fetchFinta(() => new Response("not found", { status: 404 }));
  assertEquals((await cancellaUtenteTgram("u1", { fetch: f.fn })).ok, false);
});

Deno.test("rete che cade: non ok, senza eccezioni", async () => {
  conChiave("srv_x");
  const f = fetchFinta(() => {
    throw new TypeError("connessione rifiutata");
  });
  assertEquals((await cancellaUtenteTgram("u1", { fetch: f.fn })).ok, false);
});

Deno.test("chiave assente: non ok e nessuna chiamata", async () => {
  conChiave(undefined);
  const f = fetchFinta(() => Response.json({ rows_deleted: 0 }));
  assertEquals(await cancellaUtenteTgram("u1", { fetch: f.fn }), { ok: false, errore: "TGA_SERVER_KEY mancante" });
  assertEquals(f.chiamate.length, 0);
});

Deno.test("TGA_SERVER_URL cambia il server", async () => {
  conChiave("srv_x");
  Deno.env.set("TGA_SERVER_URL", "https://tgram.example");
  const f = fetchFinta(() => Response.json({ rows_deleted: 0 }));
  await cancellaUtenteTgram("u1", { fetch: f.fn });
  assertEquals(f.chiamate[0].url, "https://tgram.example/api/v1/user-data/delete");
  Deno.env.delete("TGA_SERVER_URL");
});
