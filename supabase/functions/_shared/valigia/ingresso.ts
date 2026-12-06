// Controllo del viaggio che arriva dall'app: il client puo' mandare qualsiasi
// cosa, e ogni campo finisce in un prompt pagato o in una richiesta a Open-Meteo.
import type { ViaggioApp } from "./genera.ts";
import type { Luogo, Tappa } from "../clima/meteo.ts";

export const MAX_GIORNI = 60;
export const MAX_TAPPE = 8;
export const MAX_ATTIVITA = 20;
export const MAX_TESTO = 80;
/** Oltre questi giorni di fila senza lavatrice la valigia deve averne una. */
export const GIORNI_MAX_SENZA_LAVATRICE = 5;

/** Limiti dei kit (come MAX_CAPI: oltre, la richiesta e' rifiutata). */
export const MAX_KIT = 50;
export const MAX_OGGETTI_KIT = 50;
export const MAX_COPIE_KIT = 99;

export class IngressoNonValido extends Error {}

/** L'armadio vuoto e' ammesso solo per l'app che chiede i posti (`posti: true`):
 * le versioni vecchie ignorano i posti e ricevono ancora il 422 "Wardrobe is empty",
 * senza consumare un credito AI. */
export function armadioVuotoAmmesso(body: Record<string, unknown>): boolean {
  return body.posti === true;
}

const no = (m: string): never => { throw new IngressoNonValido(m); };

function testo(x: unknown, campo: string, obbligatorio = false): string | null {
  if (x == null || x === "") return obbligatorio ? no(`manca '${campo}'`) : null;
  if (typeof x !== "string") return no(`'${campo}' deve essere un testo`);
  const t = x.trim();
  if (t.length > MAX_TESTO) return no(`'${campo}' troppo lungo (max ${MAX_TESTO} caratteri)`);
  return t || (obbligatorio ? no(`manca '${campo}'`) : null);
}

function giorni(x: unknown, campo: string): number {
  if (typeof x !== "number" || !Number.isInteger(x) || x < 1 || x > MAX_GIORNI) {
    return no(`'${campo}' deve essere un intero fra 1 e ${MAX_GIORNI}`);
  }
  return x;
}

function lavatrice(x: unknown, campo: string): boolean | null {
  if (x == null) return null;
  if (typeof x !== "boolean") return no(`'${campo}' deve essere vero o falso`);
  return x;
}

/** Vero solo se almeno una tappa ha la lavatrice e nessuna serie di giorni senza
 *  lavatrice supera GIORNI_MAX_SENZA_LAVATRICE (una tappa con lavatrice azzera la serie). */
export function lavatriceDaTappe(tappe: { giorni: number; lavatrice: boolean }[]): boolean {
  let serie = 0;
  let almeno = false;
  for (const t of tappe) {
    if (t.lavatrice) {
      almeno = true;
      serie = 0;
    } else {
      serie += t.giorni;
      if (serie > GIORNI_MAX_SENZA_LAVATRICE) return false;
    }
  }
  return almeno;
}

/** L'alloggio del viaggio dalle tappe: uno solo se sono tutti uguali, altrimenti
 *  "hotel (Islanda), appartamento (Olanda)". */
export function alloggioDaTappe(tappe: { nome: string; alloggio: string | null }[]): string | null {
  const dati = tappe.filter((t) => t.alloggio);
  if (!dati.length) return null;
  if (new Set(dati.map((t) => t.alloggio)).size === 1) return dati[0].alloggio;
  return dati.map((t) => `${t.alloggio} (${t.nome})`).join(", ");
}

function attivita(x: unknown, campo: string): string[] {
  if (x == null) return [];
  if (!Array.isArray(x)) return no(`'${campo}' deve essere un elenco`);
  if (x.length > MAX_ATTIVITA) return no(`'${campo}': al massimo ${MAX_ATTIVITA} attivita'`);
  return x.map((a, i) => testo(a, `${campo}[${i}]`, true)!);
}

