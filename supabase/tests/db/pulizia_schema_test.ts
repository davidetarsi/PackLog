// Pulizia dello schema (migrazione pulizia_schema): via le colonne morte, il
// geocoding in usage_counters, i codici promo riscattati dentro
// ai_credit_grants. Per chi usa l'app non cambia niente.
import { applica, type Client, client, disponibile, nuovoUtente, ricrea, uguali, valore } from "./db.ts";

const PULIZIA = "20261208090000_pulizia_schema.sql";
const acceso = await disponibile();

const comeUtente = (c: Client, u: string) =>
  c.query("SELECT set_config('request.jwt.claim.sub', $1, false)", [u]);
const riscatta = async (c: Client, u: string, codice = "PROVA") => {
  await comeUtente(c, u);
  return await valore<Record<string, unknown>>(c, "SELECT public.redeem_promo_code($1)", [codice]);
};
const uso = async (c: Client, u: string) => {
  await comeUtente(c, u);
  const r = await valore<Record<string, unknown>>(c, "SELECT public.get_ai_usage()");
  delete r.resets_at; // dipende dall'ora della prova
  return r;
};

// Prima della pulizia: A ha riscattato PROVA; B ha un riscatto il cui regalo
// e' stato tolto a mano. Si segna cosa vede A nel profilo.
let riscattatoA = "", senzaRegaloB = "", usoAPrima: Record<string, unknown> = {};
if (acceso) {
  await ricrea({ prima: PULIZIA });
  const c = await client();
  try {
    await c.query(
      "INSERT INTO public.promo_codes (code, channel, credits, valid_days) VALUES ('PROVA', 'prova', 10, 60), ('ALTRO', 'prova', 5, 60)",
    );
    riscattatoA = await nuovoUtente(c);
    uguali((await riscatta(c, riscattatoA)).ok, true, "riscatto prima");
    usoAPrima = await uso(c, riscattatoA);
    senzaRegaloB = await nuovoUtente(c);
    uguali((await riscatta(c, senzaRegaloB)).ok, true, "riscatto di B prima");
    await c.query("DELETE FROM public.ai_credit_grants WHERE user_id = $1", [senzaRegaloB]);
    await applica(c, PULIZIA);
  } finally {
    await c.end();
  }
}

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

const colonne = async (c: Client, tabella: string) =>
  (await c.query(
    "SELECT column_name FROM information_schema.columns WHERE table_schema = 'public' AND table_name = $1",
    [tabella],
  )).rows.map((r: { column_name: string }) => r.column_name);

// Le colonne che l'app scrive nel push (SyncSerializers.*ToJson, uguali in
// main 1.3.1 e in develop): togliendone una, la sync di chi ha l'app si ferma.
const SCRITTE_DALL_APP: Record<string, string[]> = {
  houses: ["id", "user_id", "name", "description", "location_place_id", "location_display_name",
    "location_name", "location_city", "location_state", "location_country", "location_type",
    "location_lat", "location_lon", "icon_name", "is_primary", "created_at", "updated_at", "is_deleted"],
  items: ["id", "user_id", "house_id", "name", "category", "description", "quantity", "space_id",
    "created_at", "updated_at", "is_deleted", "ai_metadata"],
  spaces: ["id", "user_id", "house_id", "name", "icon_name", "created_at", "updated_at", "is_deleted"],
  luggages: ["id", "user_id", "house_id", "name", "size_type", "volume_liters", "created_at",
    "updated_at", "is_deleted"],
  kits: ["id", "user_id", "house_id", "name", "activities", "transports", "learned", "created_at",
    "updated_at", "is_deleted"],
  kit_items: ["id", "user_id", "kit_id", "item_id", "copies", "created_at", "updated_at", "is_deleted"],
  trips: ["id", "user_id", "name", "description", "departure_date_time", "return_date_time",
    "destination_house_id", "location_place_id", "location_display_name", "location_name",
    "location_city", "location_state", "location_country", "location_type", "location_lat",
    "location_lon", "is_saved", "created_at", "updated_at", "is_deleted", "items", "luggage_ids",
    "legs", "transports", "ai_packing_setup", "ai_packing_result"],
  valigia_modifiche: ["id", "user_id", "trip_id", "chiave_oggetto", "creato_il", "azione", "origine",
    "copie_prima", "copie_dopo", "scheda", "contesto", "versione_generatore", "analisi_consentita"],
};

prova("le colonne che l'app scrive ci sono tutte", async (c) => {
  for (const [tabella, attese] of Object.entries(SCRITTE_DALL_APP)) {
    const ci = await colonne(c, tabella);
    uguali(attese.filter((col) => !ci.includes(col)), [], tabella);
  }
});

