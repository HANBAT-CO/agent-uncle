-- 독립 로컬 DB에서만 실행한다. 두 합성 계정과 카운터는 롤백한다.
begin;
set local plpgsql.check_asserts = on;
insert into auth.users(id) values ('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $$begin
  for i in 1..5 loop assert public.order_summary_take_slot_v1(); end loop;
  assert not public.order_summary_take_slot_v1();
  assert not has_table_privilege(current_user,'order_summary_limits.usage_v1','UPDATE');
  assert not has_table_privilege(current_user,'order_summary_limits.usage_v1','SELECT');
end;$$;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
do $$begin assert public.order_summary_take_slot_v1(); end;$$;
reset role;
update order_summary_limits.usage_v1
  set minute_start=now()-interval '1 minute',day_count=49 where owner_id='11111111-1111-4111-8111-111111111111';
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $$begin assert public.order_summary_take_slot_v1();assert not public.order_summary_take_slot_v1(); end;$$;
reset role;
update order_summary_limits.usage_v1 set minute_start=now()-interval '1 day',day_start=day_start-1
 where owner_id='11111111-1111-4111-8111-111111111111';
set local role authenticated;
do $$begin assert public.order_summary_take_slot_v1(); end;$$;
set local role anon;
do $$begin
  begin perform public.order_summary_take_slot_v1();raise exception 'anonymous accepted';
  exception when insufficient_privilege then null; end;
end;$$;
rollback;
