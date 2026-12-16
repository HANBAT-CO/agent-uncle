begin;
create schema order_summary_jobs;
revoke all on schema order_summary_jobs from public, anon, authenticated;

create table order_summary_jobs.jobs (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references auth.users(id) on delete cascade,
  scope text not null,
  client_key uuid not null,
  digest text not null,
  source_ids text[] not null check (cardinality(source_ids) between 1 and 20),
  created_at timestamptz not null default statement_timestamp(),
  expires_at timestamptz not null default statement_timestamp() + interval '1 hour',
  unique (owner, scope, client_key)
);
create index on order_summary_jobs.jobs (owner, scope, created_at desc);
create index on order_summary_jobs.jobs (expires_at);
create table order_summary_jobs.parts (
  job uuid not null references order_summary_jobs.jobs(id) on delete cascade,
  ordinal int not null check (ordinal between 1 and 5),
  file_count int not null check (file_count between 1 and 4),
  packet jsonb,
  result jsonb,
  state text not null default 'queued' check (state in ('queued','running','complete','needs_review')),
  attempts int not null default 0 check (attempts between 0 and 2),
  lease uuid,
  lease_until timestamptz,
  primary key (job, ordinal),
  check ((state = 'running') = (lease is not null and lease_until is not null)),
  check ((state = 'complete') = (result is not null)),
  check ((state = 'complete') = (packet is null))
);
create index on order_summary_jobs.parts (state, lease_until);
alter table order_summary_jobs.jobs enable row level security;
alter table order_summary_jobs.parts enable row level security;
revoke all on all tables in schema order_summary_jobs from public, anon, authenticated, service_role;

-- Authoritative team scope; personal work is separate from every team.
create function order_summary_jobs.scope_for(actor uuid) returns text
language sql stable set search_path = '' as $$
  select coalesce('team:' || saip_private.team_active_team_id(actor), 'personal')
$$;

-- Results are never returned until all input photo groups have validated.
create function order_summary_jobs.snapshot(jid uuid) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'id', j.id, 'source_ids', j.source_ids, 'total', cardinality(j.source_ids),
    'completed', coalesce(sum(p.file_count) filter (where p.state = 'complete'), 0),
    'state', case when bool_and(p.state = 'complete') then 'complete'
                  when bool_or(p.state = 'running') then 'running'
                  when bool_or(p.state = 'queued') then 'queued'
                  else 'needs_review' end,
    'retryable', not bool_or(p.state = 'needs_review' and p.attempts >= 2)
      and bool_or(p.state = 'needs_review')
  ) || case when bool_and(p.state = 'complete')
       then jsonb_build_object('parts', jsonb_agg(p.result order by p.ordinal)) else '{}'::jsonb end
  from order_summary_jobs.jobs j join order_summary_jobs.parts p on p.job = j.id
  where j.id = jid group by j.id
$$;

