-- Real PostgreSQL, never deployed. 12 sources, ~12 MB with high-entropy data.
begin;
create temporary table stage_payloads on commit drop as
select g as grp, jsonb_agg(jsonb_build_object('id','p'||((g-1)*3+i),'mime','image/jpeg','data',data) order by i)::text as payload
from (
  select g,i,left(string_agg(md5(g::text||':'||i::text||':'||chunk::text),'' order by chunk),997500) data
  from generate_series(1,4) g cross join generate_series(1,3) i cross join generate_series(1,31172) chunk
  group by g,i
) q
group by g;
do $$ <<order_summary_staged_fixture>>
declare
  actor constant uuid := '11111111-1111-4111-8111-111111111111';
  alt constant uuid := '22222222-2222-4222-8222-222222222222';
  keyid constant uuid := '67676767-6767-4767-8767-676767676767';
  digest constant text := repeat('a',64);
  uid uuid;
  jid uuid;
  info jsonb;
  claimed jsonb;
  reconstructed text;
  payload_bytes int[];
  ids text[] := array(select 'p'||i from generate_series(1,12) i);
  ts timestamptz;
  max_put_ms float8 := 0;
  put_ms float8;
  writes int := 0;
  retry_key uuid;
begin
  if has_function_privilege('authenticated',
    'public.order_summary_job_put_chunk_v1(uuid,uuid,int,int,text)','execute')
    or has_function_privilege('anon',
    'public.order_summary_job_read_chunk_v1(uuid,int,uuid,int)','execute')
    or has_table_privilege('service_role','order_summary_jobs.upload_chunks','select')
    then raise exception 'staging grants'; end if;
  select array_agg(length(payload) order by grp) into payload_bytes from stage_payloads;
  if (select sum(x) from unnest(payload_bytes) x)<11970000 then raise exception 'fixture too small'; end if;
  info := public.order_summary_job_begin_upload_v1(actor,keyid,digest,ids,payload_bytes,array[3,3,3,3]);
  uid := (info->>'upload_id')::uuid;
  if uid is null then raise exception 'begin failed'; end if;
  if (public.order_summary_job_begin_upload_v1(actor,keyid,repeat('b',64),ids,payload_bytes,array[3,3,3,3])->>'error') <> 'conflict'
    then raise exception 'digest changed'; end if;
  if public.order_summary_job_put_chunk_v1(alt,uid,1,1,repeat('t',524288))->>'error' <> 'not_found'
    then raise exception 'another user wrote'; end if;
  update saip_private.fixture_members set team='other-team' where fixture_members.actor=order_summary_staged_fixture.actor;
  if public.order_summary_job_put_chunk_v1(actor,uid,1,1,repeat('t',524288))->>'error' <> 'not_found'
    then raise exception 'stale scope wrote'; end if;
  update saip_private.fixture_members set team='synthetic-team' where fixture_members.actor=order_summary_staged_fixture.actor;
  ts := clock_timestamp();
  for group_index in 1..4 loop
    if group_index=4 then
      if public.order_summary_job_publish_upload_v1(actor,uid)->>'error' <> 'incomplete'
         or public.order_summary_job_user_v1(actor,'latest')->>'error' <> 'not_found'
         or public.order_summary_job_claim_v1() is not null
        then raise exception 'partial input is visible'; end if;
      info:=public.order_summary_job_begin_upload_v1(actor,keyid,digest,ids,payload_bytes,array[3,3,3,3]);
      if (info->>'upload_id')::uuid is distinct from uid or jsonb_array_length(info->'uploaded')<>18
        then raise exception 'resume 9/12'; end if;
    end if;
    for seq in 1..((payload_bytes[group_index]+524287)/524288) loop
      put_ms:=extract(epoch from clock_timestamp())*1000;
      if public.order_summary_job_put_chunk_v1(actor,uid,group_index,seq,
        (select substr(p.payload,(seq-1)*524288+1,524288) from stage_payloads p where p.grp=group_index))
        ->>'saved' <> 'true' then raise exception 'fragment rejected'; end if;
      max_put_ms:=greatest(max_put_ms,extract(epoch from clock_timestamp())*1000-put_ms);
      writes:=writes+1;
    end loop;
  end loop;
  info:=public.order_summary_job_publish_upload_v1(actor,uid);
  jid:=(info->>'id')::uuid;
  if jid is null or (info->>'total')::int<>12 then raise exception 'publish'; end if;
  if public.order_summary_job_publish_upload_v1(actor,uid) is distinct from info
    then raise exception 'lost publish acknowledgment reran'; end if;
  if public.order_summary_job_begin_upload_v1(actor,keyid,digest,ids,payload_bytes,array[3,3,3,3])->'snapshot' is distinct from info
    then raise exception 'lost begin response'; end if;
  delete from order_summary_limits.usage_v1 where owner_id=actor;
  claimed:=public.order_summary_job_claim_v1();
  if claimed->'packet'->>'staged' is distinct from 'true' then raise exception 'no marker'; end if;
  if public.order_summary_job_read_chunk_v1(jid,1,keyid,1) is not null then raise exception 'wrong lease read'; end if;
  select string_agg(public.order_summary_job_read_chunk_v1(jid,1,(claimed->>'lease')::uuid,i),'' order by i)
    into reconstructed from generate_series(1,6) i;
  if reconstructed is distinct from (select payload from stage_payloads where stage_payloads.grp=1)
    then raise exception 'fragment bytes changed % ids % leasecount %',length(reconstructed),claimed->>'ordinal',(select count(*) from order_summary_jobs.upload_chunks c where c.upload_id=uid and c.grp=1); end if;
  if not public.order_summary_job_finish_v1(jid,1,(claimed->>'lease')::uuid,'{}') then raise exception 'finish failed'; end if;
  if exists(select 1 from order_summary_jobs.upload_chunks where upload_id=uid and upload_chunks.grp=1)
    then raise exception 'saved photo bytes retained'; end if;
  raise notice 'Staged fixture % bytes; % fragment writes max % ms; all writes/publish/read/assertions %',
    (select sum(x) from unnest(payload_bytes) x), writes, round(max_put_ms::numeric,2), clock_timestamp()-ts;
  update order_summary_jobs.jobs set expires_at=statement_timestamp()-interval '1 second' where id=jid;
  perform public.order_summary_job_claim_v1();
  if exists(select 1 from order_summary_jobs.uploads where id=uid) then raise exception 'job expiry retained upload'; end if;
  retry_key := gen_random_uuid();
  info:=public.order_summary_job_begin_upload_v1(actor,retry_key,digest,ids,payload_bytes,array[3,3,3,3]);
  uid:=(info->>'upload_id')::uuid;
  update order_summary_jobs.uploads set expires_at=statement_timestamp()-interval '1 second' where id=uid;
  perform public.order_summary_job_cleanup_uploads_v1();
  if exists(select 1 from order_summary_jobs.uploads where id=uid) then raise exception 'partial expiry'; end if;
end $$;
rollback;
