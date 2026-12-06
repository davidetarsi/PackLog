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

/** Una riga in ogni tabella con dati dell'utente, compresi i collegamenti che
 *  la cancellazione di una casa o di uno spazio azzera (ON DELETE SET NULL):
 *  oggetto → spazio, viaggio → casa di arrivo, bagaglio → casa. */
async function datiDi(c: Client, u: string): Promise<void> {
  const id = () => crypto.randomUUID();
  const casa = id(), spazio = id(), oggetto = id(), kit = id(), viaggio = id();
  const q = (sql: string, p: unknown[]) => c.query(sql, p);
  await q("INSERT INTO public.houses (id, user_id, name) VALUES ($1, $2, 'Casa')", [casa, u]);
  await q("INSERT INTO public.spaces (id, user_id, house_id, name) VALUES ($1, $2, $3, 'Armadio')", [spazio, u, casa]);
  await q("INSERT INTO public.luggages (id, user_id, house_id, name, size_type) VALUES ($1, $2, $3, 'Zaino', 'cabin')", [id(), u, casa]);
  await q("INSERT INTO public.items (id, user_id, house_id, space_id, name, category) VALUES ($1, $2, $3, $4, 'Maglia', 'vestiti')",
    [oggetto, u, casa, spazio]);
  await q("INSERT INTO public.trips (id, user_id, name, destination_house_id) VALUES ($1, $2, 'Roma', $3)", [viaggio, u, casa]);
  await q("INSERT INTO public.kits (id, user_id, house_id, name) VALUES ($1, $2, $3, 'Mare')", [kit, u, casa]);
  await q("INSERT INTO public.kit_items (id, user_id, kit_id, item_id) VALUES ($1, $2, $3, $4)", [id(), u, kit, oggetto]);
  await q(`INSERT INTO public.valigia_modifiche (id, user_id, trip_id, chiave_oggetto, creato_il, azione, origine, analisi_consentita)
           VALUES ($1, $2, $3, 'k', now(), 'aggiunto', 'utente', true)`, [id(), u, viaggio]);
  await q("INSERT INTO public.item_jev_profiles (item_id, user_id, card, answers) VALUES ($1, $2, 'c', '{}')", [oggetto, u]);
  await q("INSERT INTO public.usage_counters (user_id, kind, window_started_at, count) VALUES ($1, 'ai', now(), 1)", [u]);
  await q("INSERT INTO public.promo_codes (code, channel, credits, valid_days) VALUES ($1, 'prova', 1, 1) ON CONFLICT DO NOTHING", ["PROVA_CANC"]);
  // Dopo la pulizia i riscatti promo stanno in ai_credit_grants: una riga
  // promo vale anche come regalo di crediti.
  await q(
    `INSERT INTO public.ai_credit_grants (user_id, credits, used, reason, code, granted_at, expires_at)
     VALUES ($1, 1, 0, 'promo', 'PROVA_CANC', now(), now() + interval '1 day')`, [u]);
  await q(
    `INSERT INTO public.ai_operations (user_id, operation_id, kind, request_hash, status, attempt, lease_until)
     VALUES ($1, gen_random_uuid(), 'pack_trip', 'h', 'running', 1, now())`, [u]);
}

/** Le righe dell'utente in ogni tabella di public con user_id (più users). */
async function righeDi(c: Client, u: string): Promise<Record<string, number>> {
  const { rows } = await c.query(`
    SELECT c.table_name FROM information_schema.columns c
    JOIN information_schema.tables t ON t.table_schema = c.table_schema AND t.table_name = c.table_name
    WHERE c.table_schema = 'public' AND c.column_name = 'user_id' AND t.table_type = 'BASE TABLE'
      AND c.table_name <> 'tgram_cancellazioni_da_finire'
    ORDER BY 1`);
  const conti: Record<string, number> = {
    users: Number(await valore(c, "SELECT count(*) FROM public.users WHERE id = $1", [u])),
  };
  for (const { table_name: t } of rows as { table_name: string }[]) {
    conti[t] = Number(await valore(c, `SELECT count(*) FROM public.${t} WHERE user_id = $1`, [u]));
  }
  return conti;
}

const tutte = (conti: Record<string, number>, n: number) =>
  Object.fromEntries(Object.keys(conti).map((t) => [t, n]));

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
  const dopo = await righeDi(c, u);
  if (Object.keys(dopo).length < 13) throw new Error(`tabelle contate: ${Object.keys(dopo)}`);
  uguali(dopo, tutte(dopo, 0));
  const altre = await righeDi(c, altro);
  uguali(altre, tutte(altre, 1));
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
    const righe = await righeDi(c, u);
    uguali(righe, tutte(righe, 1));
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
  for (const pezzo of ["net.http_post", "/functions/v1/tgram-cancellazioni", "x-cron-secret", "tgram_cron_secret", "project_url", "timeout_milliseconds := 150000"]) {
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
