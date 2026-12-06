-- Cron delle cancellazioni tgram: la chiamata aspetta la funzione fino a
-- 150 s (prima 5 s, il predefinito di pg_net), cioè il limite di una Edge
-- Function; la funzione lavora a blocchi di 20 righe per starci dentro.
-- Stesso nome del job: cron.schedule lo aggiorna.
--
-- Dove guardare: se mancano i segreti del Vault la chiamata non parte e
-- l'errore è in cron.job_run_details; se parte, l'esito HTTP è in
-- net._http_response e gli errori della funzione nei suoi log.
SELECT cron.schedule(
  'tgram-cancellazioni',
  '30 3 * * *',
  $$SELECT net.http_post(
      url := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'project_url')
             || '/functions/v1/tgram-cancellazioni',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-cron-secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'tgram_cron_secret')),
      body := '{}'::jsonb,
      timeout_milliseconds := 150000
    )$$
);
