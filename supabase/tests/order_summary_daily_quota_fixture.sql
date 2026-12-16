-- PostgreSQL fixture for the observed 1/12 stall after the 50th slot.
begin;
do $$
declare
 owner constant uuid := '22222222-2222-4222-8222-222222222222';
 key_id constant uuid := '11111122-1111-4111-8111-111111111111';
 other_user constant uuid := '11111111-1111-4111-8111-111111111111';
 ids text[] := array(select 'p'||i from generate_series(1,12) i);
 snap jsonb;
 jid uuid;
 leased jsonb;
 actual_count int;
begin
  insert into order_summary_limits.usage_v1(owner_id,minute_start,minute_count,day_start,day_count)
    values(owner,date_trunc('minute',now())-interval '2 minutes',4,(now() at time zone 'UTC')::date,49);
  snap:=public.order_summary_job_user_v1(owner,'start',null,key_id,repeat('a',64),
    '[[1,2,3],[4,5,6],[7,8,9],[10,11,12]]',ids);
  jid:=(snap->>'id')::uuid;
  update order_summary_jobs.jobs j set expires_at=least(j.expires_at,
      ((now() at time zone 'UTC')::date+1)::timestamp at time zone 'UTC'-interval '1 second')
    where j.id=jid;
  leased:=public.order_summary_job_claim_sources_v1();
  if leased->>'ordinal' is distinct from '1' then raise exception 'first claim'; end if;
  snap:=public.order_summary_job_user_sources_v1(owner,'status',jid);
  if snap->>'state' is distinct from 'running' or snap ? 'block_reason' then raise exception 'last active lease blocked'; end if;
  if not public.order_summary_job_finish_sources_v1(jid,1,(leased->>'lease')::uuid,
    '[{"id":"p1","status":"confirmed","result":{"version":"order-summary.v1","sources":[{"id":"p1","notes":["fixture"]}],"rows":[]}},{"id":"p2","status":"review"},{"id":"p3","status":"review"}]')
    then raise exception 'first checkpoint'; end if;
  if public.order_summary_job_claim_sources_v1() is not null then raise exception 'quota lifted'; end if;
  snap:=public.order_summary_job_user_v1(owner,'status',jid);
  if snap->>'state' is distinct from 'queued' then raise exception 'legacy reproduction lost'; end if;
  snap:=public.order_summary_job_user_sources_v1(owner,'status',jid);
  if snap->>'state' is distinct from 'needs_review'
    or snap->>'completed' is distinct from '1' or snap->>'total' is distinct from '12'
    or snap->>'retryable' is distinct from 'false' or snap ? 'parts'
    or snap->>'block_reason' is distinct from 'daily_quota'
    or snap->>'can_resume_after_reset' is distinct from 'false'
    or snap->'source_states'->0->>'state' is distinct from 'confirmed'
    or snap->'source_states'->3->>'state' is distinct from 'pending'
    then raise exception 'daily terminal status invalid'; end if;
  if public.order_summary_job_user_sources_v1(owner,'retry',jid) is distinct from snap
    or public.order_summary_job_user_sources_v1(other_user,'status',jid)->>'error' is distinct from 'not_found'
    then raise exception 'quota retry or scope'; end if;
  select count(*) into actual_count from order_summary_jobs.parts p where p.job=jid and p.state='queued' and p.attempts=0;
  if actual_count<>3 then raise exception 'queued parts changed'; end if;
  update order_summary_limits.usage_v1 u set day_start=(now() at time zone 'UTC')::date-1 where u.owner_id=owner;
  snap:=public.order_summary_job_user_sources_v1(owner,'status',jid);
  if snap ? 'block_reason' or snap->>'state' is distinct from 'queued'
    then raise exception 'day boundary is not terminal permanently'; end if;
end $$;
rollback;
