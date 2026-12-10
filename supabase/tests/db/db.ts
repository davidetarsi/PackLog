// Postgres vero per le prove delle funzioni SQL: ricrea il database
// `packlog_test`, applica lo stub di Supabase (supabase_stub.sql) e le
// migrazioni del repo in ordine, poi dà i client. Senza un Postgres
// raggiungibile (PGHOST/PGPORT, predefinito localhost:54329) le prove si
// saltano: in CI non c'è.
//
// Dalla radice della repo, con un Postgres 17 acceso:
//   deno test --no-lock --allow-net=localhost:54329 --allow-env --allow-read --allow-sys supabase/tests/db
import pg from "npm:pg@8.13.1";

const CONFIG = {
  host: Deno.env.get("PGHOST") ?? "localhost",
  port: Number(Deno.env.get("PGPORT") ?? 54329),
  user: Deno.env.get("PGUSER") ?? "postgres",
};
const DB = "packlog_test";
const MIGRAZIONI = new URL("../../migrations/", import.meta.url);

export type Client = pg.Client;

/** C'è un Postgres a cui collegarsi. */
export async function disponibile(): Promise<boolean> {
  const c = new pg.Client({ ...CONFIG, database: "postgres" });
  try {
    await c.connect();
    await c.end();
    return true;
  } catch {
    return false;
  }
}

/** Una migrazione del repo, senza le righe di pg_cron e pg_net. */
async function testoMigrazione(nome: string): Promise<string> {
  return (await Deno.readTextFile(new URL(nome, MIGRAZIONI)))
    .replace(/^CREATE EXTENSION IF NOT EXISTS pg_cron.*$/m, "")
    .replace(/^CREATE EXTENSION IF NOT EXISTS pg_net.*$/m, "");
}

/** Applica una migrazione (per provare quella dopo dati scritti prima). */
export async function applica(c: Client, nome: string): Promise<void> {
  await c.query(await testoMigrazione(nome));
}

/** Il database da capo: stub di Supabase e le migrazioni, tutte o solo
 *  quelle prima di `prima`. pg_cron e pg_net non ci sono in un Postgres
 *  normale: le righe che li creano si tolgono, lo stub ha cron.schedule,
 *  cron.job e net.http_post. */
export async function ricrea(opzioni: { prima?: string } = {}): Promise<void> {
  const admin = new pg.Client({ ...CONFIG, database: "postgres" });
  await admin.connect();
  await admin.query(`DROP DATABASE IF EXISTS ${DB} WITH (FORCE)`);
  await admin.query(`CREATE DATABASE ${DB}`);
  await admin.end();

  const c = await client();
  try {
    await c.query(await Deno.readTextFile(new URL("./supabase_stub.sql", import.meta.url)));
    const file = [...Deno.readDirSync(MIGRAZIONI)]
      .map((f) => f.name).filter((n) => n.endsWith(".sql")).sort()
      .filter((n) => !opzioni.prima || n < opzioni.prima);
    for (const nome of file) {
      try {
        await c.query(await testoMigrazione(nome));
      } catch (e) {
        throw new Error(`${nome}: ${(e as Error).message}`);
      }
    }
  } finally {
    await c.end();
  }
}

export async function client(): Promise<Client> {
  const c = new pg.Client({ ...CONFIG, database: DB });
  await c.connect();
  return c;
}

/** Un utente nuovo (auth.users; il trigger crea la riga di public.users). */
export async function nuovoUtente(c: Client): Promise<string> {
  const { rows } = await c.query(
    "INSERT INTO auth.users (email) VALUES ('prova@packlog.invalid') RETURNING id",
  );
  return rows[0].id;
}

/** Il primo valore della prima riga. */
export async function valore<T = unknown>(c: Client, sql: string, params: unknown[] = []): Promise<T> {
  const { rows } = await c.query(sql, params);
  return Object.values(rows[0] ?? {})[0] as T;
}

export function uguali(attuale: unknown, atteso: unknown, cosa = "") {
  if (JSON.stringify(attuale) !== JSON.stringify(atteso)) {
    throw new Error(`${cosa ? cosa + ": " : ""}atteso ${JSON.stringify(atteso)}, ricevuto ${JSON.stringify(attuale)}`);
  }
}
