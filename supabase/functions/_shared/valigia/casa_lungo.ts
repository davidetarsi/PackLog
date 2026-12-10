// Casa di arrivo: gli oggetti delle case dell'utente lungo il viaggio non
// partono con lui. Disegno del 4 dicembre (docs/superpowers/specs/
// 2026-12-04-casa-di-arrivo-design.md, su wip/stato-3-novembre).
//
// Una casa rende disponibili i suoi oggetti dalla tappa in cui ci si arriva
// in poi. Per ogni tipo, dalla partenza si porta quanto basta fino a ogni
// casa, contando solo le case gia' raggiunte:
//   porta = max(0, max_j (fabbisogno fino a prima della casa j − copie nelle case prima di j))
// con l'ultimo "tratto" = il viaggio intero. I capi in partenza non restano a
// casa (li si indossa per arrivarci). Stesse regole nel banco (casa_lungo.py),
// stessi casi (test/oracolo_casa_lungo.json).
import { type Capo, radiceSempre } from "./capo.ts";
import { RADICE_DA_SOTTOCAT, RADICI_MUTANDE, RADICI_NOTTE } from "./quantita.ts";
import { type TappaRisolta, unisciTappe } from "../clima/meteo.ts";
import type { PostoApp } from "./posti.ts";
import type { KitAggiunto } from "./kit.ts";

type Record_ = Record<string, any>;

/** Una casa dell'utente lungo il viaggio, con i suoi oggetti. */
export interface CasaLungo {
  house_id: string;
  nome: string;
  /** Indice della prima tappa in quella casa (0 = dall'inizio del viaggio). */
  dalla_tappa: number;
  /** caricaArmadio(righe della casa): le copie dalla quantita' (opzioniCopie). */
  capi: Capo[];
}

/** Cio' che non parte perche' c'e' gia' in una casa. */
export interface RigaGiaLa {
  house_id: string;
  nome: string;
  tipo: string;
  copie: number;
  item_ids_casa: string[];
  /** La riga della valigia ridotta: l'oggetto di partenza e le copie tolte. */
  capo?: { item_id: string; quantita: number };
  /** La voce di "Cosa manca" intera, chiusa da una casa (chiudiPostiConCase). */
  posto?: Record_;
}

/** Copie tenute per prudenza: la casa le avrebbe, ma servono gia' prima
 *  secondo il tratto, e non scalano coi giorni (un capo singolo). */
export interface Prudenza {
  tipo: string;
  copie: number;
}

export interface EsitoCasaLungo {
  valigia: Record_;
  giaLa: RigaGiaLa[];
  prudenza: Prudenza[];
  /** Copie delle case gia' usate, per "house_id|tipo": i posti non le contano due volte. */
  usate: Record<string, number>;
}

const RADICI_CALZINI = new Set(["calz", "sock"]);

/** Intimo, calzini e notte si confrontano per famiglia; il resto (igiene,
 *  ciabatte, ...) per radice del nome. */
function chiaveEssenziale(radice: string | null | undefined): string | null {
  if (!radice || radice === "categoria") return null;
  if (RADICI_MUTANDE.has(radice)) return "ess:intimo";
  if (RADICI_CALZINI.has(radice)) return "ess:calzini";
  if (RADICI_NOTTE.has(radice)) return "ess:notte";
  return `ess:${radice}`;
}

function chiaveCapo(sub: string | null | undefined): string | null {
  const s = (sub ?? "").trim();
  return !s || s === "Other" ? null : `capo:${s}`;
}

/** Il tipo di un oggetto di una casa come capo ("capo:<sottocategoria>"). */
export function tipoDiCapo(c: Capo): string | null {
  return chiaveCapo(c.sub_fine || c.sub_category);
}

/** Il tipo di un oggetto di una casa come essenziale ("ess:<famiglia o radice>"). */
export function tipoEssenzialeDiCapo(c: Capo): string | null {
  return chiaveEssenziale(radiceSempre(c.name ?? "") || RADICE_DA_SOTTOCAT[c.sub_fine] || null);
}

/** Il tipo di una riga della valigia: i capi dalla sottocategoria (quella
 *  dello scan, se il capo di partenza c'e'), gli essenziali dalla radice. */
export function tipoDiRiga(r: Record_, perId: Map<string, Capo>, essenziale = false): string | null {
  if (essenziale) return chiaveEssenziale(r.radice);
  const g = perId.get(String(r.item_id));
  return chiaveCapo(g?.sub_fine || r.subCategory || g?.sub_category);
}

