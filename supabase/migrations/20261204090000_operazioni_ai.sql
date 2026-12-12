-- Operation ID delle chiamate AI (pack-trip, item-metadata con la foto): una
-- azione dell'utente costa al massimo un credito, anche se la risposta si perde
-- e l'app riprova. Disegno: docs/superpowers/specs/2026-12-04-operazioni-ai-e-pulizia-db-design.md
-- (su wip/stato-3-novembre), dalla spec 2026-11-10-backend-operation-state.md.
--
-- 1. ai_operations: la ricevuta di ogni azione, chiave (user_id, operation_id).
--    Il risultato resta ai_operation_result_hours ore (24) per i nuovi
--    tentativi, poi si cancella; la ricevuta resta.
-- 2. ai_operation_begin / _finish / _fail: prendere in carico, chiudere con il
--    risultato, chiudere con il rimborso. La presa in carico e il consumo del
--    credito sono nella stessa transazione; il numero del tentativo fa da
--    gettone, cosi' un tentativo superato non scrive e non rimborsa.
-- 3. Il rimborso del mese tocca il contatore solo se la finestra e' ancora
--    quella del consumo: vale anche per consume_ai_credit/refund_ai_credit,
--    che le app senza operation ID continuano a usare.
-- 4. ai_operations_maintenance, ogni 15 minuti: cancella i risultati scaduti e
--    rimborsa le operazioni rimaste in corso oltre il lease (worker morto).
--
-- Solo il service role: nessuna policy RLS, nessun EXECUTE ai client.

INSERT INTO public.app_config (key, value) VALUES
  ('ai_operation_result_hours', '24')
ON CONFLICT (key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.ai_operations (
  user_id           uuid        NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  operation_id      uuid        NOT NULL,
  kind              text        NOT NULL CHECK (kind IN ('pack_trip', 'item_photo')),
  -- sha256 della richiesta in forma canonica, senza l'ID: mai immagini o token.
  request_hash      text        NOT NULL,
  status            text        NOT NULL CHECK (status IN ('running', 'succeeded', 'failed')),
  attempt           integer     NOT NULL DEFAULT 1 CHECK (attempt >= 1),
  lease_until       timestamptz,
  -- Il credito tenuto adesso ({"source": "monthly", "window_started_at"} o
  -- {"source": "bonus", "grant_id"}); null dopo il rimborso.
  credit            jsonb,
  refunds           integer     NOT NULL DEFAULT 0,
  result            jsonb,
  result_expires_at timestamptz,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, operation_id)
);
CREATE INDEX IF NOT EXISTS ai_operations_results_idx
  ON public.ai_operations (result_expires_at) WHERE result IS NOT NULL;
CREATE INDEX IF NOT EXISTS ai_operations_running_idx
  ON public.ai_operations (lease_until) WHERE status = 'running';
ALTER TABLE public.ai_operations ENABLE ROW LEVEL SECURITY;

-- Un credito AI: prima la quota mensile, poi i crediti extra che scadono
-- prima. Con la quota mensile ricorda la finestra, per il rimborso. null se
-- non ne restano.
CREATE OR REPLACE FUNCTION public.ai_credit_take(p_user_id uuid, p_now timestamptz)
RETURNS jsonb AS $$
DECLARE
  v_grant  uuid;
  v_window timestamptz;
BEGIN
  IF public.increment_usage(p_user_id, 'ai', p_now,
       public.app_config_int('ai_monthly_cap', 30),
       public.app_config_int('ai_window_days', 30) * 24 * 60) THEN
    SELECT window_started_at INTO v_window
    FROM public.usage_counters WHERE user_id = p_user_id AND kind = 'ai';
    RETURN jsonb_build_object('source', 'monthly', 'window_started_at', v_window);
  END IF;

  UPDATE public.ai_credit_grants g
  SET used = g.used + 1
  WHERE g.id = (
    SELECT id FROM public.ai_credit_grants
    WHERE user_id = p_user_id AND used < credits AND expires_at > p_now
    ORDER BY expires_at, granted_at
    LIMIT 1
    FOR UPDATE
  )
  RETURNING g.id INTO v_grant;

  IF v_grant IS NULL THEN
    RETURN NULL;
  END IF;
  RETURN jsonb_build_object('source', 'bonus', 'grant_id', v_grant);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp;

