-- Scratch PostgreSQL only. No provider or deployment.
begin;
create function pg_temp.fixture_part(ids text[]) returns jsonb language sql as $$
  select jsonb_build_object('version','order-summary.v1','rows','[]'::jsonb,
    'sources',jsonb_agg(jsonb_build_object('id',x,'notes',array['synthetic verified']) order by n))
  from unnest(ids) with ordinality as source(x,n)
$$;
do $$ <<source_fixture>>
declare
 owner constant uuid := '22222222-2222-4222-8222-222222222222';
 another constant uuid := '11111111-1111-4111-8111-111111111111';
 caller constant uuid := '11111112-1111-4111-8111-111111111111';
 ids text[] := array(select 'p'||i from generate_series(1,12) i);
 snap jsonb;
 job uuid;
 leased jsonb;
 first jsonb:=pg_temp.fixture_part(ids[1:3]);
 second jsonb:=pg_temp.fixture_part(ids[4:6]);
 third jsonb:=pg_temp.fixture_part(ids[7:9]);
 fourth jsonb:=pg_temp.fixture_part(ids[10:12]);
 older jsonb;
begin
  if has_function_privilege('authenticated','public.order_summary_job_claim_sources_v1()','execute')
    or has_function_privilege('anon','public.order_summary_job_user_sources_v1(uuid,text,uuid)','execute')
    or not has_function_privilege('service_role','public.order_summary_job_finish_sources_v1(uuid,int,uuid,jsonb)','execute')
    or has_table_privilege('service_role','order_summary_jobs.source_checkpoints','select')
    then raise exception 'checkpoint grants'; end if;
  snap:=public.order_summary_job_user_v1(owner,'start',null,caller,repeat('a',64),
    '[[1,2,3],[4,5,6],[7,8,9],[10,11,12]]',ids);
  job:=(snap->>'id')::uuid;
  for n in 1..2 loop
    leased:=public.order_summary_job_claim_sources_v1();
    if (leased->>'ordinal')::int is distinct from n then raise exception 'initial claim'; end if;
    if not public.order_summary_job_finish_v1(job,n,(leased->>'lease')::uuid,case when n=1 then first else second end)
      then raise exception 'initial finish'; end if;
  end loop;
  older:=public.order_summary_job_user_v1(owner,'status',job);
  if older->>'completed'<>'6' or older ? 'parts' then raise exception 'initial six'; end if;
  leased:=public.order_summary_job_claim_sources_v1();
  if leased->'unresolved' is distinct from '["p7","p8","p9"]'::jsonb then raise exception 'third cohort missing'; end if;
  if public.order_summary_job_finish_sources_v1(job,3,caller,'[]') then raise exception 'stale lease writes'; end if;
  if not public.order_summary_job_finish_sources_v1(job,3,(leased->>'lease')::uuid,jsonb_build_array(
      jsonb_build_object('id','p7','status','confirmed','result',pg_temp.fixture_part(array['p7'])),
      jsonb_build_object('id','p8','status','confirmed','result',pg_temp.fixture_part(array['p8'])),
      jsonb_build_object('id','p9','status','review')))
    then raise exception 'mixed checkpoint rejected'; end if;
  if public.order_summary_job_finish_sources_v1(job,3,(leased->>'lease')::uuid,'[]') then raise exception 'replayed lease'; end if;
  snap:=public.order_summary_job_user_sources_v1(owner,'status',job);
  if snap->>'completed' is distinct from '8' or snap ? 'parts' or
    snap->'source_states'->8->>'state' is distinct from 'review'
    then raise exception 'visible partial progress/unsafe result'; end if;
  if public.order_summary_job_user_sources_v1(another,'status',job)->>'error' is distinct from 'not_found'
    then raise exception 'other owner reads'; end if;
  update saip_private.fixture_members set team='separate-team' where actor=owner;
  if public.order_summary_job_user_sources_v1(owner,'status',job)->>'error' is distinct from 'not_found'
     then raise exception 'stale team reads'; end if;
  update saip_private.fixture_members set team='synthetic-team' where actor=owner;
  leased:=public.order_summary_job_claim_sources_v1();
  if leased->>'ordinal' is distinct from '4' or
     not public.order_summary_job_finish_v1(job,4,(leased->>'lease')::uuid,fourth)
    then raise exception 'fourth cohort'; end if;
  snap:=public.order_summary_job_user_sources_v1(owner,'status',job);
  if snap->>'state' is distinct from 'needs_review' or snap->>'completed' is distinct from '11'
     or snap ? 'parts' then raise exception 'partial exposed'; end if;
  snap:=public.order_summary_job_user_sources_v1(owner,'retry',job);
  if snap->>'completed' is distinct from '11' then raise exception 'retry lost checkpoints'; end if;
  leased:=public.order_summary_job_claim_sources_v1();
  if leased->>'ordinal' is distinct from '3' or leased->'unresolved' is distinct from '["p9"]'::jsonb
    or leased->'packet' is distinct from '[7,8,9]'::jsonb then raise exception 'retry targets or context'; end if;
  if public.order_summary_job_finish_sources_v1(job,3,(leased->>'lease')::uuid,jsonb_build_array(
    jsonb_build_object('id','p7','status','confirmed','result',pg_temp.fixture_part(array['p7']))))
    then raise exception 'cannot overwrite verified source'; end if;
  if not public.order_summary_job_finish_sources_v1(job,3,(leased->>'lease')::uuid,jsonb_build_array(
    jsonb_build_object('id','p9','status','confirmed','result',pg_temp.fixture_part(array['p9']))))
    then raise exception 'retry completion'; end if;
  snap:=public.order_summary_job_user_sources_v1(owner,'status',job);
  if snap->>'state' is distinct from 'complete' or snap->>'completed' is distinct from '12'
     or snap->'parts' is distinct from jsonb_build_array(first,second,third,fourth)
    then raise exception 'expected old and ordered new result unchanged'; end if;
  if exists(select 1 from order_summary_jobs.source_checkpoints c where c.job=source_fixture.job)
    then raise exception 'checkpoint rows retained past completion'; end if;
end $$;
rollback;

begin;
do $$
declare
 owner constant uuid := '22222222-2222-4222-8222-222222222222';
 caller constant uuid := '11111122-1111-4111-8111-111111111111';
 snap jsonb;
 job uuid;
 lease jsonb;
begin
 snap:=public.order_summary_job_user_v1(owner,'start',null,caller,repeat('b',64),'[[1]]',array['p1']);
 job:=(snap->>'id')::uuid;
 for pass in 1..2 loop
   lease:=public.order_summary_job_claim_sources_v1();
   if (lease->>'attempt')::int is distinct from pass then raise exception 'attempt budget'; end if;
   if not public.order_summary_job_finish_sources_v1(job,1,(lease->>'lease')::uuid,'[{"id":"p1","status":"review"}]')
     then raise exception 'review persistence'; end if;
   if pass=1 then perform public.order_summary_job_user_sources_v1(owner,'retry',job); end if;
 end loop;
 snap:=public.order_summary_job_user_sources_v1(owner,'retry',job);
 if snap->>'state' is distinct from 'needs_review' or snap->>'retryable' is distinct from 'false'
   or snap->'source_states'->0->>'state' is distinct from 'review'
   or snap ? 'parts' or public.order_summary_job_claim_sources_v1() is not null
   then raise exception 'terminal manual review failed'; end if;
end $$;
rollback;