function luogo(x: unknown, campo: string): Luogo {
  if (!x || typeof x !== "object") return no(`manca '${campo}'`);
  const l = x as Record<string, unknown>;
  const lat = l.lat, lon = l.lon;
  if (typeof lat !== "number" || !Number.isFinite(lat) || lat < -90 || lat > 90) return no(`'${campo}.lat' non valida`);
  if (typeof lon !== "number" || !Number.isFinite(lon) || lon < -180 || lon > 180) return no(`'${campo}.lon' non valida`);
  return { nome: testo(l.nome, `${campo}.nome`, true)!, paese: testo(l.paese, `${campo}.paese`), lat, lon,
    timezone: testo(l.timezone, `${campo}.timezone`) };
}

/** "AAAA-MM-GG" di una data vera, entro due anni da oggi. */
export function data(x: unknown, oggi: string): string {
  if (typeof x !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(x)) return no("'data_inizio' deve essere AAAA-MM-GG");
  const t = Date.parse(x + "T00:00:00Z");
  if (Number.isNaN(t) || new Date(t).toISOString().slice(0, 10) !== x) return no("'data_inizio' non e' una data");
  const g = (t - Date.parse(oggi + "T00:00:00Z")) / 86400000;
  if (g < -1 || g > 730) return no("'data_inizio' fuori intervallo (da ieri a due anni)");
  return x;
}

/** Il viaggio controllato. A tappe i giorni sono la somma delle tappe. */
export function validaViaggio(x: unknown, oggi: string, conDettagli = true): ViaggioApp {
  if (!x || typeof x !== "object" || Array.isArray(x)) return no("manca il viaggio");
  const v = x as Record<string, unknown>;
  const out: ViaggioApp = { data_inizio: data(v.data_inizio, oggi), giorni: 0 };
  let perTappa: { nome: string; giorni: number; alloggio: string | null; lavatrice: boolean }[] | null = null;
  if (v.tappe != null) {
    if (!Array.isArray(v.tappe) || !v.tappe.length) return no("'tappe' deve essere un elenco non vuoto");
    if (v.tappe.length > MAX_TAPPE) return no(`al massimo ${MAX_TAPPE} tappe`);
    out.tappe = v.tappe.map((t, i): Tappa => ({
      ...luogo(t, `tappe[${i}]`),
      giorni: giorni((t as Record<string, unknown>).giorni, `tappe[${i}].giorni`),
      attivita: attivita((t as Record<string, unknown>).attivita, `tappe[${i}].attivita`),
    }));
    if (conDettagli) {
      perTappa = v.tappe.map((t, i) => {
        const r = t as Record<string, unknown>;
        return {
          nome: out.tappe![i].nome,
          giorni: out.tappe![i].giorni,
          alloggio: testo(r.alloggio, `tappe[${i}].alloggio`),
          lavatrice: lavatrice(r.lavatrice, `tappe[${i}].lavatrice`) ?? false,
        };
      });
    }
    out.giorni = out.tappe.reduce((n, t) => n + t.giorni, 0);
    if (out.giorni > MAX_GIORNI) return no(`viaggio troppo lungo (max ${MAX_GIORNI} giorni)`);
    if (v.giorni != null && v.giorni !== out.giorni) return no("'giorni' diverso dalla somma delle tappe");
  } else {
    out.destinazione = luogo(v.destinazione, "destinazione");
    out.giorni = giorni(v.giorni, "giorni");
  }
  if (!conDettagli) return out;
  out.attivita = attivita(v.attivita, "attivita");
  out.bagaglio = testo(v.bagaglio, "bagaglio");
  // Formato vecchio (alloggio e lavatrice del viaggio) se c'e', altrimenti dalle tappe.
  const alloggioViaggio = testo(v.alloggio, "alloggio");
  const lavatriceViaggio = lavatrice(v.lavatrice, "lavatrice");
  if (perTappa) {
    out.alloggio = alloggioViaggio ?? alloggioDaTappe(perTappa);
    out.lavatrice = lavatriceViaggio ?? lavatriceDaTappe(perTappa);
  } else {
    out.alloggio = alloggioViaggio;
    out.lavatrice = lavatriceViaggio ?? false;
  }
  return out;
}

/** Gli id dei mezzi del viaggio (`trip.mezzi`): elenco di testi, facoltativo. */
export function validaMezzi(x: unknown): string[] {
  return attivita(x, "mezzi");
}

/** Le attivita' del viaggio e di ogni tappa come le manda l'app (id del catalogo), prima di
 *  `traduciViaggio`: servono ai kit, che le confrontano con le proprie pillole d'uso. */
