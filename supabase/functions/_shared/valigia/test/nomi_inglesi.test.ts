// Un armadio scritto in inglese da' la stessa valigia dello stesso armadio in
// italiano (24 novembre 2026: la build di test chiuso usa gli armadi
// mediterraneo e femminile con i nomi in inglese). Le regole che leggono il
// nome del capo (intimo, calze, collant, notte, ciabatte, capi estivi)
// riconoscono anche le parole inglesi.
// Uso: node --test test/nomi_inglesi.test.ts
// (ORACOLO_CELLE=file per tutte le valigie: esporta_oracolo.py celle FILE)
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { caricaArmadio, radiceSempre, type RigaArmadio } from "../capo.ts";
import { essenzialiPerViaggio, quantityFor } from "../quantita.ts";
import { capoEstivo } from "../regole_capi.ts";
import { strategySlots } from "../slots.ts";
import { strategySlotsMultitappa } from "../tappe.ts";

const casi: any[] = JSON.parse(readFileSync(process.env.ORACOLO_CELLE
  ?? new URL("./oracolo_celle_campione.json", import.meta.url), "utf8"));
// Gli armadi del banco, anche nella versione inglese (armadi_inglesi.py): "wardrobe_femminile_en".
const righe: Record<string, RigaArmadio[]> = {};
for (const c of JSON.parse(readFileSync(new URL("./oracolo_quantita.json", import.meta.url), "utf8"))) {
  if (c.f === "carica_armadio") righe[c.nome] = c.args[0];
}
const italiani: Record<string, RigaArmadio[]> = {};
const inglesi: Record<string, RigaArmadio[]> = {};
for (const a of ["wardrobe_mediterraneo", "wardrobe_femminile"]) {
  italiani[a + ".json"] = righe[a];
  inglesi[a + ".json"] = righe[a + "_en"];
}

/** Riporta in italiano i nomi dei capi dentro la valigia inglese, per confrontarla. */
function inItaliano(x: unknown, armadio: string): unknown {
  const coppie = inglesi[armadio].map((r, i) => [r.name, italiani[armadio][i].name] as const)
    .filter(([en, it]) => en !== it).sort((a, b) => b[0].length - a[0].length);
  return JSON.parse(JSON.stringify(x), (_k, v) => {
    if (typeof v !== "string") return v;
    for (const [en, it] of coppie) v = v.split(en).join(it);
    return v;
  });
}

function valigia(c: any, righe: RigaArmadio[]): unknown {
  const items = caricaArmadio(righe);
  const r = c.tipo === "singola" ? strategySlots(c.grezzo, items, structuredClone(c.args))
    : strategySlotsMultitappa(c.grezzo, items, structuredClone(c.args));
  return JSON.parse(JSON.stringify(r));
}

test("radici inglesi dell'intimo, della notte e delle ciabatte", () => {
  for (const [nome, radice] of [
    ["White undershirt", "intim"], ["Black 40-denier tights", "collant"], ["Pantyhose", "collant"],
    ["Nude bra", "reggisen"], ["Sports bra", "reggisen"], ["Bras", "reggisen"],
    ["Lace panties", "mutand"], ["Cotton knickers", "mutand"], ["Black thong", "perizoma"],
    ["Nightgown", "camicia da notte"], ["Nightdress", "camicia da notte"],
    ["Pool slides", "ciabatt"], ["Slippers", "ciabatt"],
    ["Toothbrush", "spazzolin"], ["Toothpaste", "dentifric"],
  ] as const) assert.equal(radiceSempre(nome), radice, nome);
  for (const nome of ["Gold bracelet", "Zebra print scarf", "Brass buttons coat"]) {
    assert.notEqual(radiceSempre(nome), "reggisen", nome);
  }
});

test("lino e capi estivi anche in inglese", () => {
  for (const nome of ["White linen shirt", "Light summer jeans", "Summer dress"]) {
    assert.ok(capoEstivo(nome, "Shirt", 2, []), nome);
  }
  assert.ok(!capoEstivo("Linenless shirt", "Shirt", 2, []));
});

test("slip e briefs: un pezzo al giorno", () => {
  for (const sub of ["Underwear", "Other", ""]) {
    assert.equal(quantityFor(sub, "Cotton briefs", 5, false), quantityFor(sub, "Slip di cotone", 5, false), sub);
  }
});

test("essenziali uguali con l'armadio in inglese", () => {
  for (const armadio of Object.keys(inglesi)) {
    const it = caricaArmadio(italiani[armadio]), en = caricaArmadio(inglesi[armadio]);
    for (const [giorni, lav, tmax, mare, cammino] of [
      [5, false, 16, false, false], [5, false, 30, true, false], [10, true, 12, false, false],
      [14, false, 27, true, false], [7, false, 18, false, true], [3, false, null, false, false],
    ] as const) {
      const a = essenzialiPerViaggio(it, giorni, lav, tmax, cammino, mare);
      const b = essenzialiPerViaggio(en, giorni, lav, tmax, cammino, mare);
      assert.deepEqual(b.map((e) => [e.item_id, e.radice, e.quantita]), a.map((e) => [e.item_id, e.radice, e.quantita]),
        `${armadio} ${giorni} giorni ${tmax}°C mare=${mare} cammino=${cammino}`);
    }
  }
});

test("valigie registrate: stessa valigia con l'armadio in inglese", () => {
  const nostri = casi.filter((c) => inglesi[c.armadio]);
  assert.ok(nostri.length > 0);
  for (const c of nostri) {
    // Anche sull'italiana: "Sunglasses" e' pure una sottocategoria, va tradotta uguale.
    const it = inItaliano(valigia(c, italiani[c.armadio]), c.armadio);
    const en = inItaliano(valigia(c, inglesi[c.armadio]), c.armadio);
    assert.deepEqual(en, it, `${c.insieme}/${c.armadio}/${c.id}`);
  }
});
