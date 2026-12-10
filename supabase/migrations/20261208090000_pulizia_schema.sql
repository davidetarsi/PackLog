-- Pulizia dello schema (richiesta di Davide, 3 dicembre): via le colonne che
-- nessuno legge ne' scrive piu', il contatore del geocoding con gli altri in
-- usage_counters, i codici promo riscattati dentro ai_credit_grants.
-- Disegno: docs/superpowers/specs/2026-12-04-operazioni-ai-e-pulizia-db-design.md
-- (su wip/stato-3-novembre).
--
-- deploy: prima-le-funzioni
-- (tool/deploy_supabase.sh legge la riga qui sopra e fa il punto 1 da solo)
-- PRIMA di applicarla:
--   1. deploy di geocode-proxy (conta con increment_usage, kind 'geocode');
--   2. confronto con le tabelle vere del progetto (query nel disegno).
-- Nessuna colonna tolta e' nel push dell'app (SyncSerializers, main 1.3.1 e
-- develop): lo controlla supabase/tests/db/pulizia_schema_test.ts.

-- 1. users: le funzioni del tetto a vita di openai-proxy (dismessa) e il
--    contatore del geocoding, che ora sta in usage_counters come gli altri
--    limiti. Le colonne gpt_usage_count/cap restano: le app 1.1.x le leggono
--    nel profilo (select diretta su users) e senza darebbero errore.
DROP FUNCTION IF EXISTS public.increment_gpt_usage(uuid);
DROP FUNCTION IF EXISTS public.decrement_gpt_usage(uuid);
DROP FUNCTION IF EXISTS public.increment_geocode_count(uuid, timestamptz, integer, integer);
ALTER TABLE public.users
  DROP COLUMN IF EXISTS geocode_usage_count,
  DROP COLUMN IF EXISTS geocode_window_started_at;

-- 2. trips: i campi del modello di viaggio di prima delle tappe.
ALTER TABLE public.trips
  DROP COLUMN IF EXISTS primary_vibe,
  DROP COLUMN IF EXISTS extra_events,
  DROP COLUMN IF EXISTS avg_temperature,
  DROP COLUMN IF EXISTS weather_tags;

-- 3. sync_status: lo stato della coda sul telefono; sul server valeva sempre
--    'synced' e nessuno lo leggeva.
ALTER TABLE public.houses    DROP COLUMN IF EXISTS sync_status;
ALTER TABLE public.spaces    DROP COLUMN IF EXISTS sync_status;
ALTER TABLE public.luggages  DROP COLUMN IF EXISTS sync_status;
ALTER TABLE public.items     DROP COLUMN IF EXISTS sync_status;
ALTER TABLE public.trips     DROP COLUMN IF EXISTS sync_status;
ALTER TABLE public.kits      DROP COLUMN IF EXISTS sync_status;
ALTER TABLE public.kit_items DROP COLUMN IF EXISTS sync_status;

-- 4. Codici promo: la riga del regalo (reason 'promo') e' la prova del
--    riscatto, un codice per account con l'indice unico parziale.
--    Un riscatto il cui regalo e' stato tolto a mano torna come regalo gia'
--    usato: resta "gia' riscattato" senza ridare crediti. Due regali promo
--    dello stesso utente (aggiunti a mano) fermano la migrazione: vanno
--    sistemati prima, l'indice unico non si potrebbe creare.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.ai_credit_grants WHERE reason = 'promo'
    GROUP BY user_id HAVING count(*) > 1
  ) THEN
    RAISE EXCEPTION 'pulizia_schema: utenti con piu'' di un regalo promo in ai_credit_grants, sistemarli prima';
  END IF;
END $$;
INSERT INTO public.ai_credit_grants (user_id, credits, used, reason, code, granted_at, expires_at)
SELECT r.user_id, p.credits, p.credits, 'promo', r.code, r.redeemed_at,
       r.redeemed_at + make_interval(days => p.valid_days)
FROM public.promo_redemptions r
JOIN public.promo_codes p ON p.code = r.code
WHERE NOT EXISTS (
  SELECT 1 FROM public.ai_credit_grants g
  WHERE g.user_id = r.user_id AND g.reason = 'promo'
);
CREATE UNIQUE INDEX IF NOT EXISTS ai_credit_grants_one_promo_idx
  ON public.ai_credit_grants (user_id) WHERE reason = 'promo';
CREATE INDEX IF NOT EXISTS ai_credit_grants_code_idx
  ON public.ai_credit_grants (code) WHERE code IS NOT NULL;

