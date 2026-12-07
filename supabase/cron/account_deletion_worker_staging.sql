-- Staging-only setup for the account-deletion Edge Function.
-- Before running this script, add these three values to Supabase Vault:
--   turfscore_staging_project_url      = https://amrriiqkqbrqcqfkrexx.supabase.co
--   turfscore_staging_publishable_key  = staging project's publishable key
--   turfscore_staging_deletion_worker  = same random secret as the
--     ACCOUNT_DELETION_WORKER_SECRET Edge Function secret
-- The worker secret must be generated locally and must never be committed.

create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;

select cron.schedule(
  'turfscore-account-deletion-worker',
  '*/5 * * * *',
  $$
    select net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets
              where name = 'turfscore_staging_project_url')
             || '/functions/v1/account-deletion',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'apikey', (select decrypted_secret from vault.decrypted_secrets
                   where name = 'turfscore_staging_publishable_key'),
        'x-account-deletion-worker-secret',
          (select decrypted_secret from vault.decrypted_secrets
           where name = 'turfscore_staging_deletion_worker')
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 10000
    );
  $$
);
