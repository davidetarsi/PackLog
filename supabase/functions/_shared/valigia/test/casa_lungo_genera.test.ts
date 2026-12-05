// La casa di arrivo dentro il giro intero (genera.ts): tratti prima di ogni
// casa sullo stesso testo del modello, valigia ridotta, motivi e fabbisogni
// sulla valigia ridotta. Senza case il risultato non cambia.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { caricaArmadio, type RigaArmadio } from "../capo.ts";
import { generaValigia } from "../genera.ts";
import { scenarioFino } from "../casa_lungo.ts";

const casi: any[] = JSON.parse(readFileSync(new URL("./oracolo_celle_campione.json", import.meta.url), "utf8"));
const righe: Record<string, RigaArmadio[]> = {};
for (const c of JSON.parse(readFileSync(new URL("./oracolo_quantita.json", import.meta.url), "utf8"))) {
  if (c.f === "carica_armadio") righe[c.nome + ".json"] = c.args[0];
}

/** Il giro di una cella dell'oracolo, con il testo del modello registrato e senza Jev. */
function gira(c: any, opz: Record<string, unknown> = {}) {
  const { scenario, geo, meteo } = structuredClone(c.viaggio);
  return generaValigia(scenario, righe[c.armadio], {
    clima: async () => ({ geo, meteo }),
    modello: async () => ({ testo: c.grezzo }),
    jev: null,
    ...opz,
  });
}

const tShirt = (v: any) => [...v.ideali, ...v.ripieghi].filter((r: any) => r.subCategory === "T-Shirt");

test("senza case: niente giaLa ne' prudenza, valigia uguale", async () => {
  const c = casi[0];
  const prima = await gira(c);
  const conVuoto = await gira(c, { case: [] });
  assert.equal("giaLa" in prima, false);
  assert.equal("prudenza" in prima, false);
  assert.deepEqual(conVuoto.valigia, prima.valigia);
});

test("casa alla prima tappa con tante T-shirt: non partono, motivi e fabbisogni sulla valigia ridotta", async () => {
  const c = casi[0];
  const prima = await gira(c);
  assert.ok(tShirt(prima.valigia).length > 0);
  const casa = caricaArmadio([{
    id: "casa-ts", name: "T-shirt dei genitori", house_id: "h1", quantity: 99,
    ai_metadata: { category: "Upper Body", subCategory: "T-Shirt" },
  } as RigaArmadio]);
  const r = await gira(c, { case: [{ house_id: "h1", nome: "Casa dei genitori", dalla_tappa: 0, capi: casa }] });
  assert.deepEqual(tShirt(r.valigia), []);
  const tolte = new Set(tShirt(prima.valigia).map((x: any) => x.item_id));
  assert.ok(r.giaLa!.length > 0);
  assert.ok(r.giaLa!.every((g) => g.house_id === "h1" && g.tipo === "capo:T-Shirt" && tolte.has(g.capo!.item_id)));
  const motivi = (r.motivi as any).capi.map((m: any) => m.item_id);
  assert.ok(![...tolte].some((id) => motivi.includes(id)), "nessun motivo per le T-shirt rimaste a casa");
});

test("scenarioFino: le prime tappe, giorni sommati; prima tappa = niente; una tappa sola = viaggio semplice", () => {
  const c = casi[28];
  const { scenario, geo, meteo } = structuredClone(c.viaggio);
  assert.equal(scenarioFino(scenario, geo, meteo, 0), null);
  const due = scenarioFino(scenario, geo, meteo, 2)!;
  assert.deepEqual(due[0].legs.map((l: any) => l.destinazione), ["Amman", "Wadi Musa"]);
  assert.equal(due[0].giorni, scenario.legs[0].giorni + scenario.legs[1].giorni);
  assert.equal(due[1].per_tappa.length, 2);
  assert.equal(due[2].giorni, due[0].giorni);
  const una = scenarioFino(scenario, geo, meteo, 1)!;
  assert.equal(una[0].legs, undefined);
  assert.equal(una[0].destinazione, "Amman");
  assert.equal(una[0].giorni, scenario.legs[0].giorni);
  assert.equal(una[1].per_tappa, undefined);
});
