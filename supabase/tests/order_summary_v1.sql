-- 격리한 로컬 DB에서만 실행한다. 합성 데이터와 세션은 마지막에 롤백한다.
begin;
set local plpgsql.check_asserts = on;
insert into auth.users(id) values ('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
set local role service_role;
do $$
declare
  a uuid := '11111111-1111-4111-8111-111111111111';
  b uuid := '22222222-2222-4222-8222-222222222222';
  req uuid := '33333333-3333-4333-8333-333333333333';
begin
  assert order_summary_private.claim_v1(a, req, repeat('a',64));
  assert not order_summary_private.claim_v1(a, req, repeat('a',64));
  begin
    perform order_summary_private.claim_v1(a, req, repeat('b',64));
    raise exception 'duplicate accepted';
  exception when raise_exception then
    if sqlerrm <> 'request_payload_conflict' then raise; end if;
  end;
  assert not order_summary_private.finish_v1(b, req, null, 'input');
  assert order_summary_private.claim_v1(b, req, repeat('a',64));
  assert order_summary_private.finish_v1(b, req, null, 'timeout');
  begin
    perform order_summary_private.finish_v1(a, req, '{"rows":[]}', null);
    raise exception 'invalid result accepted';
  exception when check_violation then null;
  end;
  assert order_summary_private.finish_v1(a, req,
    '{"version":"order-summary.v1","rows":[],"sources":[{"id":"s1","notes":["합성 검토"]}]}',null);
  assert not order_summary_private.finish_v1(a, req, null,'timeout');
end;
$$;
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $$
begin
  assert (select count(request_id)=1 and min(status)='completed' from public.order_summary_jobs_v1);
  assert not has_table_privilege(current_user,'public.order_summary_jobs_v1','INSERT');
  assert not has_table_privilege(current_user,'public.order_summary_jobs_v1','UPDATE');
  assert not has_table_privilege(current_user,'public.order_summary_jobs_v1','DELETE');
  assert not has_schema_privilege(current_user,'order_summary_private','USAGE');
  begin
    update public.order_summary_jobs_v1 set status='processing';
    raise exception 'client update accepted';
  exception when insufficient_privilege then null;
  end;
end;
$$;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
do $$begin
  assert (select count(request_id)=1 and min(status)='failed' and min(failure_code)='timeout'
            from public.order_summary_jobs_v1);
end;$$;
set local role anon;
do $$begin
  begin
    perform status from public.order_summary_jobs_v1;
    raise exception 'anonymous read accepted';
  exception when insufficient_privilege then null;
  end;
end;$$;
reset role;
update public.order_summary_jobs_v1 set expires_at=now()-interval '1 minute'
  where owner_id='11111111-1111-4111-8111-111111111111';
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $$begin assert (select count(request_id)=0 from public.order_summary_jobs_v1); end;$$;
set local role service_role;
select order_summary_private.expire_v1();
reset role;
do $$begin assert not exists(select from public.order_summary_jobs_v1 where owner_id='11111111-1111-4111-8111-111111111111'); end;$$;
rollback;
