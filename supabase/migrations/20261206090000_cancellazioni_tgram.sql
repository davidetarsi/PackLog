-- Cancellazione dell'account: i dati su tgram-analytics da finire.
--
-- `hard-delete-account` chiede a tgram di cancellare gli eventi dell'utente
-- prima di cancellare l'account. Se tgram non risponde, l'ID finisce qui e la
-- Edge Function `tgram-cancellazioni` lo riprova una volta al giorno; la riga
-- sparisce appena tgram conferma. Solo l'ID e dati di servizio: nessuna FK
-- verso auth.users, perché l'utente non c'è più.
--
-- Prima di applicarla (Davide), su DEV e su PROD, nel Vault del progetto:
--   select vault.create_secret('https://<ref>.supabase.co', 'project_url');
--   select vault.create_secret('<segreto lungo>', 'tgram_cron_secret');
-- e lo stesso segreto come CRON_SECRET delle Edge Functions. Senza i due
-- segreti il cron fallisce ogni giorno senza danni (si vede nel suo log).

CREATE EXTENSION IF NOT EXISTS pg_net;

CREATE TABLE IF NOT EXISTS public.tgram_cancellazioni_da_finire (
  user_id       uuid        PRIMARY KEY,
  creata_il     timestamptz NOT NULL DEFAULT now(),
  tentativi     integer     NOT NULL DEFAULT 0,
  ultimo_errore text
);

-- Solo il service role: RLS senza policy e nessun privilegio ai client.
ALTER TABLE public.tgram_cancellazioni_da_finire ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.tgram_cancellazioni_da_finire FROM PUBLIC, anon, authenticated;

SELECT cron.schedule(
  'tgram-cancellazioni',
  '30 3 * * *',
  $$SELECT net.http_post(
      url := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'project_url')
             || '/functions/v1/tgram-cancellazioni',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-cron-secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'tgram_cron_secret')),
      body := '{}'::jsonb
    )$$
);
