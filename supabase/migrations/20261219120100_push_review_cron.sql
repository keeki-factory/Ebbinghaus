-- Calls the `push-review` Edge Function every 15 minutes.
-- https://supabase.com/docs/guides/functions/schedule-functions
--
-- Before this job can succeed, create two Vault secrets (SQL editor):
--   select vault.create_secret('https://<project-ref>.supabase.co', 'project_url');
--   select vault.create_secret('<random string, same as PUSH_CRON_SECRET>', 'push_cron_secret');
-- Secrets are read when the job runs, so they are never stored in this file.

create extension if not exists pg_cron;
create extension if not exists pg_net;

select cron.schedule(
    'push-review-every-15-minutes',
    '*/15 * * * *',
    $$
    select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url')
            || '/functions/v1/push-review',
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'push_cron_secret')
        ),
        body := '{}'::jsonb,
        timeout_milliseconds := 30000
    );
    $$
);
