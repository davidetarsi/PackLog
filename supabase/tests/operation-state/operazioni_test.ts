// Gli aiuti dell'operation ID in _shared/servizi.ts, con un db finto.
import { assertEquals } from "./support.ts";
import {
  attesaOperazione, chiudiOperazione, idOperazione, impronta, iniziaOperazione,
} from "../../functions/_shared/servizi.ts";

const dbCon = (risposte: unknown[]) => {
  const chiamate: unknown[] = [];
  return {
    chiamate,
    rpc: async (_nome: string, args: unknown) => {
      chiamate.push(args);
      return { data: risposte.shift(), error: null };
    },
  };
};

Deno.test("un altro tentativo in corso: si aspetta e si restituisce il suo risultato", async () => {
  attesaOperazione.passoMs = 1;
  const db = dbCon([{ state: "busy" }, { state: "busy" }, { state: "done", result: { ok: 1 } }]);
  const presa = await iniziaOperazione(db, "u", "id", "pack_trip", "h");
  assertEquals(presa, { risultato: { ok: 1 } });
  assertEquals(db.chiamate.length, 3);
  attesaOperazione.passoMs = 2_000;
});

Deno.test("ancora in corso dopo l'attesa: 409", async () => {
  attesaOperazione.passoMs = 1;
  attesaOperazione.totaleMs = 5;
  const db = dbCon(Array.from({ length: 100 }, () => ({ state: "busy" })));
  const presa = await iniziaOperazione(db, "u", "id", "pack_trip", "h");
  assertEquals((presa as Response).status, 409);
  Object.assign(attesaOperazione, { passoMs: 2_000, totaleMs: undefined });
});

Deno.test("l'impronta non dipende dall'ordine delle chiavi ne' dall'operation_id", async () => {
  const a = await impronta({ lang: "it", trip: { giorni: 3, attivita: ["mare"] }, operation_id: "x" });
  const b = await impronta({ trip: { attivita: ["mare"], giorni: 3 }, lang: "it" });
  assertEquals(a, b);
  assertEquals(a === await impronta({ lang: "en", trip: { giorni: 3, attivita: ["mare"] } }), false);
});

Deno.test("operation_id: assente null, uuid in minuscolo, altro 400", () => {
  assertEquals(idOperazione({}), null);
  assertEquals(idOperazione({ operation_id: "6A1F6F3E-1D2B-4C3A-9E8F-0A1B2C3D4E5F" }), "6a1f6f3e-1d2b-4c3a-9e8f-0a1b2c3d4e5f");
  assertEquals((idOperazione({ operation_id: 7 }) as Response).status, 400);
});

Deno.test("la presa dura 420 s, piu' del tempo massimo di una Edge Function a pagamento", async () => {
  const db = dbCon([{ state: "started", attempt: 1 }]);
  await iniziaOperazione(db, "u", "id", "pack_trip", "h");
  assertEquals((db.chiamate[0] as Record<string, unknown>).p_lease_seconds, 420);
});

Deno.test("l'attesa della foto resta sotto il timeout dell'app (60 s)", () => {
  assertEquals(attesaOperazione.massimaMs.item_photo < 60_000, true);
  assertEquals(attesaOperazione.massimaMs.pack_trip < 90_000, true);
});

Deno.test("chiudiOperazione riprova finish se la chiamata fallisce", async () => {
  attesaOperazione.passoMs = 1;
  let n = 0;
  const db = {
    rpc: async () => (++n < 3 ? { data: null, error: { message: "rete" } } : { data: true, error: null }),
  };
  await chiudiOperazione(db, "u", { id: "id", tentativo: 1 }, { ok: true });
  assertEquals(n, 3);
  attesaOperazione.passoMs = 2_000;
});
