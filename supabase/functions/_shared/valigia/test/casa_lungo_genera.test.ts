// La casa di arrivo dentro il giro intero (genera.ts): tratti prima di ogni
// casa sullo stesso testo del modello, valigia ridotta, motivi e fabbisogni
// sulla valigia ridotta. Senza case il risultato non cambia.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { caricaArmadio, type RigaArmadio } from "../capo.ts";
import { generaValigia } from "../genera.ts";
import { scenarioFino } from "../casa_lungo.ts";
import { postiApp } from "../posti.ts";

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

/** Le voci di Cosa manca del giro, come in pack-trip. */
function posti(c: any, r: any): string[] {
  const { scenario } = c.viaggio;
  const viaggio = { ...scenario, ...(scenario.legs?.length
    ? { tappe: scenario.legs.map((l: any) => ({ nome: l.destinazione, giorni: l.giorni, attivita: l.attivita })) }
    : { destinazione: { nome: scenario.destinazione } }) };
  const salvate = new Map(righe[c.armadio].map((g) => [String(g.id), (g as any).quantity ?? null]));
  return postiApp(r.valigia, r.motivi, salvate, {
    meteo: r.meteo, viaggio, armadio: caricaArmadio(righe[c.armadio]), fabbisogni: r.fabbisogni,
  }).posti.map((p) => `${p.tipo}×${p.copie}`);
}

/** Le voci nuove o piu' grandi di [dopo] rispetto a [prima] (stesso tipo con
 *  meno copie va bene: la casa copre una parte). */
function inPiu(prima: string[], dopo: string[]): string[] {
  const copie = (xs: string[]) => {
    const m = new Map<string, number>();
    for (const x of xs) {
      const [t, n] = x.split("×");
      m.set(t, (m.get(t) ?? 0) + Number(n));
    }
    return m;
  };
  const p = copie(prima), d = copie(dopo);
  return [...d].filter(([t, n]) => n > (p.get(t) ?? 0)).map(([t, n]) => `${t}×${n}`);
}

test("Cosa manca non chiede cio' che e' rimasto a casa (essenziali e igiene)", async () => {
  const c = casi[0];
  const prima = await gira(c);
  // La casa ha tutti gli essenziali della valigia, in abbondanza.
  const casa = caricaArmadio((prima.valigia.essenziali as any[]).map((e, i) => ({
    id: `casa-${i}`, name: e.item, house_id: "h1", quantity: 99,
  }) as RigaArmadio));
  const r = await gira(c, { case: [{ house_id: "h1", nome: "Casa dei genitori", dalla_tappa: 0, capi: casa }] });
  assert.ok(r.giaLa!.some((g) => g.tipo.startsWith("ess:")), "gli essenziali restano a casa");
  assert.deepEqual(inPiu(posti(c, prima), posti(c, r)), [], "nessuna voce nuova in Cosa manca");
});

test("a tappe, casa alla seconda tappa con tutto: nessuna voce nuova in Cosa manca", async () => {
  const c = casi[28];
  const prima = await gira(c);
  const v = prima.valigia as any;
  const armadio = new Map(caricaArmadio(righe[c.armadio]).map((g) => [g.id, g]));
  const casa = caricaArmadio([...v.ideali, ...v.ripieghi, ...v.essenziali].map((x: any, i: number) => {
    const g = armadio.get(String(x.item_id));
    return { id: `casa-${i}`, name: x.item, house_id: "h1", quantity: 99,
      ai_metadata: g?.has_metadata ? { category: g.category, subCategory: g.sub_fine || g.sub_category } : undefined,
    } as RigaArmadio;
  }));
  const r = await gira(c, { case: [{ house_id: "h1", nome: "Casa dei genitori", dalla_tappa: 1, capi: casa }] });
  assert.deepEqual(inPiu(posti(c, prima), posti(c, r)), []);
});
