// Cancellazione dell'account: `auth.admin.deleteUser` da sola toglie tutto
// con la cascata, in un'unica istruzione (o tutto o niente). Coda delle
// cancellazioni su tgram da finire e cron giornaliero (migrazione
// cancellazioni_tgram).
import { type Client, client, disponibile, nuovoUtente, ricrea, uguali, valore } from "./db.ts";

const acceso = await disponibile();
if (acceso) await ricrea();

function prova(nome: string, fn: (c: Client) => Promise<void>) {
  Deno.test({
    name: nome,
    ignore: !acceso,
    sanitizeResources: false,
    sanitizeOps: false,
    fn: async () => {
      const c = await client();
      try {
        await fn(c);
      } finally {
        await c.end();
      }
    },
  });
}

/** Una casa con un oggetto, un contatore e una ricevuta AI per l'utente. */
async function datiDi(c: Client, u: string): Promise<void> {
  const casa = await valore<string>(c,
    "INSERT INTO public.houses (id, user_id, name) VALUES (gen_random_uuid(), $1, 'Casa') RETURNING id", [u]);
  await c.query(
    "INSERT INTO public.items (id, user_id, house_id, name, category) VALUES (gen_random_uuid(), $1, $2, 'Maglia', 'vestiti')",
    [u, casa]);
  await c.query(
    "INSERT INTO public.usage_counters (user_id, kind, window_started_at, count) VALUES ($1, 'ai', now(), 1)", [u]);
  await c.query(
    `INSERT INTO public.ai_operations (user_id, operation_id, kind, request_hash, status, attempt, lease_until)
     VALUES ($1, gen_random_uuid(), 'pack_trip', 'h', 'running', 1, now())`, [u]);
}

const TABELLE = ["users", "houses", "items", "usage_counters", "ai_operations"];

async function righeDi(c: Client, u: string): Promise<Record<string, number>> {
  const conti: Record<string, number> = {};
  for (const t of TABELLE) {
    const col = t === "users" ? "id" : "user_id";
    conti[t] = Number(await valore(c, `SELECT count(*) FROM public.${t} WHERE ${col} = $1`, [u]));
  }
  return conti;
}

prova("ogni tabella di public con user_id ha la cascata su auth.users", async (c) => {
  const { rows } = await c.query(`
    SELECT t.table_name
    FROM information_schema.columns t
    WHERE t.table_schema = 'public' AND t.column_name = 'user_id'
      AND t.table_name <> 'tgram_cancellazioni_da_finire'
      AND EXISTS (SELECT 1 FROM information_schema.tables x
                  WHERE x.table_schema = 'public' AND x.table_name = t.table_name AND x.table_type = 'BASE TABLE')
      AND NOT EXISTS (
        SELECT 1 FROM pg_constraint k
        JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = ANY (k.conkey)
        WHERE k.conrelid = format('public.%I', t.table_name)::regclass
          AND k.contype = 'f' AND k.confrelid = 'auth.users'::regclass
          AND k.confdeltype = 'c' AND a.attname = 'user_id')
    ORDER BY 1`);
  uguali(rows.map((r: { table_name: string }) => r.table_name), [], "tabelle senza cascata");
  const users = await valore<string>(c, `
    SELECT k.confdeltype FROM pg_constraint k
    WHERE k.conrelid = 'public.users'::regclass AND k.contype = 'f' AND k.confrelid = 'auth.users'::regclass`);
  uguali(users, "c", "public.users");
});

prova("cancellare auth.users toglie le righe dell'utente e solo quelle", async (c) => {
  const u = await nuovoUtente(c), altro = await nuovoUtente(c);
  await datiDi(c, u);
  await datiDi(c, altro);
  await c.query("DELETE FROM auth.users WHERE id = $1", [u]);
  uguali(await righeDi(c, u), { users: 0, houses: 0, items: 0, usage_counters: 0, ai_operations: 0 });
  uguali(await righeDi(c, altro), { users: 1, houses: 1, items: 1, usage_counters: 1, ai_operations: 1 });
});

