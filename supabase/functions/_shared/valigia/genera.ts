// La regia del generatore: dal viaggio e dall'armadio alla valigia con i suoi
// motivi. Come riesegui_cella e la run dal vivo del bench: una sola chiamata
// al modello per viaggio (anche a tappe), Jev in parallelo, poi il codice.
// TypeScript puro: modello, Jev e meteo arrivano da fuori.
import { caricaArmadio, type RigaArmadio } from "./capo.ts";
import { type ChiediJev, datiJev, type DatiJev, type ProfiloNoto } from "./jev.ts";
import { motiviValigia, percheValigia, tagArmadio } from "./motivi.ts";
import type { Lingua } from "../lingua.ts";
import { attivitaScenario, promptValigia } from "./prompt.ts";
import { parseJsonBlock, strategySlots } from "./slots.ts";
import { strategySlotsMultitappa } from "./tappe.ts";
import { analizzaFabbisogni, type AnalisiFabbisogni } from "./fabbisogni.ts";
import { type CasaLungo, type Prudenza, riduciConCase, type RigaGiaLa, scenarioFino } from "./casa_lungo.ts";

type Record_ = Record<string, any>;

export { scenarioDaApp, type ViaggioApp } from "./contesto_viaggio.ts";

export type Uso = Record<string, unknown>;
export type ChiediModello = (prompt: string) => Promise<{ testo: string; uso?: Uso }>;

export interface Servizi {
  /** Geo e meteo del viaggio (clima/meteo.ts climaViaggio). */
  clima(sc: Record_): Promise<{ geo: Record_; meteo: Record_ }>;
  modello: ChiediModello;
  /** null: si va avanti senza Jev. */
  jev: ChiediJev | null;
  profiliNoti?: Record<string, ProfiloNoto>;
  /** La lingua dei motivi e della scheda "perche'"; predefinita l'italiano del bench. */
  lingua?: Lingua;
  /** Le case dell'utente lungo il viaggio (casa_lungo.ts): i loro oggetti non partono. */
  case?: CasaLungo[];
}

export interface Risultato {
  valigia: Record_;
  /** Analisi interna condivisa: non viene serializzata nel payload della valigia. */
  fabbisogni: AnalisiFabbisogni;
  motivi: Record_;
  perche: Record_[];
  geo: Record_;
  meteo: Record_;
  jev: { profili_nuovi: Record<string, ProfiloNoto>; errori: string[] };
  uso?: Uso;
  /** Per verifiche e log, non per il client: prompt, risposta grezza e dati di Jev. */
  diagnostica: { prompt: string; testo: string; jev: Partial<DatiJev> };
  /** Solo con Servizi.case: cio' che resta nelle case, i capi tenuti per prudenza
   *  e le copie delle case gia' usate (per i posti). */
  giaLa?: RigaGiaLa[];
  prudenza?: Prudenza[];
  usate?: Record<string, number>;
}

/** Il cuore: dato il testo del modello e i dati di Jev, la valigia (come riesegui_cella). */
export function valigiaDa(testo: string, sc: Record_, geo: Record_, meteo: Record_, righe: RigaArmadio[],
  jev: Partial<DatiJev>): Record_ {
  const items = caricaArmadio(righe);
  const extra: Record_ = {};
  for (const k of ["voti_scarpe", "profili_capi", "scarti_capi", "classi_viaggio"] as const) {
    if (jev[k]) extra[k] = jev[k];
  }
  if (geo.per_tappa?.length) {
    return strategySlotsMultitappa(testo, items, { sc, geo, bagaglio: sc.bagaglio ?? "", ...extra });
  }
  if (meteo.temp_min_assoluta != null) extra.temp_min_assoluta = meteo.temp_min_assoluta;
  return strategySlots(testo, items, {
    giorni: sc.giorni, lavatrice: sc.lavatrice, attivita: attivitaScenario(sc),
    temp_min: meteo.temp_min_media ?? null, temp_max: meteo.temp_max_media ?? null,
    bagaglio: sc.bagaglio ?? "", giorni_pioggia: meteo.giorni_di_pioggia ?? null,
    intensita: sc.intensita ?? null, quota_m: geo.altitudine_m ?? null, ...extra,
  });
}

