begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();

insert into auth.users(id, email) values
  ('81111111-1111-4111-8111-111111111111', 'flow-retailer@example.test'),
  ('82222222-2222-4222-8222-222222222222', 'flow-uncle@example.test'),
  ('83333333-3333-4333-8333-333333333333', 'flow-other-retailer@example.test'),
  ('84444444-4444-4444-8444-444444444444', 'flow-other-uncle@example.test');

insert into public.saip_records(collection, id, data, readers) values
  ('accounts', '81111111-1111-4111-8111-111111111111', '{"role":"retailer","complete":true,"name":"소매A","bankName":"테스트은행","bankAccount":"111122223333","bankHolder":"소매A"}', array['81111111-1111-4111-8111-111111111111']::uuid[]),
  ('accounts', '82222222-2222-4222-8222-222222222222', '{"role":"uncle","complete":true,"name":"삼촌A","bankName":"테스트은행","bankAccount":"444455556666","bankHolder":"삼촌A"}', array['82222222-2222-4222-8222-222222222222']::uuid[]),
  ('accounts', '83333333-3333-4333-8333-333333333333', '{"role":"retailer","complete":true,"name":"소매B","bankName":"테스트은행","bankAccount":"777788889999","bankHolder":"소매B"}', array['83333333-3333-4333-8333-333333333333']::uuid[]),
  ('accounts', '84444444-4444-4444-8444-444444444444', '{"role":"uncle","complete":true,"name":"삼촌B","bankName":"테스트은행","bankAccount":"123412341234","bankHolder":"삼촌B"}', array['84444444-4444-4444-8444-444444444444']::uuid[]),
  ('connections', 'flow-conn-a', '{"from":"81111111-1111-4111-8111-111111111111","to":"82222222-2222-4222-8222-222222222222","status":"accepted"}', array['81111111-1111-4111-8111-111111111111','82222222-2222-4222-8222-222222222222']::uuid[]),
  ('connections', 'flow-conn-b', '{"from":"83333333-3333-4333-8333-333333333333","to":"84444444-4444-4444-8444-444444444444","status":"accepted"}', array['83333333-3333-4333-8333-333333333333','84444444-4444-4444-8444-444444444444']::uuid[]),
  ('requests', 'receipt-ok', '{"retailerId":"81111111-1111-4111-8111-111111111111","uncleId":"82222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesaler":"남평화","status":"accepted","quantity":3,"cancelled":0,"acquired":3,"acquiredCancelled":0,"delivered":1,"received":0,"held":0,"openIssues":0,"needsReply":false,"proposalId":"","version":0,"product":"니트","option":"블랙","address":"서울","addressDetail":"101호"}', array['81111111-1111-4111-8111-111111111111','82222222-2222-4222-8222-222222222222']::uuid[]),
  ('requests', 'receipt-blocked', '{"retailerId":"81111111-1111-4111-8111-111111111111","uncleId":"82222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesaler":"남평화","status":"accepted","quantity":1,"cancelled":0,"acquired":1,"acquiredCancelled":0,"delivered":1,"received":0,"held":0,"openIssues":1,"needsReply":false,"proposalId":"","version":0,"product":"셔츠","option":"화이트","address":"서울","addressDetail":"102호"}', array['81111111-1111-4111-8111-111111111111','82222222-2222-4222-8222-222222222222']::uuid[]),
  ('requests', 'invoice-new', '{"retailerId":"81111111-1111-4111-8111-111111111111","uncleId":"82222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesalers":[{"wholesaler":"남평화"},{"wholesaler":"청평화"}],"status":"completed","quantity":2,"cancelled":0,"acquired":2,"acquiredCancelled":0,"delivered":2,"received":2,"held":0,"openIssues":0,"needsReply":false,"proposalId":"","version":0,"receivedAt":"2026-10-16T10:00:00+09:00","product":"원피스","option":"네이비","address":"서울","addressDetail":"201호"}', array['81111111-1111-4111-8111-111111111111','82222222-2222-4222-8222-222222222222']::uuid[]),
  ('requests', 'invoice-existing', '{"retailerId":"81111111-1111-4111-8111-111111111111","uncleId":"82222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesaler":"디자이너클럽","status":"completed","quantity":1,"cancelled":0,"acquired":1,"acquiredCancelled":0,"delivered":1,"received":1,"held":0,"openIssues":0,"needsReply":false,"proposalId":"","version":0,"receivedAt":"2026-10-16T10:00:00+09:00","product":"팬츠","option":"베이지","address":"서울","addressDetail":"202호"}', array['81111111-1111-4111-8111-111111111111','82222222-2222-4222-8222-222222222222']::uuid[]),
  ('requests', 'invoice-rollback', '{"retailerId":"81111111-1111-4111-8111-111111111111","uncleId":"82222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesalers":[{"wholesaler":"남평화"},{"wholesaler":"청평화"}],"status":"completed","quantity":2,"cancelled":0,"acquired":2,"acquiredCancelled":0,"delivered":2,"received":2,"held":0,"openIssues":0,"needsReply":false,"proposalId":"","version":0,"receivedAt":"2026-10-16T10:00:00+09:00","product":"코트","option":"블랙","address":"서울","addressDetail":"203호"}', array['81111111-1111-4111-8111-111111111111','82222222-2222-4222-8222-222222222222']::uuid[]);

