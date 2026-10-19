begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();

-- 입력 형식을 검증하기 전에 정규화해서 잘못된 값을 숨기지 않는다.
select throws_ok(
  format('select saip_private.validate_wholesaler_change(%L::jsonb)', value::text),
  'P0001', null, '잘못된 도매처 변경 입력을 거부한다: ' || value::text
)
from jsonb_array_elements('[
  {}, {"wholesalers":null}, {"wholesalers":{}}, {"wholesalers":[]},
  {"wholesalers":[null]}, {"wholesalers":["도매처"]},
  {"wholesalers":[{"wholesaler":1,"location":"1층"}]},
  {"wholesalers":[{"wholesaler":"매장","location":true}]},
  {"wholesalers":[{"wholesaler":"  ","location":"1층"}]},
  {"wholesalers":[{"wholesaler":"매장","location":"  "}]},
  {"wholesalers":[{"wholesaler":"매장","location":"1층","paymentMode":"invalid"}]},
  {"wholesalers":[{"wholesaler":"매장","location":"1층","paymentMode":null}]}
]'::jsonb);
select throws_ok(
  format('select saip_private.validate_wholesaler_change(%L::jsonb)',
    jsonb_build_object('wholesalers', (select jsonb_agg(jsonb_build_object('wholesaler','매장','location','1층')) from generate_series(1,11)))::text),
  'P0001', null, '11개 도매처는 변경안에 넣을 수 없다'
);
select throws_ok(
  format('select saip_private.sanitize_wholesaler_cancel_indexes(%L::jsonb, 2)', value::text),
  'P0001', null, '잘못된 취소 대상을 거부한다: ' || value::text
)
from jsonb_array_elements('[
  {}, {"wholesalerIndexes":null}, {"wholesalerIndexes":{}},
  {"wholesalerIndexes":[]}, {"wholesalerIndexes":[null]},
  {"wholesalerIndexes":[true]}, {"wholesalerIndexes":[0,0]},
  {"wholesalerIndexes":[0.5]}, {"wholesalerIndexes":[-1]},
  {"wholesalerIndexes":[2]}, {"wholesalerIndexes":[2147483648]},
  {"wholesalerIndexes":["1.0"]}, {"wholesalerIndexes":["NaN"]}
]'::jsonb);
select is(saip_private.sanitize_wholesaler_cancel_indexes('{"wholesalerIndexes":[1.0,"0"]}',2),
  array[0,1], '정수 번호는 정렬하며 정수 문자열도 호환한다');
select is(saip_private.apply_wholesaler_change(
  '{"address":"기존 주소","addressDetail":"101호","product":"과거 상품","option":"과거 옵션","quantity":5,"photos":["old"]}',
  '{"wholesalers":[{"wholesaler":"매장","location":"1층","paymentMode":"direct"}]}')->>'address',
  '기존 주소', '변경안에서 생략한 배송지는 보존한다');
select is(saip_private.apply_wholesaler_change(
  '{"product":"과거 상품","option":"과거 옵션","quantity":5,"photos":["old"]}',
  '{"wholesalers":[{"wholesaler":"매장","location":"1층","paymentMode":"direct"}]}')->>'quantity',
  '1', '도매처형 변경은 위치 요청 단위를 유지한다');

insert into auth.users(id,email) values
  ('a1111111-1111-4111-8111-111111111111','proposal-retailer@example.test'),
  ('a2222222-2222-4222-8222-222222222222','proposal-uncle@example.test'),
  ('a3333333-3333-4333-8333-333333333333','proposal-other@example.test');
insert into public.saip_records(collection,id,data,readers) values
  ('accounts','a1111111-1111-4111-8111-111111111111','{"role":"retailer","complete":true,"name":"소매"}',array['a1111111-1111-4111-8111-111111111111']::uuid[]),
  ('accounts','a2222222-2222-4222-8222-222222222222','{"role":"uncle","complete":true,"name":"삼촌"}',array['a2222222-2222-4222-8222-222222222222']::uuid[]),
  ('accounts','a3333333-3333-4333-8333-333333333333','{"role":"uncle","complete":true,"name":"다른 삼촌"}',array['a3333333-3333-4333-8333-333333333333']::uuid[]),
  ('connections','proposal-connection','{"from":"a1111111-1111-4111-8111-111111111111","to":"a2222222-2222-4222-8222-222222222222","status":"accepted"}',array['a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222']::uuid[]),
  ('requests','proposal-safety','{"retailerId":"a1111111-1111-4111-8111-111111111111","uncleId":"a2222222-2222-4222-8222-222222222222","requestType":"wholesaler","wholesaler":"남평화","location":"1층","wholesalers":[{"wholesaler":"남평화","location":"1층","paymentMode":"direct"},{"wholesaler":"동평화","location":"2층","paymentMode":"advance","favoriteId":"original-favorite"}],"status":"accepted","quantity":1,"cancelled":0,"acquired":0,"acquiredCancelled":0,"delivered":0,"received":0,"held":0,"openIssues":0,"needsReply":false,"proposalId":"","version":0}',array['a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222']::uuid[]);
