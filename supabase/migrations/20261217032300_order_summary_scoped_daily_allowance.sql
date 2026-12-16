begin;
-- Private, admin-configured override. The migration grants NO account an increase.
create table order_summary_limits.daily_override_v1 (
  owner_id uuid not null references auth.users(id) on delete cascade,
  utc_day date not null,
  cap integer not null check (cap=100),
  expires_at timestamptz not null,
  primary key(owner_id,utc_day),
  check (expires_at > (utc_day::timestamp at time zone 'UTC')
     and expires_at <= ((utc_day+1)::timestamp at time zone 'UTC'))
);
alter table order_summary_limits.daily_override_v1 enable row level security;
revoke all on order_summary_limits.daily_override_v1 from public, anon, authenticated, service_role;

create function order_summary_limits.daily_cap_v1(actor uuid, day_bucket date) returns integer
language sql stable security definer set search_path='' as $$
  select coalesce((select o.cap from order_summary_limits.daily_override_v1 o
      where o.owner_id=actor and o.utc_day=day_bucket
       and o.utc_day=(statement_timestamp() at time zone 'UTC')::date
       and o.expires_at>statement_timestamp()),50)
$$;
revoke all on function order_summary_limits.daily_cap_v1(uuid,date)
  from public, anon, authenticated, service_role;

create or replace function order_summary_limits.take_slot_v1() returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  minute_bucket timestamptz := date_trunc('minute', statement_timestamp());
  day_bucket date := (statement_timestamp() at time zone 'UTC')::date;
begin
  if actor is null then return false; end if;
  insert into order_summary_limits.usage_v1 as u
    (owner_id, minute_start, minute_count, day_start, day_count)
    values (actor, minute_bucket, 1, day_bucket, 1)
    on conflict (owner_id) do update set
      minute_count = case when u.minute_start >= minute_bucket then u.minute_count + 1 else 1 end,
      minute_start = greatest(u.minute_start, minute_bucket),
      day_count = case when u.day_start >= day_bucket then u.day_count + 1 else 1 end,
      day_start = greatest(u.day_start, day_bucket)
    where (u.minute_start < minute_bucket or u.minute_count < 5)
      and (u.day_start < day_bucket or u.day_count < order_summary_limits.daily_cap_v1(actor,day_bucket));
  return found;
end;
$$;

create or replace function public.order_summary_job_claim_v1() returns jsonb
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
          and (u.day_start<day_bucket or u.day_count<order_summary_limits.daily_cap_v1(j.owner,day_bucket))))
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
    where (u.minute_start<minute_bucket or u.minute_count<5) and (u.day_start<day_bucket or u.day_count<order_summary_limits.daily_cap_v1(selected.owner,day_bucket));
  if not found then return null; end if;
  update order_summary_jobs.parts q set state='running',attempts=attempts+1,
    lease=gen_random_uuid(),lease_until=statement_timestamp()+interval '140 seconds'
    where q.job=selected.job and q.ordinal=selected.ordinal returning * into p;
  return jsonb_build_object('job',p.job,'ordinal',p.ordinal,'lease',p.lease,'packet',p.packet);
end $$;


create or replace function public.order_summary_job_user_sources_v1(
  actor uuid, operation text, job_id uuid default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  original jsonb;
  jid uuid;
  sources jsonb;
  count_partial int;
  utc_day date := (statement_timestamp() at time zone 'UTC')::date;
  daily_full boolean;
  active_lease boolean;
  expiry timestamptz;
  next_utc_day timestamptz := ((utc_day+1)::timestamp at time zone 'UTC');
begin
  if operation not in ('status','latest','retry') or operation is null
    then return jsonb_build_object('error','input'); end if;
  -- Read the shared account limit, not another tenant's job or raw data.
  select exists(select 1 from order_summary_limits.usage_v1 u
    where u.owner_id=actor and u.day_start>=utc_day and u.day_count>=order_summary_limits.daily_cap_v1(actor,utc_day))
    into daily_full;
  -- A known daily block does not requeue or overwrite an existing part.
  original:=public.order_summary_job_user_v1(actor,
    case when operation='retry' and daily_full then 'status' else operation end,
    job_id);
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
  original:=original || jsonb_build_object(
    'completed',(original->>'completed')::int+count_partial,'source_states',sources);
  if daily_full and original->>'state'<>'complete' then
    select exists(select 1 from order_summary_jobs.parts p where p.job=jid
      and p.state='running' and p.lease_until>statement_timestamp()) into active_lease;
    if not active_lease then
      select j.expires_at into expiry from order_summary_jobs.jobs j where j.id=jid;
      -- Return a terminal, non-final view WITHOUT changing queued parts,
      -- existing checkpoints, leases, or the ordinary retention window.
      return original || jsonb_build_object('state','needs_review','retryable',false,
        'block_reason','daily_quota','can_resume_after_reset',expiry>next_utc_day);
    end if;
  end if;
  return original;
end $$;


commit;