insert into public.saip_records(collection, id, data, readers) values
  ('deliveries', 'receipt-open-delivery', '{"requestId":"receipt-ok","quantity":1,"received":0,"receiptRecorded":false,"version":0,"product":"니트","option":"블랙","address":"서울","addressDetail":"101호","retailerId":"81111111-1111-4111-8111-111111111111","uncleId":"82222222-2222-4222-8222-222222222222","createdAt":"2026-10-16T09:00:00+09:00"}', array['81111111-1111-4111-8111-111111111111','82222222-2222-4222-8222-222222222222']::uuid[]),
  ('deliveries', 'receipt-blocked-delivery', '{"requestId":"receipt-blocked","quantity":1,"received":0,"receiptRecorded":false,"version":0,"product":"셔츠","option":"화이트","address":"서울","addressDetail":"102호","retailerId":"81111111-1111-4111-8111-111111111111","uncleId":"82222222-2222-4222-8222-222222222222","createdAt":"2026-10-16T09:30:00+09:00"}', array['81111111-1111-4111-8111-111111111111','82222222-2222-4222-8222-222222222222']::uuid[]);

create temp table flow_ids(key text primary key, value text);
grant all on flow_ids to authenticated;

insert into public.saip_records(collection, id, data, readers)
select 'requests', 'receipt-fresh', data || '{"acquired":0,"delivered":0,"received":0,"quantity":1,"wholesalers":[{"wholesaler":"남평화","location":"1층"}]}'::jsonb, readers
from public.saip_records where collection='requests' and id='receipt-ok';
insert into public.saip_records(collection, id, data, readers)
select 'requests', 'invoice-fee-only', data, readers
from public.saip_records where collection='requests' and id='invoice-rollback';

create function pg_temp.login(uid text) returns void
language sql
as $$
  select set_config('request.jwt.claim.sub', uid, true)
$$;

set local role authenticated;
select pg_temp.login('81111111-1111-4111-8111-111111111111');

select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderReceipt','{"requestId":"receipt-fresh","version":0}','receipt-fresh-op')$$,
  '확보·전달 입력이 없는 위치 주문도 소매업자가 먼저 수령 완료를 확인한다'
);
select is(
  (select data->>'status' from public.saip_records where collection='requests' and id='receipt-fresh'),
  'accepted', '한쪽만 확인한 새 위치 주문은 진행 중 상태를 유지한다'
);
select isnt(
  (select coalesce(data->>'receiptConfirmedAt','') from public.saip_records where collection='requests' and id='receipt-fresh'),
  '',
  '소매업자 확인 시 receiptConfirmedAt을 기록한다'
);
select is(
  (select count(*)::text from public.saip_records where collection='deliveries' and data->>'requestId'='receipt-fresh'),
  '0', '한쪽만 확인한 단계에서는 전달 기록을 만들지 않는다'
);