create temp table proposal_safety_ids(id text);
grant all on proposal_safety_ids to authenticated;
create function pg_temp.cancel_args() returns jsonb language sql as $$
  select '{"id":"proposal-safety","kind":"cancel","version":0,"values":{"wholesalerIndexes":[1],"reason":"한 곳 취소","wholesalers":[{"wholesaler":"위조","location":"위조"}]}}'::jsonb
$$;
set local role authenticated;
select set_config('request.jwt.claim.sub','a1111111-1111-4111-8111-111111111111',true);
select throws_ok($$select public.saip_command('propose','{"id":"proposal-safety","kind":"cancel","version":0,"values":{"wholesalerIndexes":[0.5],"reason":"취소"}}','invalid-index')$$,
  'P0001',null,'공개 명령에서도 소수 취소 번호를 거부한다');
select throws_ok($$select public.saip_command('propose','{"id":"proposal-safety","kind":"change","version":0,"values":{"wholesalers":[{"wholesaler":12,"location":"1층"}],"reason":"변경"}}','invalid-change')$$,
  'P0001',null,'공개 명령에서도 잘못된 도매처 변경을 거부한다');
select is(public.saip_snapshot()->'requests'->'proposal-safety'->>'version','0','잘못된 요청은 주문 버전을 바꾸지 않는다');
insert into proposal_safety_ids select public.saip_command('propose',pg_temp.cancel_args(),'safe-cancel');
select is(public.saip_command('propose',pg_temp.cancel_args(),'safe-cancel'),(select id from proposal_safety_ids),
  '취소 제안 재시도는 같은 변경안을 반환한다');
select throws_ok($$select public.saip_command('propose',pg_temp.cancel_args()||'{"version":1}'::jsonb,'safe-cancel')$$,
  'P0001','같은 작업 번호로 다른 내용을 전송할 수 없어요.','작업 번호를 다른 입력에 재사용할 수 없다');
select is(public.saip_snapshot()->'proposals'->(select id from proposal_safety_ids)->'wholesalers'->0->>'wholesaler','동평화',
  '제안 스냅샷은 클라이언트 입력 대신 저장된 도매처를 사용한다');
select throws_ok(format('select public.saip_command(%L,%L::jsonb,%L)','respondProposal',
  jsonb_build_object('id',(select id from proposal_safety_ids),'approve',true,'version',0)::text,'self-approve'),
  'P0001','상대방이 확인해야 확정할 수 있어요.','제안자는 자신의 취소안을 승인할 수 없다');
select set_config('request.jwt.claim.sub','a3333333-3333-4333-8333-333333333333',true);
select throws_ok($$select public.saip_command('propose',pg_temp.cancel_args()||'{"version":1}'::jsonb,'other-cancel')$$,
  'P0001',null,'거래에 참여하지 않는 사용자는 제안할 수 없다');
select throws_ok(format('select public.saip_command(%L,%L::jsonb,%L)','respondProposal',
  jsonb_build_object('id',(select id from proposal_safety_ids),'approve',true,'version',0)::text,'other-approve'),
  'P0001',null,'거래에 참여하지 않는 사용자는 승인할 수 없다');
select set_config('request.jwt.claim.sub','a2222222-2222-4222-8222-222222222222',true);
select throws_ok(format('select public.saip_command(%L,%L::jsonb,%L)','respondProposal',
  jsonb_build_object('id',(select id from proposal_safety_ids),'approve',true,'version',9)::text,'stale-approve'),
  'P0001',null,'다른 버전의 변경안 승인을 거부한다');
select lives_ok(format('select public.saip_command(%L,%L::jsonb,%L)','respondProposal',
  jsonb_build_object('id',(select id from proposal_safety_ids),'approve',true,'version',0)::text,'safe-approve'),
  '상대방이 취소안을 승인한다');
select lives_ok(format('select public.saip_command(%L,%L::jsonb,%L)','respondProposal',
  jsonb_build_object('id',(select id from proposal_safety_ids),'approve',true,'version',0)::text,'safe-approve'),
  '승인 재시도도 중복 취소 없이 성공한다');
select is(jsonb_array_length(public.saip_snapshot()->'requests'->'proposal-safety'->'cancelledWholesalers'),1,
  '취소 기록은 한 번만 추가한다');
select is(public.saip_snapshot()->'requests'->'proposal-safety'->'cancelledWholesalers'->0->>'favoriteId','original-favorite',
  '취소 이력에는 원본 도매처 메타데이터를 보존한다');
select is(public.saip_snapshot()->'requests'->'proposal-safety'->'wholesalers'->0->>'wholesaler','남평화',
  '선택하지 않은 도매처를 보존한다');
select is(public.saip_snapshot()->'requests'->'proposal-safety'->>'cancelled','0','부분 취소는 전체 취소가 아니다');
select set_config('request.jwt.claim.sub','a1111111-1111-4111-8111-111111111111',true);
select throws_ok($$select public.saip_command('propose',pg_temp.cancel_args(),'stale-new-cancel')$$,
  'P0001',null,'승인 이후 오래된 주문 버전으로 제안할 수 없다');
select throws_ok($$select saip_private.validate_wholesaler_change('{}')$$,'42501',null,'클라이언트는 private 검증 함수를 직접 실행할 수 없다');
reset role;
select * from finish();
rollback;
