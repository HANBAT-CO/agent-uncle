-- 재시도 때 동일한 분석을 중복 실행하지 않고 최근 결과를 다시 열기 위한 초안.
-- 원본, 원본 파일명, 원문 전문, 모델 프롬프트는 보관하지 않는다.
begin;
create schema order_summary_private;
revoke all on schema order_summary_private from public, anon, authenticated;
grant usage on schema order_summary_private to service_role;

create table public.order_summary_jobs_v1 (
  owner_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  input_hash text not null check (input_hash ~ '^[a-f0-9]{64}$'),
  status text not null default 'processing',
  result jsonb,
  failure_code text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '1 day'),
  primary key (owner_id, request_id),
  check (
    (status = 'processing' and result is null and failure_code is null) or
    (status = 'completed' and result is not null and failure_code is null and
     jsonb_typeof(result) = 'object' and
     (result->>'version' = 'order-summary.v1') is true and
     (jsonb_typeof(result->'rows') = 'array') is true and
     (jsonb_typeof(result->'sources') = 'array') is true) or
    (status = 'failed' and result is null and failure_code is not null and
     failure_code in ('unavailable','invalid_result','timeout','input','workbook'))
  )
);
create index order_summary_expiry_v1 on public.order_summary_jobs_v1(expires_at);
alter table public.order_summary_jobs_v1 enable row level security;
revoke all on public.order_summary_jobs_v1 from public, anon, authenticated, service_role;
grant select (request_id, status, result, failure_code, created_at, expires_at)
  on public.order_summary_jobs_v1 to authenticated;
create policy summary_owner_read_v1 on public.order_summary_jobs_v1
  for select to authenticated using (owner_id = (select auth.uid()) and expires_at > now());

-- 서버가 인증한 사용자 ID와 서버가 계산한 본문 해시만 전달한다.
create function order_summary_private.claim_v1(actor uuid, req uuid, digest text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare old_hash text;
begin
  insert into public.order_summary_jobs_v1(owner_id, request_id, input_hash)
    values (actor, req, digest) on conflict (owner_id, request_id) do nothing;
  if found then return true; end if;
  select input_hash into strict old_hash from public.order_summary_jobs_v1
    where owner_id = actor and request_id = req;
  if old_hash is distinct from digest then raise exception 'request_payload_conflict'; end if;
  return false;
end;
$$;

create function order_summary_private.finish_v1(actor uuid, req uuid, output jsonb, failure text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  update public.order_summary_jobs_v1
     set status = case when failure is null then 'completed' else 'failed' end,
         result = output, failure_code = failure
   where owner_id = actor and request_id = req and status = 'processing' and expires_at > now();
  return found;
end;
$$;

create function order_summary_private.expire_v1() returns void
language sql security definer set search_path = '' as $$
  delete from public.order_summary_jobs_v1 where expires_at <= now();
$$;
revoke all on all functions in schema order_summary_private from public, anon, authenticated;
grant execute on all functions in schema order_summary_private to service_role;
commit;
