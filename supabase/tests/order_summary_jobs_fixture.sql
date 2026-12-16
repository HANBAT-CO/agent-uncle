-- Executed by tool/order_ocr/test_durable_sql.sh against isolated PostgreSQL.
do $$
declare
  owner uuid := '11111111-1111-4111-8111-111111111111';
  other uuid := '22222222-2222-4222-8222-222222222222';
  key uuid := '33333333-3333-4333-8333-333333333333';
  packets jsonb := '[["a","b","c"],["d","e","f"],["g","h","i"],["j","k","l"]]';
  ids text[] := array['a','b','c','d','e','f','g','h','i','j','k','l'];
  job uuid;
  a jsonb;
  b jsonb;
  c jsonb;
  d jsonb;
  snap jsonb;
begin
  if has_function_privilege('authenticated','public.order_summary_job_claim_v1()','execute')
    or has_function_privilege('anon','public.order_summary_job_user_v1(uuid,text,uuid,uuid,text,jsonb,text[])','execute')
    or has_table_privilege('service_role','order_summary_jobs.parts','select')
  then raise exception 'grants'; end if;
  snap := public.order_summary_job_user_v1(owner,'start',null,key,repeat('a',64),packets,ids);
  job := (snap->>'id')::uuid;
  if job is null or snap->>'state' <> 'queued' then raise exception 'start: %',snap; end if;
  if (public.order_summary_job_user_v1(owner,'start',null,key,repeat('a',64),packets,ids)->>'id')::uuid <> job
    then raise exception 'duplicate'; end if;
  if public.order_summary_job_user_v1(owner,'start',null,key,repeat('b',64),packets,ids)->>'error' <> 'conflict'
    then raise exception 'digest mismatch'; end if;
  if public.order_summary_job_user_v1(other,'status',job)->>'error' <> 'not_found'
    then raise exception 'other user'; end if;
  update saip_private.fixture_members set team='other-team' where actor=owner;
  if public.order_summary_job_user_v1(owner,'status',job)->>'error' <> 'not_found' or
    public.order_summary_job_claim_v1() is not null then raise exception 'team switch'; end if;
  update saip_private.fixture_members set team='synthetic-team' where actor=owner;
  a:=public.order_summary_job_claim_v1(); b:=public.order_summary_job_claim_v1();
  if a is null or b is null or a->>'ordinal'=b->>'ordinal' or public.order_summary_job_claim_v1() is not null
    then raise exception 'concurrency'; end if;
  if not public.order_summary_job_finish_v1(job,(a->>'ordinal')::int,(a->>'lease')::uuid,'{"fixture":"A"}') then raise exception 'finish1'; end if;
  c:=public.order_summary_job_claim_v1();
  perform public.order_summary_job_finish_v1(job,(b->>'ordinal')::int,(b->>'lease')::uuid,'{"fixture":"B"}');
  d:=public.order_summary_job_claim_v1();
  perform public.order_summary_job_finish_v1(job,(c->>'ordinal')::int,(c->>'lease')::uuid,'{"fixture":"C"}');
  -- Lease uncertainty must not automatically replay, even after worker restart.
  update order_summary_jobs.parts set lease_until=statement_timestamp()-interval '1 second'
    where order_summary_jobs.parts.job=(d->>'job')::uuid and ordinal=(d->>'ordinal')::int;
  if public.order_summary_job_claim_v1() is not null then raise exception 'unknown automatically replayed'; end if;
  snap:=public.order_summary_job_user_v1(owner,'latest');
  if snap->>'state' <> 'needs_review' or (snap->>'completed')::int <> 9 or snap ? 'parts' then raise exception 'partial result: %',snap; end if;
  if public.order_summary_job_finish_v1(job,(d->>'ordinal')::int,(d->>'lease')::uuid,'{"fixture":"STALE"}')
    then raise exception 'stale writer accepted'; end if;
  perform public.order_summary_job_user_v1(owner,'retry',job);
  a:=public.order_summary_job_claim_v1();
  if a->>'ordinal' <> d->>'ordinal' or a->>'lease' = d->>'lease'
    then raise exception 'retry did not preserve without replay'; end if;
  if not public.order_summary_job_finish_v1(job,(a->>'ordinal')::int,(a->>'lease')::uuid,'{"fixture":"D"}')
    then raise exception 'finish after retry'; end if;
  snap:=public.order_summary_job_user_v1(owner,'status',job);
  if snap->>'state' <> 'complete' or (snap->>'completed')::int <> 12 or jsonb_array_length(snap->'parts') <> 4
    then raise exception 'complete: %',snap; end if;
  if exists(select 1 from order_summary_jobs.parts p where p.job=(snap->>'id')::uuid and p.packet is not null)
    then raise exception 'raw after complete'; end if;
  update order_summary_jobs.jobs j set expires_at=statement_timestamp()-interval '1 second' where j.id=(snap->>'id')::uuid;
  perform public.order_summary_job_claim_v1();
  if exists(select 1 from order_summary_jobs.jobs j where j.id=(snap->>'id')::uuid)
    then raise exception 'expiry cleanup'; end if;
end $$;
