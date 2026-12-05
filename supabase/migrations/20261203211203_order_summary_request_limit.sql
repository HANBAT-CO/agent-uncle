begin;
create schema order_summary_limits;
revoke all on schema order_summary_limits from public, anon, authenticated;
create table order_summary_limits.usage_v1 (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  minute_start timestamptz not null,
  minute_count integer not null,
  day_start date not null,
  day_count integer not null
);
alter table order_summary_limits.usage_v1 enable row level security;
revoke all on order_summary_limits.usage_v1 from public, anon, authenticated, service_role;

-- 사용자 제공 ID를 받지 않는다. 한 행 잠금으로 여러 Edge 워커의 요청을 함께 센다.
create function order_summary_limits.take_slot_v1() returns boolean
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
      and (u.day_start < day_bucket or u.day_count < 50);
  return found;
end;
$$;
create function public.order_summary_take_slot_v1() returns boolean
language sql security invoker set search_path = '' as $$
  select order_summary_limits.take_slot_v1()
$$;
revoke all on function order_summary_limits.take_slot_v1(), public.order_summary_take_slot_v1()
  from public, anon, authenticated;
grant usage on schema order_summary_limits to authenticated;
grant execute on function order_summary_limits.take_slot_v1(), public.order_summary_take_slot_v1()
  to authenticated;
commit;
