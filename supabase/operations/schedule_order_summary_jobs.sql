-- Deployment operator only; intentionally NOT a migration or executed by tests.
-- Provision Vault secrets order_summary_worker_url (exact HTTPS function URL
-- without query string) and order_summary_worker_key (unique random >=32 chars,
-- same as Edge ORDER_SUMMARY_JOB_WORKER_KEY). Never store values here.
-- Keep ORDER_SUMMARY_JOBS_ENABLED off until scheduler, grants and isolation pass.
begin;
do $$
begin
  if not exists (select 1 from vault.decrypted_secrets
        where name='order_summary_worker_url' and decrypted_secret ~ '^https://[^/?]+/functions/v1/order-summary$')
     or not exists (select 1 from vault.decrypted_secrets
        where name='order_summary_worker_key' and length(decrypted_secret)>=32)
  then raise exception 'Order summary worker Vault configuration is missing'; end if;
end $$;
-- pg_net request headers can be visible to privileged DB roles. Use only
-- the dedicated worker key here, not service_role or a user bearer token.
select cron.schedule('order-summary-queue-worker-v1', '15 seconds', $schedule$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name='order_summary_worker_url')
      || '?worker=1',
    headers := jsonb_build_object(
      'content-type','application/json',
      'x-order-summary-worker',(select decrypted_secret from vault.decrypted_secrets where name='order_summary_worker_key')
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 145000
  )
$schedule$);
-- TTL holds even if the worker feature flag is turned off; the normal worker
-- claim also cleans expired jobs before reading. FK cascades to raw/results.
select cron.schedule('order-summary-ttl-v1', '* * * * *', $schedule$
  delete from order_summary_jobs.jobs where expires_at <= statement_timestamp()
$schedule$);
commit;
