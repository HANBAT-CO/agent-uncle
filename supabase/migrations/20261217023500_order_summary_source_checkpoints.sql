begin;
create table order_summary_jobs.source_checkpoints (
  job uuid not null,
  ordinal int not null,
  source_id text not null,
  state text not null check (state in ('confirmed','review','failed')),
  result jsonb,
  primary key (job,ordinal,source_id),
  foreign key (job,ordinal) references order_summary_jobs.parts(job,ordinal) on delete cascade,
  check ((state='confirmed')=(result is not null))
);
alter table order_summary_jobs.source_checkpoints enable row level security;
revoke all on order_summary_jobs.source_checkpoints from public, anon, authenticated, service_role;
revoke all on schema order_summary_jobs from public, anon, authenticated;

create function order_summary_jobs.part_sources(jid uuid, number int) returns text[]
language sql stable set search_path='' as $$
  with bounds as (
    select coalesce(sum(p.file_count) filter (where p.ordinal<number),0)::int as skip,
      max(p.file_count) filter (where p.ordinal=number)::int as take
    from order_summary_jobs.parts p where p.job=jid
  )
  select j.source_ids[(skip+1):(skip+take)] from order_summary_jobs.jobs j,bounds where j.id=jid
$$;

create function public.order_summary_job_claim_sources_v1() returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  leased jsonb := public.order_summary_job_claim_v1();
  jid uuid;
  seq int;
  due jsonb;
  attempt_no int;
begin
  if leased is null or leased='null'::jsonb then return null; end if;
  jid:=(leased->>'job')::uuid;
  seq:=(leased->>'ordinal')::int;
  select jsonb_agg(x order by idx) into due
  from unnest(order_summary_jobs.part_sources(jid,seq)) with ordinality as address(x,idx)
  where not exists(select 1 from order_summary_jobs.source_checkpoints c where
    c.job=jid and c.ordinal=seq and c.source_id=x and c.state='confirmed');
  select p.attempts into attempt_no from order_summary_jobs.parts p where p.job=jid and p.ordinal=seq;
  return leased || jsonb_build_object('unresolved',coalesce(due,'[]'::jsonb),'attempt',attempt_no);
end $$;

create function public.order_summary_job_finish_sources_v1(
  job_id uuid, seq int, lease_id uuid, outcomes jsonb
) returns boolean language plpgsql security definer set search_path='' as $$
declare
  all_ids text[];
  unresolved text[];
  combined jsonb;