/** Tutto il giro: meteo, poi modello e Jev insieme, poi valigia e motivi. */
export async function generaValigia(sc: Record_, righe: RigaArmadio[], s: Servizi): Promise<Risultato> {
  const { geo, meteo } = await s.clima(sc);
  const prompt = promptValigia(sc, geo, meteo);
  const nessunJev: DatiJev = { profili_nuovi: {}, errori: ["Jev non configurato"] };
  const [risposta, jev] = await Promise.all([
    s.modello(prompt),
    s.jev ? datiJev(sc, geo, meteo, caricaArmadio(righe), s.jev, s.profiliNoti ?? {}) : nessunJev,
  ]);
  const intera = valigiaDa(risposta.testo, sc, geo, meteo, righe, jev);
  // Con le case lungo il viaggio: la valigia di ogni tratto prima di una casa,
  // sullo stesso testo del modello, e la valigia ridotta. Motivi e fabbisogni
  // si calcolano sulla valigia che parte davvero.
  const conCase = s.case?.length ? riduciConCase(intera, s.case.map((casa) => {
    const tratto = scenarioFino(sc, geo, meteo, casa.dalla_tappa);
    return tratto ? valigiaDa(risposta.testo, tratto[0], tratto[1], tratto[2], righe, jev) : null;
  }), s.case, caricaArmadio(righe)) : null;
  const valigia = conCase?.valigia ?? intera;
  const v = { scenario: sc, meteo, slots: valigia };
  const tag = tagArmadio(righe);
  const motivi = motiviValigia(v, tag, s.lingua);
  const viaggio = { ...sc, ...(sc.legs?.length ? {
    tappe: sc.legs.map((l: Record_) => ({ nome: l.destinazione, giorni: l.giorni, attivita: l.attivita })),
  } : { destinazione: { nome: sc.destinazione } }) };
  const fabbisogni = analizzaFabbisogni(valigia, caricaArmadio(righe), viaggio, meteo, {
    motivi: motivi as { capi: Record_[]; essenziali: Record_[] },
    salvate: new Map(righe.map((g) => [String(g.id), g.quantity ?? null])),
  });
  if (conCase) {
    // Cio' che manca all'armadio si guarda sulla valigia intera: quella ridotta
    // ha i vuoti lasciati dalle case, che Cosa manca chiederebbe di nuovo. Le
    // copie che mancano restano quelle della valigia che parte.
    const daIntera = analizzaFabbisogni(intera, caricaArmadio(righe), viaggio, meteo);
    fabbisogni.mancanti = daIntera.mancanti;
    fabbisogni.essenzialiMancanti = daIntera.essenzialiMancanti;
  }
  return {
    valigia, fabbisogni, motivi, perche: percheValigia(v, tag, motivi, s.lingua), geo, meteo,
    jev: { profili_nuovi: jev.profili_nuovi, errori: jev.errori }, uso: risposta.uso,
    diagnostica: { prompt, testo: risposta.testo, jev },
    ...(conCase ? { giaLa: conCase.giaLa, prudenza: conCase.prudenza, usate: conCase.usate } : {}),
  };
}

// ── Il modello: la chiamata vera e' in ../claude.ts ─────────────────────────

/** Tetto di uscita della valigia: il ragionamento di Claude Haiku 5.5 rientra
 *  in max_tokens (con gpt-4o-mini erano 2500). */
export const MAX_TOKENS_VALIGIA = 8000;

/** Una risposta del modello che non e' un JSON leggibile si richiede una volta. */
export function conRiprova(chiedi: ChiediModello, tentativi = 2): ChiediModello {
  return async (prompt) => {
    for (let i = 1; ; i++) {
      const r = await chiedi(prompt);
      try {
        parseJsonBlock(r.testo);
        return r;
      } catch (e) {
        if (i >= tentativi) throw new Error(`risposta del modello non leggibile: ${(e as Error).message}`);
      }
    }
  };
}
