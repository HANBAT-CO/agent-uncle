# 주문서 요약 DB 제안과 로컬 검증

현재 앱의 가져오기·판독·검토는 메모리에서 끝난다. 아래 SQL은 일시 중단된 요청의 중복 실행을 막고, 최근 날짜 화면의 결과를 앱 재시작 뒤에도 다시 열어야 할 때 쓸 이관 초안이다. 결과 보관 초안은 앱에서 사용하지 않는다. 인증된 Edge Function은 별도 요청 횟수 RPC만 호출한다.

## develop 기준 의존성

기준 커밋은 `bdc7706ebafad8f590e1024c6b32c0c7bd7ce379`이다. 기존 SQL 28개의 DDL, 권한, RPC, 버킷 및 서버 호출자를 조사했다.

|구분|개체와 의존성|요약 앱에서의 처리|
|---|---|---|
|유지|Supabase Auth의 `auth.users`, `auth.sessions`, 주문·채팅에서 쓰는 JWT 및 `auth.uid()`|기존 Google·카카오 로그인 세션을 요약 요청, 본인 프로필과 회원 탈퇴에 재사용한다.|
|유지|기존 비공개 `saip-attachments` 버킷, `storage.objects`의 사용자 업로드·참가자 읽기·삭제 정책|기존 첨부가 사용하는 정책을 보존한다. 새 요약 입력에는 버킷을 만들거나 사용하지 않는다.|
|유지|본인 `saip_records`의 accounts 행과 기존 RLS, `saip_account_active()`, `delete-account` 및 의존하는 기존 탈퇴 처리·보존 정책|앱 시작 시 탈퇴 진행 상태를 검사하고 프로필을 열 때 본인 이름·닉네임만 조회한다. 표시 이름은 Auth 사용자 메타데이터에 저장하며 탈퇴는 기존 서버 함수에서 처리한다.|
|퇴역 후보|계정 기능에서 사용하는 부분을 제외한 워크스페이스·스냅샷·가입/전화번호·파트너·채팅·차단·도매처 요청(20261011–202610140002). `public.saip_records`와 행의 readers, `saip_private.operations`, phone_claims, phone_claim_conflicts, public_codes|요약 화면에서 제외했다. 레거시의 계정 삭제 Edge Function과 기존 클라이언트가 참조하므로 DB 객체는 보존한다.|
|퇴역 후보|팀·청구·편의·워크플로 프로젝션·참가자·공개범위·알림(202610150001–150008). workflow_reader_changes, push_devices, push_activities, push_outbox, Realtime 및 `server/push-worker`|구독이나 워커를 시작하지 않는다. 기존 발행·워크플로와 소비자는 계속 해당 객체를 사용한다.|
|퇴역 후보|지급·주문 흐름·최종 청구액·도매처 제안·완료 확인(202610160001–160006). platform_payment_operations 및 관련 명령 RPC|요약 후보를 읽는 작업으로 지급/청구/발주를 호출하지 않는다. 이 초안에는 DROP이나 레거시 테이블·함수 수정문이 없다.|
|신규 초안|마이그레이션 `20261203203354_order_summary_v1.sql`, 공개 스키마의 결과 테이블 하나와 전용 비공개 스키마의 서버 함수 세 개|재열람 및 재시도용 결과만 24시간 보관한다. 모델 키·원본 바이트·파일명·원문 전문은 저장하지 않는다.|

## 결과를 보관할 때의 흐름