-- Ridà un credito preso da ai_credit_take. Il mese: solo se la finestra e'
-- ancora quella del consumo (un consumo senza finestra, delle app in giro
-- prima di questa migrazione, si rimborsa come prima).
CREATE OR REPLACE FUNCTION public.ai_credit_give_back(p_user_id uuid, p_credit jsonb)
RETURNS void AS $$
BEGIN
  IF p_credit->>'source' = 'monthly' THEN
    UPDATE public.usage_counters
    SET count = GREATEST(count - 1, 0)
    WHERE user_id = p_user_id AND kind = 'ai'
      AND (p_credit->>'window_started_at' IS NULL
           OR window_started_at = (p_credit->>'window_started_at')::timestamptz);
  ELSIF p_credit->>'source' = 'bonus' THEN
    UPDATE public.ai_credit_grants
    SET used = GREATEST(used - 1, 0)
    WHERE id = (p_credit->>'grant_id')::uuid AND user_id = p_user_id;
  END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp;

-- Le RPC delle app senza operation ID: stesse firme, ora con la finestra.
CREATE OR REPLACE FUNCTION public.consume_ai_credit(p_user_id uuid, p_now timestamptz)
RETURNS jsonb AS $$
  SELECT public.ai_credit_take(p_user_id, p_now);
$$ LANGUAGE sql SECURITY DEFINER
SET search_path = public, pg_temp;

CREATE OR REPLACE FUNCTION public.refund_ai_credit(p_user_id uuid, p_consumo jsonb)
RETURNS void AS $$
  SELECT public.ai_credit_give_back(p_user_id, p_consumo);
$$ LANGUAGE sql SECURITY DEFINER
SET search_path = public, pg_temp;

-- Prende in carico l'operazione. Risponde {"state": ...}:
--   started (con attempt): si chiama il modello, poi _finish o _fail;
--   done (con result): gia' fatta, il risultato senza un secondo credito;
--   busy: un altro tentativo e' in corso col lease valido;
--   conflict: lo stesso ID per un'altra richiesta;
--   expired: fatta, ma il risultato non c'e' piu' (l'ID non si riapre);
--   no_credit: crediti finiti (un ID nuovo non lascia ricevuta).
CREATE OR REPLACE FUNCTION public.ai_operation_begin(
  p_user_id       uuid,
  p_operation_id  uuid,
  p_kind          text,
  p_request_hash  text,
  p_now           timestamptz,
  p_lease_seconds integer
)
RETURNS jsonb AS $$
DECLARE
  v_op      public.ai_operations%ROWTYPE;
  v_credit  jsonb;
  v_lease   timestamptz := p_now + make_interval(secs => p_lease_seconds);
  v_attempt integer;
BEGIN
  INSERT INTO public.ai_operations AS o
    (user_id, operation_id, kind, request_hash, status, attempt, lease_until, created_at, updated_at)
  VALUES (p_user_id, p_operation_id, p_kind, p_request_hash, 'running', 1, v_lease, p_now, p_now)
  ON CONFLICT (user_id, operation_id) DO NOTHING;

  IF FOUND THEN
    v_credit := public.ai_credit_take(p_user_id, p_now);
    IF v_credit IS NULL THEN
      DELETE FROM public.ai_operations
      WHERE user_id = p_user_id AND operation_id = p_operation_id;
      RETURN jsonb_build_object('state', 'no_credit');
    END IF;
    UPDATE public.ai_operations SET credit = v_credit
    WHERE user_id = p_user_id AND operation_id = p_operation_id;
    RETURN jsonb_build_object('state', 'started', 'attempt', 1);
  END IF;

  SELECT * INTO v_op FROM public.ai_operations
  WHERE user_id = p_user_id AND operation_id = p_operation_id
  FOR UPDATE;

  IF v_op.kind <> p_kind OR v_op.request_hash <> p_request_hash THEN
    RETURN jsonb_build_object('state', 'conflict');
  END IF;

  IF v_op.status = 'succeeded' THEN
    IF v_op.result IS NULL OR v_op.result_expires_at <= p_now THEN
      RETURN jsonb_build_object('state', 'expired');
    END IF;
    RETURN jsonb_build_object('state', 'done', 'result', v_op.result);
  END IF;

  IF v_op.status = 'running' THEN
    IF v_op.lease_until > p_now THEN
      RETURN jsonb_build_object('state', 'busy');
    END IF;
    -- Il tentativo di prima non ha chiuso in tempo: questo prende il suo
    -- posto e il suo credito.
    UPDATE public.ai_operations
    SET attempt = attempt + 1, lease_until = v_lease, updated_at = p_now
    WHERE user_id = p_user_id AND operation_id = p_operation_id
    RETURNING attempt INTO v_attempt;
    RETURN jsonb_build_object('state', 'started', 'attempt', v_attempt);
  END IF;

  -- failed: il credito e' gia' stato restituito, il nuovo tentativo ne prende un altro.
  v_credit := public.ai_credit_take(p_user_id, p_now);
  IF v_credit IS NULL THEN
    RETURN jsonb_build_object('state', 'no_credit');
  END IF;
  UPDATE public.ai_operations
  SET status = 'running', attempt = attempt + 1, lease_until = v_lease,
      credit = v_credit, updated_at = p_now
  WHERE user_id = p_user_id AND operation_id = p_operation_id
  RETURNING attempt INTO v_attempt;
  RETURN jsonb_build_object('state', 'started', 'attempt', v_attempt);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp;