export function attivitaGrezze(trip: unknown): string[] {
  if (!trip || typeof trip !== "object") return [];
  const v = trip as Record<string, unknown>;
  const dei = (x: unknown): string[] => Array.isArray(x) ? x.filter((a): a is string => typeof a === "string") : [];
  const tappe = Array.isArray(v.tappe) ? v.tappe : [];
  return [...new Set([
    ...dei(v.attivita),
    ...tappe.flatMap((t) => t && typeof t === "object" ? dei((t as Record<string, unknown>).attivita) : []),
  ])];
}

/** I kit del corpo (`kit`): null se il corpo non ne ha (l'app vecchia), altrimenti l'elenco controllato. */
export function validaKit(x: unknown): { id: string; attivita: string[]; mezzi: string[]; oggetti: { item_id: string; copie: number }[] }[] | null {
  if (x == null) return null;
  if (!Array.isArray(x)) return no("'kit' deve essere un elenco");
  if (x.length > MAX_KIT) return no(`'kit': al massimo ${MAX_KIT} kit`);
  return x.map((k, i) => {
    if (!k || typeof k !== "object" || Array.isArray(k)) return no(`'kit[${i}]' non valido`);
    const r = k as Record<string, unknown>;
    const oggetti = r.oggetti ?? [];
    if (!Array.isArray(oggetti)) return no(`'kit[${i}].oggetti' deve essere un elenco`);
    if (oggetti.length > MAX_OGGETTI_KIT) return no(`'kit[${i}].oggetti': al massimo ${MAX_OGGETTI_KIT} oggetti`);
    return {
      id: testo(r.id, `kit[${i}].id`, true)!,
      attivita: attivita(r.attivita, `kit[${i}].attivita`),
      mezzi: attivita(r.mezzi, `kit[${i}].mezzi`),
      oggetti: oggetti.map((o, j) => {
        if (!o || typeof o !== "object" || Array.isArray(o)) return no(`'kit[${i}].oggetti[${j}]' non valido`);
        const ro = o as Record<string, unknown>;
        const copie = ro.copie ?? 1;
        if (typeof copie !== "number" || !Number.isInteger(copie) || copie < 1 || copie > MAX_COPIE_KIT) {
          return no(`'kit[${i}].oggetti[${j}].copie' deve essere un intero fra 1 e ${MAX_COPIE_KIT}`);
        }
        return { item_id: testo(ro.item_id, `kit[${i}].oggetti[${j}].item_id`, true)!, copie };
      }),
    };
  });
}

const UUID_CASA = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Le case dell'utente lungo il viaggio (casa di arrivo): null se il corpo non
 *  le ha. Una casa in piu' tappe vale dalla prima; [nTappe] e' il numero di
 *  tappe del viaggio (1 per una destinazione sola). */
export function validaCaseLungo(x: unknown, nTappe: number):
  { house_id: string; nome: string; dalla_tappa: number }[] | null {
  if (x == null) return null;
  if (!Array.isArray(x)) return no("'case_lungo' deve essere un elenco");
  if (x.length > MAX_TAPPE) return no(`'case_lungo': al massimo ${MAX_TAPPE} case`);
  const perCasa = new Map<string, { house_id: string; nome: string; dalla_tappa: number }>();
  x.forEach((c, i) => {
    if (!c || typeof c !== "object" || Array.isArray(c)) return no(`'case_lungo[${i}]' non valido`);
    const r = c as Record<string, unknown>;
    if (typeof r.house_id !== "string" || !UUID_CASA.test(r.house_id)) return no(`'case_lungo[${i}].house_id' non valido`);
    const nome = testo(r.nome, `case_lungo[${i}].nome`, true)!;
    const t = r.dalla_tappa;
    if (typeof t !== "number" || !Number.isInteger(t) || t < 0 || t >= nTappe) {
      return no(`'case_lungo[${i}].dalla_tappa' deve essere un intero fra 0 e ${nTappe - 1}`);
    }
    const id = r.house_id.toLowerCase();
    const prima = perCasa.get(id);
    if (!prima || t < prima.dalla_tappa) perCasa.set(id, { house_id: id, nome, dalla_tappa: t });
  });
  return [...perCasa.values()].sort((a, b) => a.dalla_tappa - b.dalla_tappa);
}
