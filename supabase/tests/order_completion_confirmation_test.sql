begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();

-- 새 확인 시각이 도입되기 전에 정상 완료된 주문은 재저장해도 완료를 유지한다.
create temp table legacy_completion(request jsonb);
insert into legacy_completion values ('{"requestType":"wholesaler","status":"completed","quantity":2,"cancelled":0,"acquired":2,"acquiredCancelled":0,"delivered":2,"received":2,"held":0,"openIssues":0,"needsReply":false,"proposalId":""}');
select is(
  (select saip_private.finish(request)->>'status' from legacy_completion),
  'completed',
  '기존 완료 주문은 양쪽 확인 timestamp가 없어도 완료 상태를 유지한다'
);
select is(
  (select saip_private.finish(request || '{"openIssues":1}'::jsonb)->>'status' from legacy_completion),
  'accepted',
  '기존 완료 주문에 문제가 생기면 진행 중 상태로 돌아간다'
);
select is(
  (select saip_private.finish(
    saip_private.finish(request || '{"openIssues":1}'::jsonb) || '{"openIssues":0}'::jsonb
  )->>'status' from legacy_completion),
  'accepted',
  '다시 열린 주문은 문제 해결만으로 자동 완료되지 않고 양쪽 확인을 다시 받는다'
);

insert into auth.users(id, email) values
  ('91111111-1111-4111-8111-111111111111', 'confirm-retailer@example.test'),
  ('92222222-2222-4222-8222-222222222222', 'confirm-uncle@example.test');

insert into public.saip_records(collection, id, data, readers) values
  ('accounts', '91111111-1111-4111-8111-111111111111', '{"role":"retailer","complete":true,"name":"소매 확인","bankName":"테스트은행","bankAccount":"111122223333","bankHolder":"소매 확인"}', array['91111111-1111-4111-8111-111111111111']::uuid[]),
  ('accounts', '92222222-2222-4222-8222-222222222222', '{"role":"uncle","complete":true,"name":"삼촌 확인","bankName":"테스트은행","bankAccount":"444455556666","bankHolder":"삼촌 확인"}', array['92222222-2222-4222-8222-222222222222']::uuid[]),
  ('connections', 'confirm-conn', '{"from":"91111111-1111-4111-8111-111111111111","to":"92222222-2222-4222-8222-222222222222","status":"accepted"}', array['91111111-1111-4111-8111-111111111111','92222222-2222-4222-8222-222222222222']::uuid[]),
  ('requests', 'confirm-handshake', '{"retailerId":"91111111-1111-4111-8111-111111111111","uncleId":"92222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesalers":[{"wholesaler":"남평화","location":"1층","paymentMode":"review"}],"status":"accepted","quantity":1,"cancelled":0,"acquired":0,"acquiredCancelled":0,"delivered":0,"received":0,"held":0,"openIssues":0,"needsReply":false,"proposalId":"","version":0,"product":"니트","option":"블랙","address":"서울","addressDetail":"101호"}', array['91111111-1111-4111-8111-111111111111','92222222-2222-4222-8222-222222222222']::uuid[]),
  ('requests', 'confirm-reset', '{"retailerId":"91111111-1111-4111-8111-111111111111","uncleId":"92222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesalers":[{"wholesaler":"남평화","location":"1층","paymentMode":"review"},{"wholesaler":"청평화","location":"2층","paymentMode":"review"}],"status":"accepted","quantity":2,"cancelled":0,"acquired":0,"acquiredCancelled":0,"delivered":0,"received":0,"held":0,"openIssues":0,"needsReply":false,"proposalId":"","version":0,"product":"팬츠","option":"베이지","address":"서울","addressDetail":"102호"}', array['91111111-1111-4111-8111-111111111111','92222222-2222-4222-8222-222222222222']::uuid[]),
  ('requests', 'confirm-invoice-block', '{"retailerId":"91111111-1111-4111-8111-111111111111","uncleId":"92222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesaler":"디자이너클럽","status":"accepted","quantity":1,"cancelled":0,"acquired":0,"acquiredCancelled":0,"delivered":0,"received":0,"held":0,"openIssues":0,"needsReply":false,"proposalId":"","version":0,"product":"셔츠","option":"화이트","address":"서울","addressDetail":"103호"}', array['91111111-1111-4111-8111-111111111111','92222222-2222-4222-8222-222222222222']::uuid[]);

create temp table confirmation_ids(key text primary key, value text);
grant all on confirmation_ids to authenticated;

create function pg_temp.login(uid text) returns void
language sql
as $$
  select set_config('request.jwt.claim.sub', uid, true)
$$;

set local role authenticated;
select pg_temp.login('91111111-1111-4111-8111-111111111111');