const copieDi = (r: Record_): number => r.quantita ?? 1;
const copieInCasa = (c: Capo): number => (c.copie == null ? 1 : Math.max(1, Math.trunc(c.copie)));

/** Copie per tipo in una valigia (o tratto; null = tratto vuoto). */
function copiePerTipo(v: Record_ | null, perId: Map<string, Capo>): Map<string, number> {
  const out = new Map<string, number>();
  if (!v) return out;
  const aggiungi = (r: Record_, ess: boolean) => {
    const t = tipoDiRiga(r, perId, ess);
    if (t) out.set(t, (out.get(t) ?? 0) + copieDi(r));
  };
  for (const r of [...(v.ideali ?? []), ...(v.ripieghi ?? [])]) aggiungi(r, false);
  for (const r of v.essenziali ?? []) aggiungi(r, true);
  return out;
}

/** Gli oggetti di una casa per tipo: copie e id. */
function oggettiPerTipo(casa: CasaLungo): Map<string, { copie: number; ids: string[] }> {
  const out = new Map<string, { copie: number; ids: string[] }>();
  for (const c of casa.capi) {
    for (const t of new Set([tipoDiCapo(c), tipoEssenzialeDiCapo(c)])) {
      if (!t) continue;
      const x = out.get(t) ?? { copie: 0, ids: [] };
      x.copie += copieInCasa(c);
      x.ids.push(String(c.id));
      out.set(t, x);
    }
  }
  return out;
}

/**
 * Riduce la valigia [intera] con le case lungo il viaggio. [tratti][i] e' la
 * valigia dall'inizio a prima della casa [case_][i] (null se ci si arriva alla
 * prima tappa). [armadio] sono i capi di partenza (per la sottocategoria).
 */
export function riduciConCase(intera: Record_, tratti: (Record_ | null)[], case_: CasaLungo[],
  armadio: Capo[]): EsitoCasaLungo {
  const perId = new Map(armadio.map((g) => [String(g.id), g]));
  const ordine = case_.map((casa, i) => ({ casa, tratto: tratti[i] ?? null }))
    .sort((a, b) => a.casa.dalla_tappa - b.casa.dalla_tappa);
  const oggetti = ordine.map((x) => oggettiPerTipo(x.casa));
  const fabbisogni = ordine.map((x) => copiePerTipo(x.tratto, perId));
  const totali = copiePerTipo(intera, perId);

  const valigia: Record_ = structuredClone(intera);
  const giaLa: RigaGiaLa[] = [];
  const prudenza: Prudenza[] = [];
  const usate: Record<string, number> = {};

  // Copie libere per oggetto: un oggetto della casa che vale come capo e come
  // essenziale (calzini da sci) si usa una volta sola. I capi vengono prima.
  const liberi = ordine.map((x) => new Map(x.casa.capi.map((c) => [String(c.id), copieInCasa(c)])));
  const tipiDi = ordine.map((x) => new Map(x.casa.capi.map((c) =>
    [String(c.id), [...new Set([tipoDiCapo(c), tipoEssenzialeDiCapo(c)])].filter((t): t is string => !!t)])));
  const libere = (j: number, tipo: string) =>
    (oggetti[j].get(tipo)?.ids ?? []).reduce((n, id) => n + (liberi[j].get(id) ?? 0), 0);
  const usa = (j: number, tipo: string, n: number) => {
    const casa = ordine[j].casa;
    for (const id of oggetti[j].get(tipo)?.ids ?? []) {
      const qui = Math.min(liberi[j].get(id) ?? 0, n);
      if (qui <= 0) continue;
      liberi[j].set(id, liberi[j].get(id)! - qui);
      n -= qui;
      for (const t of tipiDi[j].get(id) ?? []) {
        const k = `${casa.house_id}|${t}`;
        usate[k] = (usate[k] ?? 0) + qui;
      }
      if (n <= 0) return;
    }
  };

  for (const [tipo, totale] of totali) {
    const inCase = oggetti.map((_, j) => libere(j, tipo));
    const somma = inCase.reduce((a, b) => a + b, 0);
    if (somma === 0) continue;
    // Il vincolo piu' stretto fra i tratti (prima della casa j) e il viaggio intero.
    let porta = Math.max(0, totale - somma), legante = totale;
    let gia = 0;
    for (let j = 0; j < ordine.length; j++) {
      const serve = (fabbisogni[j].get(tipo) ?? 0) - gia;
      if (serve > porta) {
        porta = serve;
        legante = fabbisogni[j].get(tipo) ?? 0;
      }
      gia += inCase[j];
    }
    const base = Math.max(0, totale - somma);
    // Prudenza: solo per i capi che non scalano coi giorni (il tratto ne vuole
    // quanti il viaggio intero): le T-shirt di Roma servono davvero.
    if (porta > base && legante === totale) prudenza.push({ tipo, copie: porta - base });

    let daTogliere = totale - porta;
    if (daTogliere <= 0) continue;
    const essenziale = tipo.startsWith("ess:");
    const liste: Record_[][] = essenziale ? [valigia.essenziali ?? []] : [valigia.ripieghi ?? [], valigia.ideali ?? []];
    const restanti = [...inCase];
    for (const lista of liste) {
      for (let i = lista.length - 1; i >= 0 && daTogliere > 0; i--) {
        const r = lista[i];
        if (r.in_partenza || tipoDiRiga(r, perId, essenziale) !== tipo) continue;
        let tolte = Math.min(copieDi(r), daTogliere);
        daTogliere -= tolte;
        r.quantita = copieDi(r) - tolte;
        // Le copie tolte vanno alle case nell'ordine del percorso.
        for (let j = 0; j < ordine.length && tolte > 0; j++) {
          const qui = Math.min(restanti[j], tolte);
          if (qui <= 0) continue;
          restanti[j] -= qui;
          tolte -= qui;
          const casa = ordine[j].casa;
          giaLa.push({
            house_id: casa.house_id, nome: casa.nome, tipo, copie: qui,
            item_ids_casa: oggetti[j].get(tipo)?.ids ?? [],
            capo: { item_id: String(r.item_id), quantita: qui },
          });
          usa(j, tipo, qui);
        }
        if (r.quantita <= 0) lista.splice(i, 1);
      }
    }
  }
  return { valigia, giaLa, prudenza, usate };
}

