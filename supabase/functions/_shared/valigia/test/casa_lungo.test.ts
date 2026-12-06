// Il passo della casa di arrivo sui capi e sugli essenziali, con i casi
// condivisi col banco (oracolo_casa_lungo.json, uguale a casa_lungo_casi.json).
import { test } from "node:test";
import assert from "node:assert/strict";
import { type CasaLungo, riduciConCase } from "../casa_lungo.ts";
import type { Capo } from "../capo.ts";

const casi = JSON.parse(await Deno.readTextFile(new URL("./oracolo_casa_lungo.json", import.meta.url)));

for (const caso of casi) {
  test(`casa lungo: ${caso.nome}`, () => {
    const r = riduciConCase(caso.intera, caso.tratti, caso.case as CasaLungo[], caso.armadio as Capo[]);
    assert.deepStrictEqual(JSON.parse(JSON.stringify(r)), caso.atteso);
  });
}
