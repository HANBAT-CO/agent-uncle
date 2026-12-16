begin;
-- No queue writes, quota increase, or retention changes.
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
    where u.owner_id=actor and u.day_start>=utc_day and u.day_count>=50)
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

revoke all on function public.order_summary_job_user_sources_v1(uuid,text,uuid)
  from public, anon, authenticated;
grant execute on function public.order_summary_job_user_sources_v1(uuid,text,uuid)
  to service_role;
commit;
