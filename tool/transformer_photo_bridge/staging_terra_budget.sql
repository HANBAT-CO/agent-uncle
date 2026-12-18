-- Apply only to a separately authorized staging project. Never db push this
-- by way of the production app's migrations.
begin;
create schema if not exists transformer_review_internal;
revoke all on schema transformer_review_internal from public, anon, authenticated;
grant usage on schema transformer_review_internal to service_role;
create table if not exists transformer_review_internal.terra_spend (
  run uuid not null,
  nonce uuid not null,
  slot smallint not null check (slot in (1, 2)),
  primary key (run, slot),
  unique (run, nonce)
);
alter table transformer_review_internal.terra_spend enable row level security;
revoke all on transformer_review_internal.terra_spend from public, anon, authenticated;
grant select, insert on transformer_review_internal.terra_spend to service_role;

create or replace function public.terra_review_consume_v1(p_run uuid, p_nonce uuid)
returns boolean
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if p_run is null or p_nonce is null then
    return false;
  end if;
  for slot_index in 1..2 loop
    insert into transformer_review_internal.terra_spend (run, nonce, slot)
    values (p_run, p_nonce, slot_index)
    on conflict do nothing;
    if found then
      return true;
    end if;
  end loop;
  return false;
end;
$$;
revoke execute on function public.terra_review_consume_v1(uuid, uuid) from public, anon, authenticated;
grant execute on function public.terra_review_consume_v1(uuid, uuid) to service_role;
commit;