select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderReceipt','{"requestId":"confirm-handshake","version":0}','confirm-handshake-receipt')$$,
  '소매업자 첫 확인은 수령 완료 timestamp만 남긴다'
);
select is(
  (select data->>'status' from public.saip_records where collection='requests' and id='confirm-handshake'),
  'accepted',
  '한쪽만 확인한 위치 주문은 accepted 상태를 유지한다'
);
select isnt(
  (select coalesce(data->>'receiptConfirmedAt','') from public.saip_records where collection='requests' and id='confirm-handshake'),
  '',
  'retailer first confirmation writes receiptConfirmedAt'
);
select is(
  (select count(*)::text from public.saip_records where collection='deliveries' and data->>'requestId'='confirm-handshake'),
  '0',
  '첫 확인만으로는 전달 기록이 생기지 않는다'
);
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderReceipt','{"requestId":"confirm-handshake","version":0}','confirm-handshake-receipt')$$,
  '같은 소매업자 확인 작업 재시도는 중복 없이 성공한다'
);

select pg_temp.login('92222222-2222-4222-8222-222222222222');
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderPurchase','{"requestId":"confirm-handshake","version":1}','confirm-handshake-purchase')$$,
  '상대 확인 뒤 삼촌이 사입 완료를 확인하면 최종 완료된다'
);
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderPurchase','{"requestId":"confirm-handshake","version":1}','confirm-handshake-purchase')$$,
  '같은 삼촌 확인 작업 재시도는 중복 없이 성공한다'
);
select is(
  (select data->>'status' from public.saip_records where collection='requests' and id='confirm-handshake'),
  'completed',
  '양쪽 확인 뒤 요청이 완료된다'
);
select isnt(
  (select coalesce(data->>'purchaseCompletedAt','') from public.saip_records where collection='requests' and id='confirm-handshake'),
  '',
  '삼촌 최종 확인 후 purchaseCompletedAt을 보존한다'
);
select is(
  (select count(*)::text from public.saip_records where collection='receipts' and data->>'requestId'='confirm-handshake'),
  '1',
  '최종 완료 시 수령 기록을 한 번만 만든다'
);
select is(
  (select data->>'actorId' from public.saip_records where collection='receipts' and data->>'requestId'='confirm-handshake' limit 1),
  '91111111-1111-4111-8111-111111111111',
  '최종 수령 기록의 actorId는 소매업자다'
);

select pg_temp.login('91111111-1111-4111-8111-111111111111');
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderReceipt','{"requestId":"confirm-reset","version":0}','confirm-reset-receipt')$$,
  '변경 전 첫 수령 확인을 기록한다'
);
select lives_ok(
  $$select public.saip_command('propose','{"id":"confirm-reset","kind":"cancel","version":1,"values":{"wholesalerIndexes":[0],"reason":"한 곳만 취소"}}','confirm-reset-proposal')$$,
  'material proposal change after confirmation still succeeds'
);
select is(
  (select coalesce(data->>'receiptConfirmedAt','') from public.saip_records where collection='requests' and id='confirm-reset'),
  '',
  'material request change clears stale receipt confirmation'
);

select pg_temp.login('92222222-2222-4222-8222-222222222222');
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderPurchase','{"requestId":"confirm-invoice-block","version":0}','confirm-invoice-block-purchase')$$,
  '청구 우회 테스트용 삼촌 확인은 허용한다'
);
insert into confirmation_ids
select 'payment-id', public.saip_command(
  'wf.billing.recordFieldPayment',
  '{"requestId":"confirm-invoice-block","wholesaler":"디자이너클럽","fundingSource":"personal","settlementKind":"advance","actualPaidAmount":10000,"cashAllocatedAmount":10000,"customerChargeAmount":10000,"directPaidAmount":0,"supplierFeeAmount":0}',
  'confirm-invoice-block-payment'
);
insert into confirmation_ids
select 'invoice-id', public.saip_command(
  'wf.billing.createInvoiceDraft',
  jsonb_build_object(
    'paymentIds', jsonb_build_array((select value from confirmation_ids where key='payment-id')),
    'paymentVersions', jsonb_build_object(
      (select value from confirmation_ids where key='payment-id'),
      (select (data->>'version')::integer from public.saip_records where collection='fieldPayments' and id=(select value from confirmation_ids where key='payment-id'))
    ),
    'deliveryFeeAmount', 3000,
    'label', '중간 저장 청구'
  ),
  'confirm-invoice-block-draft'
);
select throws_ok(
  $$select public.saip_command('wf.billing.sendInvoice',
    jsonb_build_object(
      'invoiceId', (select value from confirmation_ids where key='invoice-id'),
      'version', (select (data->>'version')::integer from public.saip_records where collection='invoices' and id=(select value from confirmation_ids where key='invoice-id'))
    ),
    'confirm-invoice-block-send'
  )$$,
  'P0001',
  '양쪽 완료 확인을 마친 위치형 주문만 청구서를 발행할 수 있어요.',
  '한쪽만 완료 확인한 활성 위치 주문은 sendInvoice 우회를 막는다'
);
select is(
  (select data->>'status' from public.saip_records where collection='invoices' and id=(select value from confirmation_ids where key='invoice-id')),
  'draft',
  '차단된 청구서는 draft 상태를 유지한다'
);

select * from finish();
rollback;
