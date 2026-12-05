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

  for (const [tipo, totale] of totali) {
    const inCase = oggetti.map((o) => o.get(tipo)?.copie ?? 0);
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
          const k = `${casa.house_id}|${tipo}`;
          usate[k] = (usate[k] ?? 0) + qui;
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