select pg_temp.login('82222222-2222-4222-8222-222222222222');
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderPurchase','{"requestId":"receipt-fresh","version":1}','purchase-fresh-op')$$,
  '상대 확인 뒤 삼촌이 사입 완료를 확인하면 최종 완료된다'
);
select is(
  (select data->>'requestType' from public.saip_records where collection='deliveries' and data->>'requestId'='receipt-fresh'),
  'wholesaler', '수령 확인으로 만든 전달 기록에도 위치 주문 정보를 유지한다'
);

select pg_temp.login('81111111-1111-4111-8111-111111111111');

select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderReceipt','{"requestId":"receipt-ok","version":0}','receipt-complete')$$,
  '소매업자가 위치형 주문의 수령 완료를 먼저 남긴다'
);
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderReceipt','{"requestId":"receipt-ok","version":0}','receipt-complete')$$,
  '같은 작업 번호 재시도는 중복 기록 없이 성공한다'
);
select is(
  (select data->>'status' from public.saip_records where collection='requests' and id='receipt-ok'),
  'accepted',
  '한쪽만 확인한 요청은 완료로 바꾸지 않는다'
);
select is(
  (select count(*)::text from public.saip_records where collection='receipts' and data->>'requestId'='receipt-ok'),
  '0',
  '첫 확인만으로는 수령 기록을 만들지 않는다'
);

select pg_temp.login('82222222-2222-4222-8222-222222222222');
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderPurchase','{"requestId":"receipt-ok","version":1}','purchase-complete')$$,
  '삼촌 확인이 들어오면 위치 주문을 최종 완료한다'
);
select lives_ok(
  $$select public.saip_command('wf.billing.completeOrderPurchase','{"requestId":"receipt-ok","version":1}','purchase-complete')$$,
  '같은 사입 완료 작업 재시도는 중복 기록 없이 성공한다'
);
select is(
  (select data->>'received' from public.saip_records where collection='requests' and id='receipt-ok'),
  '3',
  '전체 수령 완료 후 수령 수량을 전체 수량으로 맞춘다'
);
select is(
  (select count(*)::text from public.saip_records where collection='receipts' and data->>'requestId'='receipt-ok'),
  '2',
  '기존 전달분 확인과 부족 delta에 대한 수령 기록을 각각 남긴다'
);
select is(
  (select count(*)::text from public.saip_records where collection='deliveries' and data->>'requestId'='receipt-ok'),
  '2',
  '부족 delta만 새 전달 기록으로 생성한다'
);
select throws_ok(
  $$select public.saip_command('wf.billing.completeOrderPurchase','{"requestId":"receipt-ok","version":2}','receipt-complete-new')$$,
  'P0001',
  '진행 중인 주문에서만 사입 완료를 확인할 수 있어요.',
  '새 작업 번호로는 이미 완료한 사입 확인을 다시 만들 수 없다'
);
select pg_temp.login('81111111-1111-4111-8111-111111111111');
select throws_ok(
  $$select public.saip_command('wf.billing.completeOrderReceipt','{"requestId":"receipt-blocked","version":0}','receipt-blocked-op')$$,
  'P0001',
  '열린 문제를 먼저 해결해 주세요.',
  '미해결 주문은 전체 수령 완료를 막는다'
);

select pg_temp.login('82222222-2222-4222-8222-222222222222');
select throws_ok(
  $$select public.saip_command('wf.billing.completeOrderReceipt','{"requestId":"receipt-ok","version":1}','receipt-owner-check')$$,
  'P0001',
  '소매업자만 이 작업을 처리할 수 있어요.',
  '삼촌은 전체 수령 완료를 실행할 수 없다'
);

select pg_temp.login('83333333-3333-4333-8333-333333333333');
select throws_ok(
  $$select public.saip_command('wf.billing.issueOrderInvoice','{"requestId":"invoice-new","version":0,"goods":[{"wholesaler":"남평화","amount":1000}],"deliveryFeeAmount":0,"paymentIds":[],"paymentVersions":{}}','invoice-retailer-denied')$$,
  'P0001',
  '삼촌만 이 작업을 처리할 수 있어요.',
  '소매업자는 주문 청구서를 발행할 수 없다'
);

