-- Scratch-only synthetic owner grant; never use an actual account here.
begin;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('fixture.claim_actor',true),'')::uuid
$$;
do $$ <<allowance_fixture>>
declare
  baseline constant uuid := '11111111-1111-4111-8111-111111111111';
  test_owner constant uuid := '22222222-2222-4222-8222-222222222222';
  key_id constant uuid := '11111112-1111-4111-8111-111111111111';
  utc_day date := (now() at time zone 'UTC')::date;
  ends_at timestamptz := ((utc_day+1)::timestamp at time zone 'UTC');
  jid uuid;
  leased jsonb;
  snap jsonb;
begin
  if has_table_privilege('authenticated','order_summary_limits.daily_override_v1','insert')
    or has_table_privilege('anon','order_summary_limits.daily_override_v1','insert')
    or has_table_privilege('service_role','order_summary_limits.daily_override_v1','insert')
    or has_function_privilege('authenticated','order_summary_limits.daily_cap_v1(uuid,date)','execute')
    or has_function_privilege('anon','order_summary_limits.daily_cap_v1(uuid,date)','execute')
    or has_function_privilege('service_role','order_summary_limits.daily_cap_v1(uuid,date)','execute')
    then raise exception 'override write/read ACL'; end if;
  insert into order_summary_limits.usage_v1(owner_id,minute_start,minute_count,day_start,day_count)
  values(baseline,date_trunc('minute',now())-interval '2 minutes',0,utc_day,49),
        (test_owner,date_trunc('minute',now())-interval '2 minutes',0,utc_day,49)
  on conflict(owner_id) do update set
     minute_start=excluded.minute_start,minute_count=excluded.minute_count,
     day_start=excluded.day_start,day_count=excluded.day_count;
  insert into order_summary_limits.daily_override_v1(owner_id,utc_day,cap,expires_at)
    values(test_owner,utc_day,100,ends_at);
  if order_summary_limits.daily_cap_v1(baseline,utc_day)<>50
    or order_summary_limits.daily_cap_v1(test_owner,utc_day)<>100
    or order_summary_limits.daily_cap_v1(test_owner,utc_day+1)<>50
    or order_summary_limits.daily_cap_v1(test_owner,utc_day-1)<>50
    then raise exception 'owner or UTC day not scoped'; end if;
  perform set_config('fixture.claim_actor',baseline::text,true);
  if not public.order_summary_take_slot_v1() then raise exception 'ordinary 49 to 50'; end if;
  if public.order_summary_take_slot_v1() then raise exception 'ordinary 51 allowed'; end if;
  perform set_config('fixture.claim_actor',test_owner::text,true);
  if not public.order_summary_take_slot_v1() then raise exception 'test 49 to 50'; end if;
  if not public.order_summary_take_slot_v1() then raise exception 'test 51 denied'; end if;
  update order_summary_limits.usage_v1 u set day_count=99 where u.owner_id=test_owner;
  snap:=public.order_summary_job_user_v1(test_owner,'start',null,key_id,repeat('c',64),
      '[[1,2],[3]]',array['p1','p2','p3']);
  jid:=(snap->>'id')::uuid;
  leased:=public.order_summary_job_claim_sources_v1();
  if leased->>'ordinal' is distinct from '1' then raise exception '99 to 100 durable'; end if;
  if not public.order_summary_job_finish_sources_v1(jid,1,(leased->>'lease')::uuid,
      '[{"id":"p1","status":"confirmed","result":{"version":"order-summary.v1","sources":[{"id":"p1","notes":["fixture"]}],"rows":[]}},{"id":"p2","status":"review"}]')
    then raise exception 'fixture checkpoint'; end if;
  if public.order_summary_take_slot_v1() or public.order_summary_job_claim_sources_v1() is not null
    then raise exception '101 allowed'; end if;
  snap:=public.order_summary_job_user_sources_v1(test_owner,'status',jid);
  if snap->>'completed' is distinct from '1' or snap->>'block_reason' is distinct from 'daily_quota'
    or snap->>'retryable' is distinct from 'false' or snap ? 'parts'
    then raise exception 'override terminal/status consistency'; end if;
  update order_summary_limits.daily_override_v1 o set expires_at=now()-interval '1 second'
    where o.owner_id=test_owner and o.utc_day=allowance_fixture.utc_day;
  if order_summary_limits.daily_cap_v1(test_owner,utc_day)<>50 then raise exception 'absolute expiry'; end if;
end $$;
rollback;