-- Chiude il tentativo con il risultato. false se il tentativo non e' piu'
-- quello in corso.
CREATE OR REPLACE FUNCTION public.ai_operation_finish(
  p_user_id      uuid,
  p_operation_id uuid,
  p_attempt      integer,
  p_result       jsonb,
  p_now          timestamptz
)
RETURNS boolean AS $$
BEGIN
  UPDATE public.ai_operations
  SET status = 'succeeded', result = p_result, lease_until = NULL, updated_at = p_now,
      result_expires_at = p_now + make_interval(
        hours => public.app_config_int('ai_operation_result_hours', 24))
  WHERE user_id = p_user_id AND operation_id = p_operation_id
    AND status = 'running' AND attempt = p_attempt;
  RETURN FOUND;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp;

-- Chiude il tentativo con un errore e rimborsa il credito, una volta sola.
-- false se il tentativo non e' piu' quello in corso.
CREATE OR REPLACE FUNCTION public.ai_operation_fail(
  p_user_id      uuid,
  p_operation_id uuid,
  p_attempt      integer,
  p_now          timestamptz
)
RETURNS boolean AS $$
DECLARE
  v_op public.ai_operations%ROWTYPE;
BEGIN
  SELECT * INTO v_op FROM public.ai_operations
  WHERE user_id = p_user_id AND operation_id = p_operation_id
  FOR UPDATE;
  IF NOT FOUND OR v_op.status <> 'running' OR v_op.attempt <> p_attempt THEN
    RETURN false;
  END IF;

  IF v_op.credit IS NOT NULL THEN
    PERFORM public.ai_credit_give_back(p_user_id, v_op.credit);
  END IF;
  UPDATE public.ai_operations
  SET status = 'failed', credit = NULL, lease_until = NULL, updated_at = p_now,
      refunds = refunds + (v_op.credit IS NOT NULL)::integer
  WHERE user_id = p_user_id AND operation_id = p_operation_id;
  RETURN true;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp;

-- Risultati oltre le 24 ore via; operazioni ferme oltre il lease da piu' di 10
-- minuti (worker morto e app che non ha riprovato) rimborsate.
CREATE OR REPLACE FUNCTION public.ai_operations_maintenance(p_now timestamptz)
RETURNS void AS $$
DECLARE
  v_op record;
BEGIN
  UPDATE public.ai_operations
  SET result = NULL
  WHERE result IS NOT NULL AND result_expires_at <= p_now;

  FOR v_op IN
    SELECT user_id, operation_id, attempt FROM public.ai_operations
    WHERE status = 'running' AND lease_until < p_now - interval '10 minutes'
    FOR UPDATE SKIP LOCKED
  LOOP
    PERFORM public.ai_operation_fail(v_op.user_id, v_op.operation_id, v_op.attempt, p_now);
  END LOOP;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp;

REVOKE ALL ON FUNCTION public.ai_credit_take(uuid, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ai_credit_give_back(uuid, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.consume_ai_credit(uuid, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.refund_ai_credit(uuid, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ai_operation_begin(uuid, uuid, text, text, timestamptz, integer)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ai_operation_finish(uuid, uuid, integer, jsonb, timestamptz)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ai_operation_fail(uuid, uuid, integer, timestamptz)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ai_operations_maintenance(timestamptz)
  FROM PUBLIC, anon, authenticated;

SELECT cron.schedule(
  'ai-operations-maintenance',
  '*/15 * * * *',
  $$SELECT public.ai_operations_maintenance(now())$$
);