-- Only service_role can call this public wrapper. The user id is verified at
-- the dedicated Edge boundary, never taken from client body or metadata.
create function public.order_summary_job_user_v1(
  actor uuid, operation text, job_id uuid default null, client_key uuid default null,
  payload_digest text default null, groups jsonb default null, sources text[] default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  current_scope text := order_summary_jobs.scope_for(actor);
  found_job order_summary_jobs.jobs%rowtype;
begin
  if actor is null or not exists (select 1 from auth.users where id = actor) then
    return jsonb_build_object('error','auth');
  end if;
  -- Same-user starts/retries serialize, including two client devices.
  perform pg_advisory_xact_lock(hashtextextended('order-summary-user:' || actor::text,0));
  if operation = 'start' then
    select * into found_job from order_summary_jobs.jobs j
    where j.owner = actor and j.scope = current_scope and j.client_key = order_summary_job_user_v1.client_key;
    if found then
      if found_job.digest is distinct from payload_digest then return jsonb_build_object('error','conflict'); end if;
      if found_job.expires_at <= statement_timestamp() then return jsonb_build_object('error','not_found'); end if;
      return order_summary_jobs.snapshot(found_job.id);
    end if;
    if jsonb_typeof(groups) is distinct from 'array'
        or jsonb_array_length(groups) not between 1 and 5
        or coalesce(cardinality(sources),0) not between 1 and 20
        or client_key is null or payload_digest !~ '^[0-9a-f]{64}$'
    then return jsonb_build_object('error','input'); end if;
    if exists (select 1 from order_summary_jobs.jobs j join order_summary_jobs.parts p on p.job=j.id
        where j.owner=actor and j.expires_at>statement_timestamp() and p.state in ('queued','running'))
      or (select count(*) from order_summary_jobs.jobs j where j.owner=actor
        and j.created_at>statement_timestamp()-interval '1 hour') >= 5
    then return jsonb_build_object('error','busy'); end if;
    insert into order_summary_jobs.jobs(owner,scope,client_key,digest,source_ids)
      values(actor,current_scope,client_key,payload_digest,sources) returning * into found_job;
    insert into order_summary_jobs.parts(job,ordinal,file_count,packet)
      select found_job.id, elem.ordinal::int, jsonb_array_length(elem.part), elem.part
      from jsonb_array_elements(groups) with ordinality as elem(part,ordinal);
    return order_summary_jobs.snapshot(found_job.id);
  end if;

  if operation not in ('latest','status','retry') or
      (operation <> 'latest' and job_id is null) then return jsonb_build_object('error','input'); end if;
  select * into found_job from order_summary_jobs.jobs j
  where j.owner = actor and j.scope = current_scope and j.expires_at > statement_timestamp()
    and (operation = 'latest' or j.id = job_id)
  order by j.created_at desc, j.id desc limit 1 for update;
  if not found then return jsonb_build_object('error','not_found'); end if;
  if operation = 'retry' then
    -- Explicit user action only. Never silently replay an unknown provider acknowledgement.
    if not exists (select 1 from order_summary_jobs.parts p where p.job=found_job.id and p.state in ('queued','running'))
      and not exists (select 1 from order_summary_jobs.parts p where p.job=found_job.id and p.state='needs_review' and p.attempts>=2)
    then
      update order_summary_jobs.parts p set state='queued'
        where p.job=found_job.id and p.state='needs_review' and p.attempts<2;
    end if;
  end if;
  return order_summary_jobs.snapshot(found_job.id);
end $$;

create function public.order_summary_job_claim_v1() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  selected record;
  p order_summary_jobs.parts%rowtype;
  minute_bucket timestamptz := date_trunc('minute', statement_timestamp());
  day_bucket date := (statement_timestamp() at time zone 'UTC')::date;
begin
  -- Clock-driven bounded worker pool, independent of app polling.
  perform pg_advisory_xact_lock(hashtextextended('order-summary-cluster-claim-v1',0));
  delete from order_summary_jobs.jobs where expires_at <= statement_timestamp();
  update order_summary_jobs.parts set state='needs_review', lease=null, lease_until=null
    where state='running' and lease_until <= statement_timestamp();
  if (select count(*) from order_summary_jobs.parts where state='running') >= 2 then return null; end if;
  select q.job, q.ordinal, j.owner into selected
    from order_summary_jobs.parts q join order_summary_jobs.jobs j on j.id=q.job
    left join order_summary_limits.usage_v1 u on u.owner_id=j.owner
    where q.state='queued' and j.scope=order_summary_jobs.scope_for(j.owner)
      and (u.owner_id is null or ((u.minute_start<minute_bucket or u.minute_count<5)
          and (u.day_start<day_bucket or u.day_count<50)))
    order by j.created_at, q.ordinal limit 1 for update of q skip locked;
  if not found then return null; end if;
  -- Both legacy and async consume the same user quota.
  insert into order_summary_limits.usage_v1 as u
    (owner_id, minute_start, minute_count, day_start, day_count)
    values (selected.owner,minute_bucket,1,day_bucket,1)
    on conflict (owner_id) do update set
      minute_count=case when u.minute_start>=minute_bucket then u.minute_count+1 else 1 end,
      minute_start=greatest(u.minute_start,minute_bucket),
      day_count=case when u.day_start>=day_bucket then u.day_count+1 else 1 end,
      day_start=greatest(u.day_start,day_bucket)
    where (u.minute_start<minute_bucket or u.minute_count<5) and (u.day_start<day_bucket or u.day_count<50);
  if not found then return null; end if;
  update order_summary_jobs.parts q set state='running',attempts=attempts+1,
    lease=gen_random_uuid(),lease_until=statement_timestamp()+interval '140 seconds'
    where q.job=selected.job and q.ordinal=selected.ordinal returning * into p;
  return jsonb_build_object('job',p.job,'ordinal',p.ordinal,'lease',p.lease,'packet',p.packet);
end $$;

create function public.order_summary_job_finish_v1(
  job_id uuid, seq int, lease_id uuid, output jsonb default null
) returns boolean language plpgsql security definer set search_path = '' as $$
begin
  update order_summary_jobs.parts p set
    state=case when output is null then 'needs_review' else 'complete' end,
    result=output,packet=case when output is null then p.packet else null end,
    lease=null,lease_until=null
    from order_summary_jobs.jobs j
    where p.job=job_id and p.ordinal=seq and p.lease=lease_id
      and p.state='running' and p.lease_until>statement_timestamp()
      and j.id=p.job and j.expires_at>statement_timestamp()
      and j.scope=order_summary_jobs.scope_for(j.owner);
  return found;
end $$;
revoke all on function public.order_summary_job_user_v1(uuid,text,uuid,uuid,text,jsonb,text[]),
  public.order_summary_job_claim_v1(), public.order_summary_job_finish_v1(uuid,int,uuid,jsonb)
  from public, anon, authenticated;
grant execute on function public.order_summary_job_user_v1(uuid,text,uuid,uuid,text,jsonb,text[]),
  public.order_summary_job_claim_v1(), public.order_summary_job_finish_v1(uuid,int,uuid,jsonb)
  to service_role;
commit;