select pg_temp.login('82222222-2222-4222-8222-222222222222');
select throws_ok(
  $$select public.saip_command('wf.billing.issueOrderInvoice','{"requestId":"invoice-rollback","version":0,"goods":[{"wholesaler":"남평화","amount":-1},{"wholesaler":"청평화","amount":7000}],"deliveryFeeAmount":0,"paymentIds":[],"paymentVersions":{}}','invoice-bad-goods')$$,
  'P0001',
  '상품값 값을 0 이상의 정수로 입력해 주세요.',
  '잘못된 상품 금액이면 새 지급을 만들지 않고 실패한다'
);
select is(
  (select count(*)::text from public.saip_records where collection='fieldPayments' and data->>'requestId'='invoice-rollback'),
  '0',
  '실패한 주문 청구는 현장 지급을 남기지 않는다'
);
select is(
  (select count(*)::text from public.saip_records where collection='invoices'),
  '0',
  '실패한 주문 청구는 청구서도 남기지 않는다'
);

insert into flow_ids
select 'invoice-new-id', public.saip_command(
  'wf.billing.issueOrderInvoice',
  '{"requestId":"invoice-new","version":0,"goods":[{"wholesaler":"남평화","amount":3000},{"wholesaler":"남평화","amount":2000},{"wholesaler":"청평화","amount":7000}],"deliveryFeeAmount":1500,"paymentIds":[],"paymentVersions":{}}',
  'invoice-new-op'
);
select is(
  (select data->>'status' from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-new-id')),
  'sent',
  '기존 지급이 없는 주문은 현장 지급 생성 후 바로 청구서를 발행한다'
);
select is(
  (select (data->>'adjustedTotalAmount')::integer::text from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-new-id')),
  '13500',
  '상품값 합계와 배송비로 주문 청구 총액을 계산한다'
);
select is(
  (select count(*)::text from public.saip_records where collection='fieldPayments' and data->>'requestId'='invoice-new'),
  '2',
  '중복 도매처는 합쳐 한 도매처당 하나의 지급만 만든다'
);
select lives_ok(
  $$select public.saip_command('wf.billing.issueOrderInvoice','{"requestId":"invoice-new","version":0,"goods":[{"wholesaler":"남평화","amount":3000},{"wholesaler":"남평화","amount":2000},{"wholesaler":"청평화","amount":7000}],"deliveryFeeAmount":1500,"paymentIds":[],"paymentVersions":{}}','invoice-new-op')$$,
  '같은 주문 청구 작업 재시도는 기존 invoiceId를 그대로 돌려준다'
);
select throws_ok(
  $$select public.saip_command('wf.billing.issueOrderInvoice',
    '{"requestId":"invoice-new","goods":[{"wholesaler":"남평화","amount":5000},{"wholesaler":"청평화","amount":7000}],"deliveryFeeAmount":1500,"paymentIds":[],"paymentVersions":{}}'::jsonb ||
      jsonb_build_object('version', (select data->'version' from public.saip_records where collection='requests' and id='invoice-new')),
    'invoice-new-op-2')$$,
  'P0001',
  '이미 이 주문에 연결된 청구서가 있어요. 기존 청구서를 확인해 주세요.',
  '주문 관련 청구서가 이미 있으면 새 발행을 거부한다'
);

insert into flow_ids
select 'existing-payment-a', public.saip_command(
  'wf.billing.recordFieldPayment',
  '{"requestId":"invoice-existing","wholesaler":"디자이너클럽","actualPaidAmount":4000,"cashAllocatedAmount":4000,"customerChargeAmount":4000,"directPaidAmount":0,"supplierFeeAmount":0,"settlementKind":"advance","fundingSource":"personal"}',
  'existing-payment-a-op'
);
insert into flow_ids
select 'existing-payment-b', public.saip_command(
  'wf.billing.recordFieldPayment',
  '{"requestId":"invoice-existing","wholesaler":"디자이너클럽","actualPaidAmount":6000,"cashAllocatedAmount":6000,"customerChargeAmount":6000,"directPaidAmount":0,"supplierFeeAmount":0,"settlementKind":"advance","fundingSource":"personal"}',
  'existing-payment-b-op'
);

select throws_ok(
  $$select public.saip_command(
    'wf.billing.issueOrderInvoice',
    jsonb_build_object(
      'requestId','invoice-existing',
      'version',0,
      'goods', jsonb_build_array(jsonb_build_object('wholesaler','디자이너클럽','amount',1000)),
      'deliveryFeeAmount',500,
      'paymentIds', jsonb_build_array((select value from flow_ids where key='existing-payment-a')),
      'paymentVersions', jsonb_build_object((select value from flow_ids where key='existing-payment-a'), (select (data->>'version')::integer from public.saip_records where collection='fieldPayments' and id=(select value from flow_ids where key='existing-payment-a')))
    ),
    'invoice-existing-bad-goods'
  )$$,
  'P0001',
  '기존 지급이 있는 주문은 상품값을 다시 입력하지 않고 기존 지급 전체를 선택해 주세요.',
  '기존 지급 경로에서는 goods 입력을 허용하지 않는다'
);
select throws_ok(
  $$select public.saip_command(
    'wf.billing.issueOrderInvoice',
    jsonb_build_object(
      'requestId','invoice-existing',
      'version',0,
      'goods', '[]'::jsonb,
      'deliveryFeeAmount',500,
      'paymentIds', jsonb_build_array((select value from flow_ids where key='existing-payment-a')),
      'paymentVersions', jsonb_build_object((select value from flow_ids where key='existing-payment-a'), (select (data->>'version')::integer from public.saip_records where collection='fieldPayments' and id=(select value from flow_ids where key='existing-payment-a')))
    ),
    'invoice-existing-missing-set'
  )$$,
  'P0001',
  '이 주문의 기존 미청구 지급 전체를 그대로 선택해 주세요.',
  '기존 지급 경로는 전체 지급 집합이 아니면 거부한다'
);

select throws_ok(
  $$select public.saip_command('wf.billing.issueOrderInvoice', jsonb_build_object(
    'requestId', 'invoice-existing', 'version', 0, 'goods', '[]'::jsonb,
    'deliveryFeeAmount', 500,
    'paymentIds', (select jsonb_agg(value) from flow_ids where key like 'existing-payment-%'),
    'paymentVersions', (select jsonb_object_agg(value, 999) from flow_ids where key like 'existing-payment-%')
  ), 'invoice-stale-payment')$$,
  'P0001', '다른 작업으로 내용이 변경됐어요. 최신 내용을 확인하고 다시 시도해 주세요.',
  '기존 지급 버전이 바뀌면 청구 발행을 거부한다'
);

insert into flow_ids
select 'invoice-existing-id', public.saip_command(
  'wf.billing.issueOrderInvoice',
  jsonb_build_object(
    'requestId','invoice-existing',
    'version',0,
    'goods', '[]'::jsonb,
    'deliveryFeeAmount',500,
    'paymentIds', jsonb_build_array(
      (select value from flow_ids where key='existing-payment-a'),
      (select value from flow_ids where key='existing-payment-b')
    ),
    'paymentVersions', jsonb_build_object(
      (select value from flow_ids where key='existing-payment-a'), (select (data->>'version')::integer from public.saip_records where collection='fieldPayments' and id=(select value from flow_ids where key='existing-payment-a')),
      (select value from flow_ids where key='existing-payment-b'), (select (data->>'version')::integer from public.saip_records where collection='fieldPayments' and id=(select value from flow_ids where key='existing-payment-b'))
    )
  ),
  'invoice-existing-op'
);
select is(
  (select data->>'status' from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-existing-id')),
  'sent',
  '기존 미청구 지급 전체를 선택하면 주문 청구서를 발행한다'
);
select is(
  (select count(*)::text
   from jsonb_array_elements((select data->'fieldPaymentIds' from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-existing-id')))),
  '2',
  '기존 지급 경로는 선택한 기존 지급 전체를 청구서에 묶는다'
);

-- JSON 입력과 금액 범위를 검증하고 실패한 명령은 기록을 남기지 않는다.
create function pg_temp.invoice_args(patch jsonb) returns jsonb language sql as $$
  select '{"requestId":"invoice-rollback","version":0,"goods":[{"wholesaler":"남평화","amount":1000},{"wholesaler":"청평화","amount":2000}],"deliveryFeeAmount":500,"paymentIds":[],"paymentVersions":{}}'::jsonb || patch
$$;

select throws_ok(format('select public.saip_command(%L,%L::jsonb,%L)',
    'wf.billing.issueOrderInvoice', pg_temp.invoice_args(patch), 'invalid-' || ordinality),
  'P0001', null, '잘못된 청구 입력 거부: ' || patch::text)
from jsonb_array_elements('[
  {"deliveryFeeAmount":1.5}, {"deliveryFeeAmount":true}, {"deliveryFeeAmount":null},
  {"deliveryFeeAmount":2147483648}, {"version":-1}, {"version":null},
  {"goods":null}, {"goods":{}}, {"paymentIds":null}, {"paymentIds":{}},
  {"paymentIds":["duplicate","duplicate"]}, {"paymentIds":[1]}, {"paymentVersions":null},
  {"goods":[{"wholesaler":"남평화","amount":1.5},{"wholesaler":"청평화","amount":0}]},
  {"goods":[{"wholesaler":"남평화","amount":2147483647},{"wholesaler":"남평화","amount":1},{"wholesaler":"청평화","amount":0}]},
  {"goods":[{"wholesaler":"남평화","amount":2147483647},{"wholesaler":"청평화","amount":0}]},
  {"goods":[{"wholesaler":"남평화","amount":0},{"wholesaler":"청평화","amount":0}],"deliveryFeeAmount":0},
  {"goods":[{"wholesaler":"다른 도매처","amount":1000}]}
]'::jsonb) with ordinality as bad(patch, ordinality);

select lives_ok(
  $$select public.saip_command('wf.billing.issueOrderInvoice', pg_temp.invoice_args(
    '{"requestId":"invoice-fee-only","goods":[{"wholesaler":"남평화","amount":0},{"wholesaler":"청평화","amount":0}],"deliveryFeeAmount":3000}'
  ), 'invoice-fee-only-op')$$,
  '상품값이 0원인 배송비 전용 청구를 발행한다'
);
select is(
  (select invoice.data->>'adjustedTotalAmount' from public.saip_records invoice
   where invoice.collection='invoices' and invoice.id in (
     select data->>'invoiceId' from public.saip_records
     where collection='supplierPaymentAllocations' and data->>'requestId'='invoice-fee-only'
   )),
  '3000', '배송비 전용 청구도 주문과 연결된 청구 합계에 반영한다'
);

-- 지급·배분 생성 이후의 오류도 전체 RPC를 원자적으로 되돌려야 한다.
reset role;
create function pg_temp.fail_order_invoice_write() returns trigger language plpgsql as $$
begin
  if new.collection='invoices' then raise exception '테스트 청구 저장 실패'; end if;
  return new;
end $$;
create trigger order_invoice_failure before insert or update on public.saip_records
for each row execute function pg_temp.fail_order_invoice_write();
set local role authenticated;
select pg_temp.login('82222222-2222-4222-8222-222222222222');
select throws_ok(
  $$select public.saip_command('wf.billing.issueOrderInvoice', pg_temp.invoice_args('{}'), 'invoice-atomic-op')$$,
  'P0001', '테스트 청구 저장 실패', '지급 생성 후 청구 저장 실패를 재현한다'
);
select is(
  (select count(*)::text from public.saip_records where collection in ('fieldPayments','supplierPaymentAllocations') and data->>'requestId'='invoice-rollback'),
  '0', '청구 저장 실패 시 먼저 만든 지급과 배분도 남기지 않는다'
);
select is(
  (select data->>'version' from public.saip_records where collection='requests' and id='invoice-rollback'),
  '0', '청구 저장 실패 시 주문 상태·버전도 유지한다'
);
reset role;
drop trigger order_invoice_failure on public.saip_records;
set local role authenticated;
select pg_temp.login('82222222-2222-4222-8222-222222222222');
select lives_ok(
  $$select public.saip_command('wf.billing.issueOrderInvoice', pg_temp.invoice_args('{}'), 'invoice-atomic-op')$$,
  '실패했던 동일 작업 번호로 청구 발행을 다시 시도할 수 있다'
);

-- 입금 전 최종 금액 변경은 원본 지급·배분을 보존하고 차액만 감사 이력으로 남긴다.
create function pg_temp.final_args(patch jsonb default '{}'::jsonb) returns jsonb language sql as $$
  select jsonb_build_object('invoiceId', id, 'invoiceVersion', data->'version', 'finalAmount', 15000) || patch
  from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-new-id')
$$;
insert into flow_ids values ('final-original-args', pg_temp.final_args()::text);
insert into flow_ids
select 'original-payments', jsonb_agg(jsonb_build_object('collection', collection, 'id', id, 'data', data) order by collection,id)::text
from public.saip_records where collection in ('fieldPayments','supplierPaymentAllocations') and data->>'requestId'='invoice-new';

select lives_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', (select value::jsonb from flow_ids where key='final-original-args'), 'final-increase')$$,
  '담당 삼촌이 입금 전 청구 금액을 올릴 수 있다'
);
select is(
  (select data->>'adjustedTotalAmount' from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-new-id')),
  '15000', '최종 금액이 청구 총액에 반영된다'
);
select is(
  (select data - array['id','readers','createdAt','updatedAt','version'] from public.saip_records where collection='invoiceAdjustments' and data->>'invoiceId'=(select value from flow_ids where key='invoice-new-id')),
  jsonb_build_object('invoiceId',(select value from flow_ids where key='invoice-new-id'),'kind','charge','amount',1500,'reason','최종 발행 금액 변경','actorId','82222222-2222-4222-8222-222222222222','previousAmount',13500,'finalAmount',15000),
  '차액·변경 전후 금액·담당자를 조정 이력으로 남긴다'
);
select lives_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', (select value::jsonb from flow_ids where key='final-original-args'), 'final-increase')$$,
  '응답을 못 받은 같은 작업을 재전송해도 성공한다'
);
select is(
  (select count(*)::integer from public.saip_records where collection='invoiceAdjustments' and data->>'invoiceId'=(select value from flow_ids where key='invoice-new-id')),
  1, '동일 작업 재시도는 조정 이력을 중복 생성하지 않는다'
);
select throws_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', (select value::jsonb from flow_ids where key='final-original-args'), 'final-stale')$$,
  'P0001', '다른 작업으로 내용이 변경됐어요. 최신 내용을 확인하고 다시 시도해 주세요.',
  '이전 화면 버전으로 최신 청구 금액을 덮어쓸 수 없다'
);
select lives_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', pg_temp.final_args('{"finalAmount":12000}'), 'final-decrease')$$,
  '담당 삼촌이 입금 전 최종 금액을 내릴 수 있다'
);
select is(
  (select data->>'adjustedTotalAmount' from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-new-id')),
  '12000', '금액 감소도 청구 합계에 반영된다'
);
insert into flow_ids select 'final-noop-version', (pg_temp.final_args()->>'invoiceVersion');
select lives_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', pg_temp.final_args('{"finalAmount":"12000"}'), 'final-noop')$$,
  '현재와 같은 금액은 이력 추가 없이 성공한다'
);
select is(pg_temp.final_args()->>'invoiceVersion', (select value from flow_ids where key='final-noop-version'), '같은 금액 저장은 청구 버전도 변경하지 않는다');
select is(
  (select jsonb_agg(jsonb_build_object('collection', collection, 'id', id, 'data', data) order by collection,id) from public.saip_records where collection in ('fieldPayments','supplierPaymentAllocations') and data->>'requestId'='invoice-new'),
  (select value::jsonb from flow_ids where key='original-payments'),
  '최종 금액 조정은 실제 지급액과 원본 배분을 변경하지 않는다'
);
select throws_ok(format('select public.saip_command(%L,%L::jsonb,%L)',
    'wf.billing.setFinalAmount', pg_temp.final_args(patch), 'invalid-final-' || ordinality),
  'P0001', null, '잘못된 최종 금액·버전 거부: ' || patch::text)
from jsonb_array_elements('[
  {"finalAmount":0}, {"finalAmount":-1}, {"finalAmount":1.5}, {"finalAmount":true},
  {"finalAmount":null}, {"finalAmount":2147483648}, {"finalAmount":"1,000"},
  {"invoiceVersion":null}, {"invoiceVersion":-1}, {"invoiceVersion":1.5}
]'::jsonb) with ordinality as bad(patch, ordinality);
insert into flow_ids values ('final-permission-args', pg_temp.final_args()::text);
select pg_temp.login('81111111-1111-4111-8111-111111111111');
select is(
  (select data->>'adjustedTotalAmount' from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-new-id')),
  '12000', '소매업자도 수정된 최종 금액을 조회한다'
);
select throws_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', (select value::jsonb from flow_ids where key='final-permission-args'), 'final-retailer')$$,
  'P0001', '삼촌만 이 작업을 처리할 수 있어요.', '소매업자가 최종 발행 금액을 수정할 수 없다'
);
select pg_temp.login('84444444-4444-4444-8444-444444444444');
select throws_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', (select value::jsonb from flow_ids where key='final-permission-args'), 'final-other-uncle')$$,
  'P0001', '청구 담당 삼촌만 최종 발행 금액을 변경할 수 있어요.', '다른 삼촌이 최종 발행 금액을 수정할 수 없다'
);

-- 청구 재계산 저장에 실패하면 조정 이력도 같은 트랜잭션에서 취소한다.
reset role;
create trigger order_invoice_failure before insert or update on public.saip_records
for each row execute function pg_temp.fail_order_invoice_write();
set local role authenticated;
select pg_temp.login('82222222-2222-4222-8222-222222222222');
select throws_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', pg_temp.final_args(), 'final-atomic')$$,
  'P0001', '테스트 청구 저장 실패', '최종 금액 재계산 저장 실패를 재현한다'
);
select is(
  (select count(*)::integer from public.saip_records where collection='invoiceAdjustments' and data->>'invoiceId'=(select value from flow_ids where key='invoice-new-id')),
  2, '청구 저장 실패 시 조정 이력도 남기지 않는다'
);
select is(
  (select data->>'adjustedTotalAmount' from public.saip_records where collection='invoices' and id=(select value from flow_ids where key='invoice-new-id')),
  '12000', '실패한 변경은 기존 청구 금액을 보존한다'
);
reset role;
drop trigger order_invoice_failure on public.saip_records;
set local role authenticated;
select lives_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', pg_temp.final_args(), 'final-atomic')$$,
  '실패했던 작업 번호로 최종 금액을 다시 저장할 수 있다'
);
select pg_temp.login('81111111-1111-4111-8111-111111111111');
select lives_ok(
  $$select public.saip_command('wf.billing.reportReceipt', jsonb_build_object('invoiceId',(select value from flow_ids where key='invoice-new-id'),'amount',15000), 'final-report')$$,
  '소매업자는 변경된 최종 금액으로 송금 신고한다'
);
select pg_temp.login('82222222-2222-4222-8222-222222222222');
select throws_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', pg_temp.final_args('{"finalAmount":16000}'), 'final-after-report')$$,
  'P0001', '송금 알림이나 입금 확인 전인 청구서만 최종 금액을 변경할 수 있어요.',
  '송금 신고 이후에는 최종 금액을 변경할 수 없다'
);
reset role;
update public.saip_records set data = data || '{"status":"sent","reportedReceiptAmount":0,"pendingReceiptCount":0,"confirmedReceiptAmount":0}'::jsonb
where collection='invoices' and id=(select value from flow_ids where key='invoice-new-id');
set local role authenticated;
select throws_ok(
  $$select public.saip_command('wf.billing.setFinalAmount', pg_temp.final_args('{"finalAmount":16000}'), 'final-stale-summary')$$,
  'P0001', '송금 알림이나 입금 확인 전인 청구서만 최종 금액을 변경할 수 있어요.',
  '요약 금액이 오래되었어도 실제 송금 기록이 있으면 변경을 거부한다'
);
reset role;
select ok(not has_function_privilege('anon','saip_private.billing_set_final_amount(jsonb,uuid)','EXECUTE'), '익명 사용자는 최종 금액 내부 함수를 직접 실행할 수 없다');
select ok(not has_function_privilege('authenticated','saip_private.billing_set_final_amount(jsonb,uuid)','EXECUTE'), '인증 사용자도 보호 RPC를 통해서만 최종 금액을 변경한다');
select * from finish();
rollback;
