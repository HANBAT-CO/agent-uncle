#!/bin/sh
# Isolated PostgreSQL integration, no Docker, Supabase project, or network.
set -eu
cd "$(git rev-parse --show-toplevel)"
bin="${POSTGRES_BIN:-$(pg_config --bindir)}"
tmp=$(mktemp -d)
trap '"$bin/pg_ctl" -D "$tmp/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT HUP INT TERM
"$bin/initdb" -A trust -D "$tmp/db" -U fixture >/dev/null
"$bin/pg_ctl" -D "$tmp/db" -o "-k $tmp -c listen_addresses='' -p 55492" -w start >/dev/null
p() { "$bin/psql" -X -q -v ON_ERROR_STOP=1 -h "$tmp" -p 55492 -U fixture -d postgres "$@"; }
p <<'SQL'
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create table auth.users(id uuid primary key);
insert into auth.users values ('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
create function auth.uid() returns uuid language sql as $$ select null::uuid $$;
create schema saip_private;
create table saip_private.fixture_members(actor uuid primary key,team text);
create function saip_private.team_active_team_id(user_id uuid) returns text language sql stable as $$
  select team from saip_private.fixture_members where actor=user_id
$$;
insert into saip_private.fixture_members values
('11111111-1111-4111-8111-111111111111','synthetic-team'),('22222222-2222-4222-8222-222222222222','synthetic-team');
SQL
p -f supabase/migrations/20261203211203_order_summary_request_limit.sql
p -f supabase/migrations/20261216154133_order_summary_durable_jobs.sql
p -f supabase/tests/order_summary_jobs_fixture.sql
p -f supabase/migrations/20261217013000_order_summary_staged_intake.sql
p -f supabase/tests/order_summary_staged_fixture.sql
# Model-free large intake with the hosted authenticator's 8-second limits.
# High-entropy synthetic data avoids a misleading repeated-string TOAST result.
p <<'SQL'
begin;
create temporary table intake_fixture as
select jsonb_agg(jsonb_build_array(jsonb_build_object(
  'id', 'p'||i, 'mime', 'image/jpeg', 'data', encoded
)) order by i) as groups
from (
  select i, left(string_agg(md5(i::text || ':' || byte::text), '' order by byte), 3990000) encoded
  from generate_series(1,3) i cross join generate_series(1,124688) byte
  group by i
) q;
grant select on intake_fixture to service_role;
set local role service_role;
set local statement_timeout='8s';
set local lock_timeout='8s';
do $$
declare
  first jsonb;
  replay jsonb;
  group_payload jsonb := (select groups from intake_fixture);
  owner uuid := '11111111-1111-4111-8111-111111111111';
  caller_key uuid := '55555555-5555-4555-8555-555555555555';
begin
  if octet_length(group_payload::text) < 11970000 then raise exception 'insufficient fixture size'; end if;
  first := public.order_summary_job_user_v1(
    owner,'start',null,caller_key,repeat('b',64),group_payload,ARRAY['p1','p2','p3']);
  replay := public.order_summary_job_user_v1(
    owner,'start',null,caller_key,repeat('b',64),group_payload,ARRAY['p1','p2','p3']);
  if first is null or first->>'state' is distinct from 'queued'
    or first->>'total' is distinct from '3'
    or replay is distinct from first then raise exception 'large RPC or idempotent retry failed'; end if;
end $$;
rollback;
SQL
p -f supabase/migrations/20261217023500_order_summary_source_checkpoints.sql
p -f supabase/tests/order_summary_source_checkpoints_fixture.sql
p -f supabase/migrations/20261217032000_order_summary_daily_quota_status.sql
p -f supabase/tests/order_summary_daily_quota_fixture.sql
p -f supabase/migrations/20261217032300_order_summary_scoped_daily_allowance.sql
p -f supabase/tests/order_summary_scoped_daily_allowance_fixture.sql
# Two independent upload sessions racing the same key must publish one job.
stage_user='11111111-1111-4111-8111-111111111111'
stage_key='88888888-8888-4888-8888-888888888888'
stage_query="select public.order_summary_job_begin_upload_v1(
  '$stage_user','$stage_key',repeat('a',64),ARRAY['p1'],ARRAY[4],ARRAY[1])->>'upload_id'"
p -At -c "$stage_query" >"$tmp/staged-a" &
first=$!
p -At -c "$stage_query" >"$tmp/staged-b" &
second=$!
wait "$first"
wait "$second"
cmp "$tmp/staged-a" "$tmp/staged-b"
upload="$(cat "$tmp/staged-a")"
test -n "$upload"
p -At -c "select public.order_summary_job_put_chunk_v1('$stage_user','$upload',1,1,'[{}]')->>'saved'" | grep -qx true
pub_query="select public.order_summary_job_publish_upload_v1('$stage_user','$upload')->>'id'"
p -At -c "$pub_query" >"$tmp/staged-pub-a" &
first=$!
p -At -c "$pub_query" >"$tmp/staged-pub-b" &
second=$!
wait "$first"
wait "$second"
cmp "$tmp/staged-pub-a" "$tmp/staged-pub-b"
test -s "$tmp/staged-pub-a"
test "$(p -At -c "select count(*) from order_summary_jobs.jobs where client_key='$stage_key'")" = 1
p -q -c "delete from order_summary_jobs.jobs where client_key='$stage_key'"
# Verify independent database sessions contend on the same durable queue.
p -At -c "select public.order_summary_job_user_v1(
  '22222222-2222-4222-8222-222222222222','start',null,
  '55555555-5555-4555-8555-555555555555',repeat('b',64),
  '[[\"a\"],[\"b\"],[\"c\"]]'::jsonb,ARRAY['a','b','c'])" >/dev/null

p -At -c "select public.order_summary_job_claim_v1()->>'ordinal'" >"$tmp/claim-a" &
first=$!
p -At -c "select public.order_summary_job_claim_v1()->>'ordinal'" >"$tmp/claim-b" &
second=$!
wait "$first"
wait "$second"
test "$(cat "$tmp/claim-a" "$tmp/claim-b" | sort | tr -d '\n')" = 12
test -z "$(p -At -c "select public.order_summary_job_claim_v1()->>'ordinal'")"
printf 'Durable SQL and independent session claim checks passed\n'