/**
 * Il tratto del viaggio prima della tappa [tappa]: scenario, geo e meteo delle
 * tappe 0..tappa-1, per valigiaDa. null se [tappa] <= 0 (la casa e' la prima
 * tappa: prima non serve niente). Con una tappa sola il viaggio torna nella
 * forma a destinazione unica che valigiaDa gia' conosce.
 */
export function scenarioFino(sc: Record_, geo: Record_, meteo: Record_, tappa: number):
  [Record_, Record_, Record_] | null {
  if (tappa <= 0) return null;
  const perTappa: TappaRisolta[] = (geo.per_tappa ?? []).slice(0, tappa);
  const legs: Record_[] = (sc.legs ?? []).slice(0, tappa);
  if (!legs.length || !perTappa.length) return null;
  const giorni = legs.reduce((n, l) => n + (l.giorni ?? 0), 0);
  if (legs.length === 1) {
    const { legs: _l, ...resto } = sc;
    const t = perTappa[0];
    return [
      { ...resto, giorni, destinazione: legs[0].destinazione, attivita: [...(legs[0].attivita ?? [])] },
      { ...t.geo, nome: t.destinazione },
      { ...t.meteo, giorni },
    ];
  }
  const [g, m] = unisciTappe(perTappa);
  return [{ ...sc, legs, giorni }, g, m];
}

/** Le radici dell'igiene: una voce "igiene" di Cosa manca si chiude con uno qualunque. */
const RADICI_IGIENE = new Set(["beauty", "trousse", "necessaire", "nécessaire", "washbag", "toilette",
  "spazzolin", "dentifric", "shampoo", "deodorant"]);
const FAMIGLIE_ESSENZIALI = new Set(["intimo", "calzini", "notte"]);

/** La chiave di una voce di Cosa manca: famiglia o sottocategoria (null = generica). */
function chiaveDelPosto(p: PostoApp): string | null {
  if (p.tipo === "igiene") return "ess:igiene";
  if (FAMIGLIE_ESSENZIALI.has(p.tipo)) return `ess:${p.tipo}`;
  return chiaveCapo(p.tipo);
}

/**
 * Le voci di Cosa manca che una casa copre escono dai posti ed entrano in
 * giaLa, intere (l'app le rimette con "Portalo comunque"). Prudenza: le voci
 * non dicono per quali tappe servono, quindi le chiude solo una casa raggiunta
 * alla prima tappa. [usate] sono le copie gia' tolte dalla valigia
 * (riduciConCase): non contano due volte, e si aggiornano.
 */