-- Per il profilo dell'app: stessa risposta di prima, il codice dal regalo.
-- Un regalo promo c'e' (anche senza codice, se aggiunto a mano): niente
-- riscatto, come risponderebbe redeem_promo_code.
CREATE OR REPLACE FUNCTION public.get_ai_usage()
RETURNS jsonb AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_now     timestamptz := now();
  v_days    integer := public.app_config_int('ai_window_days', 30);
  v_count   integer;
  v_start   timestamptz;
  v_bonus   integer;
  v_bonus_exp timestamptz;
  v_code    text;
  v_promo   boolean;
  v_created timestamptz;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  SELECT count, window_started_at INTO v_count, v_start
  FROM public.usage_counters WHERE user_id = v_uid AND kind = 'ai';
  IF v_start IS NULL OR v_start < v_now - make_interval(days => v_days) THEN
    v_count := 0;
    v_start := NULL;
  END IF;

  SELECT COALESCE(sum(credits - used), 0), min(expires_at)
  INTO v_bonus, v_bonus_exp
  FROM public.ai_credit_grants
  WHERE user_id = v_uid AND used < credits AND expires_at > v_now;

  SELECT true, code INTO v_promo, v_code FROM public.ai_credit_grants
  WHERE user_id = v_uid AND reason = 'promo';
  SELECT created_at INTO v_created FROM public.users WHERE id = v_uid;

  RETURN jsonb_build_object(
    'monthly_used', v_count,
    'monthly_cap', public.app_config_int('ai_monthly_cap', 30),
    'resets_at', v_start + make_interval(days => v_days),
    'bonus_available', v_bonus,
    'bonus_expires_at', v_bonus_exp,
    'promo_code', v_code,
    'can_redeem_promo', v_promo IS NULL AND v_created IS NOT NULL
      AND v_created > v_now - make_interval(days => public.app_config_int('promo_redeem_window_days', 7))
  );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp;

-- Un codice promo: stesse risposte di prima ({"ok": false, "error": ...}:
-- invalid_code, expired, exhausted, already_redeemed, too_late,
-- too_many_attempts) e lo stesso tetto ai tentativi (promo_tentativi).
CREATE OR REPLACE FUNCTION public.redeem_promo_code(p_code text)
RETURNS jsonb AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_now     timestamptz := now();
  v_code    text := upper(btrim(COALESCE(p_code, '')));
  v_created timestamptz;
  v_promo   public.promo_codes%ROWTYPE;
  v_expires timestamptz;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  SELECT created_at INTO v_created FROM public.users WHERE id = v_uid;
  IF v_created IS NULL
     OR v_created < v_now - make_interval(days => public.app_config_int('promo_redeem_window_days', 7)) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'too_late');
  END IF;
  IF EXISTS (SELECT 1 FROM public.ai_credit_grants WHERE user_id = v_uid AND reason = 'promo') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'already_redeemed');
  END IF;
  -- Ogni codice provato conta, giusto o sbagliato: senza tetto i codici si
  -- indovinerebbero per tentativi nei giorni dell'iscrizione.
  IF NOT public.increment_usage(v_uid, 'promo-attempt', v_now,
       public.app_config_int('promo_attempts_daily_cap', 10), 60 * 24) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'too_many_attempts');
  END IF;

  SELECT * INTO v_promo FROM public.promo_codes WHERE code = v_code AND active FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'invalid_code');
  END IF;
  IF v_promo.expires_at IS NOT NULL AND v_promo.expires_at <= v_now THEN
    RETURN jsonb_build_object('ok', false, 'error', 'expired');
  END IF;
  IF v_promo.max_redemptions IS NOT NULL AND v_promo.redemptions >= v_promo.max_redemptions THEN
    RETURN jsonb_build_object('ok', false, 'error', 'exhausted');
  END IF;

  -- Due riscatti insieme: l'indice unico ne lascia passare uno.
  v_expires := v_now + make_interval(days => v_promo.valid_days);
  INSERT INTO public.ai_credit_grants (user_id, credits, reason, code, granted_at, expires_at)
  VALUES (v_uid, v_promo.credits, 'promo', v_code, v_now, v_expires)
  ON CONFLICT (user_id) WHERE reason = 'promo' DO NOTHING;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'already_redeemed');
  END IF;

  UPDATE public.promo_codes SET redemptions = redemptions + 1 WHERE code = v_code;

  RETURN jsonb_build_object('ok', true, 'credits', v_promo.credits, 'expires_at', v_expires);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp;

DROP TABLE IF EXISTS public.promo_redemptions;