prova("colonne e funzioni morte non ci sono piu'", async (c) => {
  // gpt_usage_count/cap restano: le app 1.1.x le leggono nel profilo.
  uguali((await colonne(c, "users")).sort(),
    ["consent_given_at", "consent_policy_version", "created_at", "email", "gpt_usage_cap", "gpt_usage_count", "id"]);
  const trips = await colonne(c, "trips");
  uguali(["primary_vibe", "extra_events", "avg_temperature", "weather_tags"].filter((x) => trips.includes(x)), []);
  uguali(await valore(c,
    "SELECT count(*)::int FROM information_schema.columns WHERE table_schema = 'public' AND column_name = 'sync_status'"), 0);
  uguali(await valore(c,
    `SELECT count(*)::int FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname IN ('increment_gpt_usage', 'decrement_gpt_usage', 'increment_geocode_count')`), 0);
  uguali(await valore(c, "SELECT to_regclass('public.promo_redemptions') IS NULL"), true);
});

prova("chi aveva riscattato un codice vede lo stesso profilo e non ne riscatta un altro", async (c) => {
  uguali(await uso(c, riscattatoA), usoAPrima);
  uguali(await riscatta(c, riscattatoA, "ALTRO"), { ok: false, error: "already_redeemed" });
});

prova("un riscatto rimasto senza regalo vale ancora, ma non da' crediti", async (c) => {
  const u = await uso(c, senzaRegaloB);
  uguali(u.promo_code, "PROVA");
  uguali(u.bonus_available, 0);
  uguali(await riscatta(c, senzaRegaloB, "ALTRO"), { ok: false, error: "already_redeemed" });
});

prova("un utente nuovo riscatta un codice una volta sola", async (c) => {
  const u = await nuovoUtente(c);
  uguali((await uso(c, u)).can_redeem_promo, true);
  const r = await riscatta(c, u);
  uguali([r.ok, r.credits], [true, 10]);
  const dopo = await uso(c, u);
  uguali([dopo.promo_code, dopo.bonus_available, dopo.can_redeem_promo], ["PROVA", 10, false]);
  uguali(await riscatta(c, u), { ok: false, error: "already_redeemed" });
});

prova("due riscatti insieme: uno solo vale", async (c) => {
  const u = await nuovoUtente(c);
  const prima = await valore<number>(c, "SELECT redemptions FROM public.promo_codes WHERE code = 'PROVA'");
  const altro = await client();
  try {
    await comeUtente(altro, u);
    await comeUtente(c, u);
    await c.query("BEGIN");
    const primo = await valore<Record<string, unknown>>(c, "SELECT public.redeem_promo_code('PROVA')");
    const secondo = valore<Record<string, unknown>>(altro, "SELECT public.redeem_promo_code('PROVA')");
    await new Promise((r) => setTimeout(r, 300));
    await c.query("COMMIT");
    uguali([primo.ok, (await secondo).error], [true, "already_redeemed"]);
  } finally {
    await altro.end();
  }
  uguali(await valore(c, "SELECT count(*)::int FROM public.ai_credit_grants WHERE user_id = $1", [u]), 1);
  uguali(await valore(c, "SELECT redemptions FROM public.promo_codes WHERE code = 'PROVA'"), prima + 1);
});

prova("il geocoding conta in usage_counters, 200 al giorno", async (c) => {
  const u = await nuovoUtente(c);
  const t = "2026-12-04T10:00:00Z";
  for (let i = 0; i < 200; i++) {
    await c.query("SELECT public.increment_usage($1, 'geocode', $2, 200, 1440)", [u, t]);
  }
  uguali(await valore(c, "SELECT public.increment_usage($1, 'geocode', $2, 200, 1440)", [u, t]), false);
  uguali(await valore(c, "SELECT public.increment_usage($1, 'geocode', $2, 200, 1440)", [u, "2026-12-05T10:00:01Z"]), true);
});

prova("dopo 10 codici provati in un giorno: too_many_attempts", async (c) => {
  const u = await nuovoUtente(c);
  for (let i = 0; i < 10; i++) uguali((await riscatta(c, u, "NONESISTE")).error, "invalid_code");
  uguali(await riscatta(c, u), { ok: false, error: "too_many_attempts" });
  uguali((await uso(c, u)).can_redeem_promo, true);
});

prova("un regalo promo senza codice: il profilo non propone un riscatto impossibile", async (c) => {
  const u = await nuovoUtente(c);
  await c.query(
    "INSERT INTO public.ai_credit_grants (user_id, credits, reason, expires_at) VALUES ($1, 3, 'promo', now() + interval '30 days')",
    [u],
  );
  uguali((await uso(c, u)).can_redeem_promo, false);
  uguali(await riscatta(c, u), { ok: false, error: "already_redeemed" });
});