export function chiudiPostiConCase(posti: PostoApp[], case_: CasaLungo[], usate: Record<string, number>):
  { posti: PostoApp[]; giaLa: RigaGiaLa[] } {
  const subito = case_.filter((c) => c.dalla_tappa === 0).map((casa) => ({ casa, oggetti: oggettiPerTipo(casa) }));
  const restano: PostoApp[] = [];
  const giaLa: RigaGiaLa[] = [];
  for (const p of posti) {
    const chiave = chiaveDelPosto(p);
    let chiusa = false;
    for (const { casa, oggetti } of chiave ? subito : []) {
      const chiavi = chiave === "ess:igiene"
        ? [...oggetti.keys()].filter((t) => RADICI_IGIENE.has(t.slice(4)))
        : [chiave!].filter((t) => oggetti.has(t));
      const libere = chiavi.reduce((n, t) => n + oggetti.get(t)!.copie - (usate[`${casa.house_id}|${t}`] ?? 0), 0);
      if (libere < p.copie) continue;
      // Le copie usate si scalano dalle chiavi nell'ordine, fino a quelle della voce.
      let daUsare = p.copie;
      for (const t of chiavi) {
        const k = `${casa.house_id}|${t}`;
        const qui = Math.min(oggetti.get(t)!.copie - (usate[k] ?? 0), daUsare);
        if (qui <= 0) continue;
        usate[k] = (usate[k] ?? 0) + qui;
        daUsare -= qui;
      }
      giaLa.push({
        house_id: casa.house_id, nome: casa.nome, tipo: chiave!, copie: p.copie,
        item_ids_casa: chiavi.flatMap((t) => oggetti.get(t)!.ids), posto: p,
      });
      chiusa = true;
      break;
    }
    if (!chiusa) restano.push(p);
  }
  return { posti: restano, giaLa };
}

/**
 * Gli oggetti dei kit di partenza che una casa ha gia': restano li' solo se
 * tutte le case si raggiungono alla prima tappa (prudenza, come per i posti) e
 * la casa ne ha almeno le copie del kit. Il confronto e' con tutte le copie
 * della casa, non con quelle libere: kit e valigia chiedono le stesse cose
 * (le T-shirt del kit "mare" sono le T-shirt della valigia).
 */
export function chiudiKitConCase(aggiunti: KitAggiunto[], case_: CasaLungo[], armadio: Capo[],
  valigia: { giaLa: RigaGiaLa[]; capi: { item_id: string }[] }):
  { aggiunti: KitAggiunto[]; giaLa: RigaGiaLa[] } {
  if (!case_.length || case_.some((c) => c.dalla_tappa !== 0)) return { aggiunti, giaLa: [] };
  // Un oggetto gia' lasciato a casa dalla valigia ha la sua riga: il kit non ne
  // aggiunge un'altra. Uno che parte comunque (e' fra i capi) resta nel kit.
  const giaLasciati = new Set(valigia.giaLa.flatMap((g) => (g.capo ? [g.capo.item_id] : [])));
  const inValigia = new Set(valigia.capi.map((c) => String(c.item_id)));
  const perId = new Map(armadio.map((g) => [String(g.id), g]));
  const conOggetti = case_.map((casa) => ({ casa, oggetti: oggettiPerTipo(casa) }));
  const restano: KitAggiunto[] = [];
  const giaLa: RigaGiaLa[] = [];
  for (const a of aggiunti) {
    if (giaLasciati.has(String(a.item_id))) continue;
    if (inValigia.has(String(a.item_id))) {
      restano.push(a);
      continue;
    }
    const g = perId.get(String(a.item_id));
    const tipi = g ? [tipoDiCapo(g), tipoEssenzialeDiCapo(g)].filter((t): t is string => !!t) : [];
    const dove = conOggetti.map(({ casa, oggetti }) => ({ casa, tipo: tipi.find((t) => (oggetti.get(t)?.copie ?? 0) >= a.copie), oggetti }))
      .find((x) => x.tipo);
    if (!dove) {
      restano.push(a);
      continue;
    }
    giaLa.push({
      house_id: dove.casa.house_id, nome: dove.casa.nome, tipo: dove.tipo!, copie: a.copie,
      item_ids_casa: dove.oggetti.get(dove.tipo!)!.ids, capo: { item_id: String(a.item_id), quantita: a.copie },
    });
  }
  return { aggiunti: restano, giaLa };
}
