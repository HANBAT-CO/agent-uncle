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