1. 신뢰된 서버에서 기존 Auth의 인증 토큰을 검증해 사용자 ID를 얻고, 순서를 포함한 전체 입력으로 SHA-256을 계산한다. 클라이언트가 제시한 소유자·상태·해시·결과는 쓰기 인자로 신뢰하지 않는다. 출시용 Edge의 토큰 검증은 구현했다. 최근 결과 보관용 서버 연결은 별도다.
2. 서버가 `order_summary_private.claim_v1`으로 `(owner_id, request_id)`를 원자적으로 선점한다. 같은 사용자의 같은 키와 해시는 재실행을 억제하고, 다른 내용은 충돌을 낸다. 다른 사용자의 키와는 독립이다.
3. 서버와 앱의 v1 검사를 거친 데이터만 작업 결과로 사용한다. DB는 버전 및 최상위 구조, 상태·오류의 조합을 추가 검사한다. 서버의 `finish_v1`은 처리 중인 작업을 성공 또는 실패로 한 번만 종결한다. 서버 중단 후 남은 처리 중 작업은 만료된다.
4. 인증 사용자는 자기 소유의 만료 전 행에서 요청 ID·상태·결과·오류 코드·시각만 읽는다. RLS의 소유자 조건과 명시적인 열 단위 SELECT GRANT를 함께 적용한다. 비인증 역할은 읽을 수 없다. 사용자 역할은 INSERT/UPDATE/DELETE 및 비공개 함수 실행 권한이 없다.
5. 24시간이 지나면 RLS가 결과를 숨긴다. 서버 전용 `expire_v1`이 만료 데이터를 물리 삭제한다. 운영 보존을 도입하려면 이 함수를 정기 호출하는 작업과 중단 후 복구를 연결해야 한다. 초안에는 스케줄러가 없다. 계정 삭제 시 FK가 해당 소유자의 요약 결과를 삭제한다.

이 SQL은 신규 결과 테이블·스키마·인덱스 및 접근 범위에만 적용된다. 각 함수는 고정된 빈 search_path와 명시적 개체 이름을 사용한다. 비공개 함수는 Data API에 노출하지 않는다. 운영 서버에서 사용하려면 승인된 서버 DB 연결이 필요하다.

## 검증 범위

Mac에 설치된 PostgreSQL 14를 임시 데이터 디렉터리와 전용 Unix 소켓으로 기동했다. 테스트 역할과 최소 Auth/Storage 객체를 합성 생성하고 기준 마이그레이션 28개를 순서대로 적용한 뒤 신규 SQL을 적용했다. `supabase/tests/order_summary_v1.sql`가 합성 사용자 2명과 anon, authenticated, service_role을 실제 DB 역할로 전환해 다음 항목을 검증하고 롤백한다.

- 동일 요청 재시도, 변경된 본문 충돌, 사용자 간 요청 ID 독립 및 다른 소유자의 처리 완료 거부
- 성공·실패·잘못된 결과·종료 후 재기록 제한
- 본인 결과 열람, 다른 사용자 행 비공개, 비인증 조회 거부, 클라이언트 상태 변경 차단
- 만료 직후 가시성, 정리 함수 실행 후 삭제

신규 개체를 제외한 레거시 데이터와 스키마의 전후 pg_dump SHA-256은 모두 `f7aa17451a4d4f65839ff6ca07ee8b52945e683a4c3289c27c4fc33b09a92daf`이다. 이 값은 합성 로컬 데이터베이스에 해당한다. 이 Mac에서 Docker 데몬에 연결할 수 없어 전체 Supabase 스택의 실제 토큰 발급, PostgREST, Storage HTTP 및 Realtime은 통합 검증하지 못했다.

공식 문서의 RLS와 명시적 GRANT 지침을 적용했다. [Row Level Security](https://supabase.com/docs/guides/database/postgres/row-level-security) · [Securing your API](https://supabase.com/docs/guides/api/securing-your-api)
## Responses 호출 횟수

`20261203211203_order_summary_request_limit.sql`은 이전 요약 결과 초안과 독립적이다. 전용 스키마 `order_summary_limits`에 소유자당 한 행을 둔다. 인증된 요청은 본인의 분·일 카운터만 소비할 수 있고 직접 읽거나 변경할 수 없다. 함수는 JWT에서 확인한 사용자로 공개 invoker RPC를 호출하고 비공개 definer가 빈 search_path에서 소유자별 카운터를 원자적으로 갱신한다. 소유자 ID·한도·결과를 클라이언트가 선택하는 인자는 없다. 계정 삭제 시 카운터도 지운다. `supabase/tests/order_summary_request_limit.sql`은 두 합성 계정의 격리, 익명, 분·일 경계와 원시 테이블 권한을 검증하고 롤백한다.
