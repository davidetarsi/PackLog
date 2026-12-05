// Le voci di "Cosa manca" che una casa lungo il viaggio copre.
import { test } from "node:test";
import assert from "node:assert/strict";
import { caricaArmadio, type RigaArmadio } from "../capo.ts";
import { type CasaLungo, chiudiKitConCase, chiudiPostiConCase } from "../casa_lungo.ts";
import type { PostoApp } from "../posti.ts";

const posto = (id: string, tipo: string, copie = 1, categoria: PostoApp["categoria"] = "vestiti"): PostoApp =>
  ({ id, tipo, categoria, livello: "utile", nome: tipo, copie, motivo: null, aggiungi: "Aggiungi" });
const casa = (dalla_tappa: number, righe: Partial<RigaArmadio>[]): CasaLungo => ({
  house_id: "h1", nome: "Casa dei genitori", dalla_tappa,
  capi: caricaArmadio(righe.map((r, i) => ({ id: `c${i}`, house_id: "h1", ...r }) as RigaArmadio)),
});
const giacca = { name: "Giacca da sci", quantity: 1, ai_metadata: { category: "Outerwear", subCategory: "Ski Jacket" } };
const tShirt = (quantity: number) => ({ name: "T-shirt", quantity, ai_metadata: { category: "Upper Body", subCategory: "T-Shirt" } });

test("giacca da sci che manca e c'e' dai genitori alla prima tappa: la voce si chiude", () => {
  const p = posto("u-giacca", "Ski Jacket");
  const r = chiudiPostiConCase([p], [casa(0, [giacca])], {});
  assert.deepEqual(r.posti, []);
  assert.equal(r.giaLa.length, 1);
  assert.equal(r.giaLa[0].posto!.id, "u-giacca");
  assert.equal(r.giaLa[0].house_id, "h1");
});

test("casa raggiunta dopo la prima tappa: la voce resta (prudenza)", () => {
  const r = chiudiPostiConCase([posto("u-giacca", "Ski Jacket")], [casa(1, [giacca])], {});
  assert.equal(r.posti.length, 1);
  assert.deepEqual(r.giaLa, []);
});

test("necessaire: un prodotto per l'igiene della casa la chiude", () => {
  const r = chiudiPostiConCase([posto("e-igiene", "igiene", 1, "toiletries")], [casa(0, [{ name: "Dentifricio", quantity: 1 }])], {});
  assert.deepEqual(r.posti, []);
  assert.equal(r.giaLa[0].tipo, "ess:igiene");
});

test("copie insufficienti: la voce resta", () => {
  const r = chiudiPostiConCase([posto("q-ts", "T-Shirt", 3)], [casa(0, [tShirt(1)])], {});
  assert.equal(r.posti.length, 1);
});

test("copie gia' usate dalla valigia non contano due volte", () => {
  const r = chiudiPostiConCase([posto("q-ts", "T-Shirt", 1)], [casa(0, [tShirt(2)])], { "h1|capo:T-Shirt": 2 });
  assert.equal(r.posti.length, 1);
});

test("kit: un oggetto che la casa alla prima tappa ha resta li'; con la casa a meta' viaggio parte", () => {
  const armadio = caricaArmadio([{ id: "p-giacca", house_id: "h0", ...giacca } as RigaArmadio]);
  const aggiunti = [{ kit_id: "k-sci", item_id: "p-giacca", copie: 1 }];
  const r = chiudiKitConCase(aggiunti, [casa(0, [giacca])], armadio, { giaLa: [], capi: [] });
  assert.deepEqual(r.aggiunti, []);
  assert.deepEqual(r.giaLa.map((g) => [g.house_id, g.capo]), [["h1", { item_id: "p-giacca", quantita: 1 }]]);
  const dopo = chiudiKitConCase(aggiunti, [casa(1, [giacca])], armadio, { giaLa: [], capi: [] });
  assert.deepEqual(dopo.aggiunti, aggiunti);
  assert.deepEqual(dopo.giaLa, []);
});

test("kit: un oggetto gia' in gia_la o ancora in valigia non fa una seconda riga", () => {
  const armadio = caricaArmadio([{ id: "p-giacca", house_id: "h0", ...giacca } as RigaArmadio]);
  const aggiunti = [{ kit_id: "k-sci", item_id: "p-giacca", copie: 1 }];
  const riga = { house_id: "h1", nome: "Casa dei genitori", tipo: "capo:Ski Jacket", copie: 1, item_ids_casa: ["c0"],
    capo: { item_id: "p-giacca", quantita: 1 } };
  const gia = chiudiKitConCase(aggiunti, [casa(0, [giacca])], armadio, { giaLa: [riga], capi: [] });
  assert.deepEqual([gia.aggiunti, gia.giaLa], [[], []]);
  const inValigia = chiudiKitConCase(aggiunti, [casa(0, [giacca])], armadio, { giaLa: [], capi: [{ item_id: "p-giacca" }] });
  assert.deepEqual([inValigia.aggiunti, inValigia.giaLa], [aggiunti, []]);
});