begin
  -- One transaction checks the live lease and team before noting any source.
  perform 1 from order_summary_jobs.parts p join order_summary_jobs.jobs j on j.id=p.job
    where p.job=job_id and p.ordinal=seq and p.lease=lease_id and p.state='running'
      and p.lease_until>statement_timestamp() and j.expires_at>statement_timestamp()
      and j.scope=order_summary_jobs.scope_for(j.owner) for update of p;
  if not found then return false; end if;
  all_ids:=order_summary_jobs.part_sources(job_id,seq);
  select array_agg(x order by idx) into unresolved
  from unnest(all_ids) with ordinality as listed(x,idx)
  where not exists(select 1 from order_summary_jobs.source_checkpoints c where
    c.job=job_id and c.ordinal=seq and c.source_id=x and c.state='confirmed');
  if jsonb_typeof(outcomes) is distinct from 'array' or unresolved is null
    or jsonb_array_length(outcomes)<>cardinality(unresolved)
    or (select array_agg(item->>'id' order by n) from jsonb_array_elements(outcomes)
      with ordinality as each(item,n)) is distinct from unresolved
    or exists(select 1 from jsonb_array_elements(outcomes) as x
      where coalesce(x->>'status','') not in ('confirmed','review','failed')
        or (x->>'status'='confirmed' and (coalesce(jsonb_typeof(x->'result'),'')<>'object'
          or x->'result'->>'version' is distinct from 'order-summary.v1'
          or jsonb_typeof(x->'result'->'rows') is distinct from 'array'
          or case when jsonb_typeof(x->'result'->'sources')='array'
             then jsonb_array_length(x->'result'->'sources')<>1
             else true end
          or x->'result'->'sources'->0->>'id' is distinct from x->>'id'
          or exists(select 1 from jsonb_array_elements(
            case when jsonb_typeof(x->'result'->'rows')='array' then x->'result'->'rows' else '[]'::jsonb end
          ) r where r->>'source_id' is distinct from x->>'id')))
        or (x->>'status'<>'confirmed' and x ? 'result'))
    then return false; end if;
  insert into order_summary_jobs.source_checkpoints as saved(job,ordinal,source_id,state,result)
    select job_id,seq,x->>'id',x->>'status',x->'result'
    from jsonb_array_elements(outcomes) x
    on conflict(job,ordinal,source_id) do update set state=excluded.state,result=excluded.result
    where saved.state<>'confirmed';

  if (select count(*) from order_summary_jobs.source_checkpoints c
      where c.job=job_id and c.ordinal=seq and c.state='confirmed')=cardinality(all_ids)
  then
    select jsonb_build_object(
      'version','order-summary.v1',
      'sources',jsonb_agg(c.result->'sources'->0 order by original.idx),
      'rows',coalesce((
        select jsonb_agg(entry.row order by positions.idx,entry.n)
        from unnest(all_ids) with ordinality as positions(id,idx)
        join order_summary_jobs.source_checkpoints sibling on
          sibling.job=job_id and sibling.ordinal=seq and sibling.source_id=positions.id
        cross join lateral jsonb_array_elements(sibling.result->'rows') with ordinality as entry(row,n)
      ),'[]'::jsonb)
    ) into combined
    from unnest(all_ids) with ordinality as original(id,idx)
    join order_summary_jobs.source_checkpoints c on
      c.job=job_id and c.ordinal=seq and c.source_id=original.id;
    if octet_length(combined::text)>1950000 then
      raise check_violation using message='source checkpoint aggregate exceeds result limit';
    end if;
    if not public.order_summary_job_finish_v1(job_id,seq,lease_id,combined) then
      raise check_violation using message='source checkpoint lease expired before commit';
    end if;
    -- Accepted snapshots now live in the ordinary complete part only.
    delete from order_summary_jobs.source_checkpoints c where c.job=job_id and c.ordinal=seq;
    return true;
  end if;

  if not public.order_summary_job_finish_v1(job_id,seq,lease_id,null) then
    raise check_violation using message='source checkpoint lease expired before review';
  end if;
  return true;
end $$;

-- Same authenticated owner/team semantics and existing one-retry limit.
-- Older clients ignore source_states and already withhold rows until complete.
create function public.order_summary_job_user_sources_v1(
  actor uuid, operation text, job_id uuid default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  original jsonb;
  jid uuid;
  sources jsonb;
  count_partial int;
begin
  if operation not in ('status','latest','retry') or operation is null
    then return jsonb_build_object('error','input'); end if;
  original:=public.order_summary_job_user_v1(actor,operation,job_id);
  if not (original ? 'id') then return original; end if;
  jid:=(original->>'id')::uuid;
  select jsonb_agg(jsonb_build_object('id',listed.id,'state',
      case when p.state='complete' then 'confirmed'
        when c.state is not null then c.state
        when p.state='needs_review' then 'review' else 'pending' end)
      order by p.ordinal,listed.idx),
    count(*) filter(where p.state<>'complete' and c.state='confirmed')::int
  into sources,count_partial
  from order_summary_jobs.parts p
    cross join lateral unnest(order_summary_jobs.part_sources(jid,p.ordinal))
      with ordinality as listed(id,idx)
    left join order_summary_jobs.source_checkpoints c
      on c.job=jid and c.ordinal=p.ordinal and c.source_id=listed.id
  where p.job=jid;
  return original || jsonb_build_object('completed',(original->>'completed')::int+count_partial,'source_states',sources);
end $$;

revoke all on function public.order_summary_job_claim_sources_v1(),
  public.order_summary_job_finish_sources_v1(uuid,int,uuid,jsonb),
  public.order_summary_job_user_sources_v1(uuid,text,uuid)
  from public, anon, authenticated;
grant execute on function public.order_summary_job_claim_sources_v1(),
  public.order_summary_job_finish_sources_v1(uuid,int,uuid,jsonb),
  public.order_summary_job_user_sources_v1(uuid,text,uuid)
  to service_role;
commit;