prova("un errore in una cascata non toglie niente", async (c) => {
  const u = await nuovoUtente(c);
  await datiDi(c, u);
  await c.query(`
    CREATE OR REPLACE FUNCTION public._prova_blocca() RETURNS trigger LANGUAGE plpgsql AS
    $$ BEGIN RAISE EXCEPTION 'bloccato'; END $$;
    CREATE TRIGGER _prova_blocca BEFORE DELETE ON public.items FOR EACH ROW EXECUTE FUNCTION public._prova_blocca();`);
  try {
    let fallita = false;
    try {
      await c.query("DELETE FROM auth.users WHERE id = $1", [u]);
    } catch {
      fallita = true;
    }
    uguali(fallita, true, "delete fallita");
    uguali(await righeDi(c, u), { users: 1, houses: 1, items: 1, usage_counters: 1, ai_operations: 1 });
    uguali(Number(await valore(c, "SELECT count(*) FROM auth.users WHERE id = $1", [u])), 1, "auth.users");
  } finally {
    await c.query("DROP TRIGGER _prova_blocca ON public.items; DROP FUNCTION public._prova_blocca();");
  }
});

prova("la coda delle cancellazioni tgram non si legge né si scrive da authenticated", async (c) => {
  const u = await nuovoUtente(c);
  await c.query("INSERT INTO public.tgram_cancellazioni_da_finire (user_id) VALUES ($1)", [u]);
  for (const sql of [
    "SELECT * FROM public.tgram_cancellazioni_da_finire",
    `INSERT INTO public.tgram_cancellazioni_da_finire (user_id) VALUES ('${crypto.randomUUID()}')`,
  ]) {
    await c.query("BEGIN");
    try {
      await c.query("SET LOCAL ROLE authenticated");
      await c.query(`SET LOCAL request.jwt.claim.sub = '${u}'`);
      let negato = false;
      try {
        await c.query(sql);
      } catch (e) {
        negato = /permission denied/.test((e as Error).message);
      }
      uguali(negato, true, sql);
    } finally {
      await c.query("ROLLBACK");
    }
  }
  const riga = (await c.query(
    "SELECT tentativi, ultimo_errore, creata_il IS NOT NULL AS creata FROM public.tgram_cancellazioni_da_finire WHERE user_id = $1",
    [u])).rows[0];
  uguali(riga, { tentativi: 0, ultimo_errore: null, creata: true });
});

prova("il cron delle cancellazioni tgram gira una volta al giorno", async (c) => {
  const job = (await c.query("SELECT schedule, command FROM cron.job WHERE jobname = 'tgram-cancellazioni'")).rows[0];
  uguali(job?.schedule, "30 3 * * *");
  for (const pezzo of ["net.http_post", "/functions/v1/tgram-cancellazioni", "x-cron-secret", "tgram_cron_secret", "project_url"]) {
    if (!String(job.command).includes(pezzo)) throw new Error(`comando senza ${pezzo}: ${job.command}`);
  }
});

prova("il comando del cron chiama la funzione con il segreto del Vault", async (c) => {
  await c.query("DELETE FROM vault.decrypted_secrets");
  await c.query(
    "INSERT INTO vault.decrypted_secrets (name, decrypted_secret) VALUES ('project_url', 'https://x.supabase.co'), ('tgram_cron_secret', 's3')");
  const comando = await valore<string>(c, "SELECT command FROM cron.job WHERE jobname = 'tgram-cancellazioni'");
  await c.query(comando);
  const chiamata = (await c.query("SELECT url, headers FROM net.chiamate ORDER BY id DESC LIMIT 1")).rows[0];
  uguali(chiamata.url, "https://x.supabase.co/functions/v1/tgram-cancellazioni");
  uguali(chiamata.headers["x-cron-secret"], "s3");
});
