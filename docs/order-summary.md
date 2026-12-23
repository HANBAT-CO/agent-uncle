# 사입 주문서 요약

홈과 업무의 **AI 주문서 → 주문서 가져오기**에서 자료와 처리 방법을 고른다. 기기 내 처리에 성공하든 실패하든 서버 AI로 자동 전환하지 않는다. 두 경로의 결과는 구분해서 보관한다.

| 자료 | 이 기기에서 | AI 분석 |
| --- | --- | --- |
| 사진 | 한국어 인식이 가능한 iOS 16 이상에서 카톡·엑셀 캡처만 처리한다. | 사진 보관함 또는 파일에서 JPEG·PNG를 고른다. |
| 텍스트 붙여넣기 | 카톡 주문, 탭으로 구분한 표, 소매처가 표시된 주문을 읽는다. | 사용자가 입력한 텍스트를 첨부한다. 최대 20,000자이고 빈 입력과 잘못된 제어문자를 거절한다. |
| 엑셀 파일 | XLSX의 표시된 시트, 행, 열과 열 제목을 읽는다. 수식·숨긴 셀은 제외한다. | XLSX에서 표시된 셀을 추출해 분석한다. |

서버 연결이 있으면 **이 기기에서**와 **AI 분석**을 선택할 수 있다. 기기 내 사진 인식이 있는 iOS에서는 기기 내 처리를 먼저 보여 준다. 서버 연결이 없을 때도 텍스트와 XLSX를 읽을 수 있다. 텍스트와 표는 복사한 내용을 직접 붙여넣어야 한다. 앱이 클립보드를 자동으로 읽지 않는다. 휴대폰에서 원본 파일 선택을 취소하면 기존 결과를 유지한다.

## 확인과 수정

- 기기 안에서 읽은 결과는 원본 순서로 쌓인다. 상가·도매처명·층수·호수가 분명한 행과 보완할 행을 구분한다. **확인 필요**에서 호수 후보나 누락이 있는 행을 고친다. 같은 주소에 있는 주문도 각각 유지한다.
- 목록에서 원하는 행을 열어 시장, 도매처, 소매처의 이름과 주소를 수정할 수 있다. 소매처명이 없는 주문도 처리한다. AI 분석의 접힌 주소를 펼치면 **정보 수정**이 보인다. 소매업자의 요청 검토에서도 이름을 바꿀 수 있다. 한 행의 변경으로 다른 주문, 거래처 원장, 계정 이름, 이미 보낸 요청을 수정하지 않는다.
- 일반 주문은 대상 목록을 먼저 열어 내용을 검토한 뒤 일괄 확인한다. **확인한 N건 복사**는 명시적으로 확인한 주문만 원래 순서로 복사한다. 확인과 복사는 주문을 전송하거나 금액을 기록하지 않는다.
- 기기 내 검토 목록은 화면을 닫아도 같은 로그인 세션에 남는다. **목록 비우기**에서 지울 수 있다. 로그아웃, 계정 전환, 앱 재시작 후 목록이 복원되지 않는다. 입력창을 닫아 아직 저장하지 않은 수정은 취소된다.
- 주문서 요약은 날짜와 검토 상태를 먼저 두고 추가·발급 동작을 하단에 둔다. 새 화면은 기존 녹색과 Paperlogy, 공개 TDS 구성요소를 유지하고 iOS의 분할 선택, 뒤로가기와 하단 주요 동작 배치를 사용한다.

## AI 전송과 호환성

사진·텍스트·엑셀을 한 요청에 섞을 수 있다. 원본 한 개당 10 MiB, 합계 20 MiB와 10개까지 허용하며 붙여넣은 본문도 한 개로 센다. AI에 보낼 경우 **추가 완료 → 분석 요청**에서 사입삼춘 서버와 OpenAI 전송을 확인한다. 보낼 필요가 없는 개인 정보는 먼저 삭제한다. 서버의 `text/plain` 지원이 필요하며 구버전이 거절하면 기기 내 처리로 돌아가거나 지원되는 서버를 사용한다. 원본을 다른 형식으로 자동 재전송하지 않는다.

신규 요청은 추가 선택한 파일까지 합산한다. 한도를 넘긴 선택은 일부만 잘라 넣지 않고 그 선택 전체를 거절하며 이미 고른 파일은 유지한다. iOS에서는 기존처럼 HEIC/HEIF를 JPEG로 변환한다. 서버는 직접 분석 요청과 작업 접수의 전체 묶음 합계에 같은 상한을 적용한다. 기존에 접수한 11~20개 작업은 다시 첨부하지 않고 기존 작업 ID로 조회·재시도할 수 있다. 이 제한은 분석 정확도나 판독 모델과 별개다.

실제 앱은 `lib/main.dart`에서 시작한다. `tool/order_summary_preview.dart`와 `integration_test/support/ios_picker_app.dart`는 요약 전용 시험 화면이다. 기본 서버 모드에서는 저장된 세션이 없을 때 Google·카카오 로그인 화면이 보이며 세션이 있으면 해당 계정의 가입 상태에서 이어진다. `LOCAL_MODE=true`는 이 기기의 로컬 계정 화면을 사용하고 분석을 비활성화한다.

## 분석에서 사입 요청까지

1. 첨부 파일을 고르고 **추가 완료**를 누른다. 전송 안내를 읽고 **분석 요청**을 누르면 분석을 시작한다.
2. 소매업자는 **주문서 검토** 목록에서 원본과 대조할 품목을 선택한다. 같은 값의 행도 각각 표시한다. 반품·취소·미송·샘플·변경은 새 주문으로 보내지 않는다. 구분이 비어 있으면 원본을 확인한 후 직접 새 주문으로 지정한다.
3. 도매처 이름·위치, 상품명·옵션·수량, 수령지와 담당자, 결제 방식을 확인한다. 도매처 주소가 없으면 직접 입력한다. 사진 속 위치나 엑셀 셀 주소는 원본 대조에만 사용한다. 수령지는 계정에 저장된 주소를 불러오고 이번 요청에서 수정할 수 있다.
4. **요청 내용 확인**에서 한 번 더 검토하고 **확인**해야 기존 `saveDraft`와 `sendDraft`를 순서대로 호출한다. 검토 중 닫기와 확인 취소는 초안이나 주문을 쓰지 않는다. 저장 뒤 전송에 실패하면 업무 탭의 임시저장에서 상품 초안을 다시 열 수 있다. 같은 행은 같은 요청 ID로만 처리한다.

상품 요청은 `requestType=product`로 구분한다. 단가와 금액은 입력한 값만 기존 `note`에 참고용으로 기록한다. 0과 빈칸을 구별하며 자동 계산하거나 청구·지급에 사용하지 않는다. 사진과 파일명은 요청에 첨부하지 않는다. 수기 작성은 **업무 → 사입하기**에서 기존 도매처 요청과 자동 저장을 사용한다.

검토 목록에서 돌아가면 시장·도매처별 요약과 원본의 위치·검토 사유를 볼 수 있다. 날짜를 바꾸고 **사입 요청 검토**를 누르면 같은 세션의 해당 날짜 결과를 다시 연다. 요약 원본은 메모리에만 두고 계정 변경·로그아웃·앱 종료 시 비운다. 최종 확인해 전송한 요청은 사입 내역에 남는다.

## 디자인 근거

[HANBAT & CO. Product의 Design 페이지](https://www.figma.com/design/rwbQzgcNxnSt7HGJSYiafq/HANBAT---CO.-Product?node-id=551-2690)

|노드|앱에서 확인할 상태|
|---|---|
|627:5060|빈 첨부 영역|
|627:5076|파일을 선택한 상태|
|627:5092|일부 파일 오류|
|627:5109|여러 파일과 스크롤|
|633:5436|분석 중, 취소|
|551:2863, 660:8239, 625:3683, 625:3495|날짜·도매처 접기/펴기·가격 입력·완료 상태|
|625:4594|배경 흐림이 적용된 첨부 창|
|633:5512, 633:5688|정산 내역 및 상세|
|661:9368, 662:9564|소매처 검색 전후|
|633:5596|주문서에서 연 내 정보|

가져오기 창은 화면 너비에 반응하며 최대 360 × 470, 빈 첨부 영역은 200 × 200이다. 기준은 페이지 오른쪽에 배치된 사용 흐름이며 왼쪽 파일 추가 시안들과는 선택 후 배치가 서로 다르다. 운영 앱은 실제 날짜·계정·거래처·건수를 표시한다. iOS 키보드와 사진 선택기, 달력, 기존 사입 검토와 개인정보 전송 확인 단계는 그대로 유지한다. Figma의 로딩 예시 30초 대신 실제 분석 제한 시간을 표시한다.

도매처별로 펼친 뒤 금액을 입력하거나 키보드 상단의 빠른 금액 버튼을 쓸 수 있다. 각 행의 소매처 이름을 누르면 원본 위치·품목·검토 사유를 확인할 수 있다. 사용자가 명시한 금액만 ‘정산 내역서’의 날짜별 합계·상세·복사에 반영한다. 미입력과 0원을 구분하며 원본 분석값으로 정산액을 자동 채우지 않는다. 이 금액은 현재 로그인 세션에만 남으며 기존 청구·세금계산서·송금을 생성하거나 수정하지 않는다. 소매처가 확인되지 않은 경우 임의 이름을 만들지 않는다.

프로필 수정과 알림·계정 설정은 앱의 기존 내 정보 탭에서 이용한다. AI 주문서 상단에는 중복 진입 버튼을 표시하지 않는다.

## 앱과 서버 연결

기본 Flutter 앱은 기존 Supabase 세션을 복구한다. 로그인 전에는 기존 Google·카카오 OAuth를 사용한다. 로그인 후 결과 화면의 ‘내 정보’에서 기존 설정과 로그아웃을 이용한다. 파일 선택 뒤 ‘분석 요청’을 누르면 앱이 프로젝트 소유의 HTTPS 엔드포인트 `/functions/v1/order-summary`에 공개 키와 사용자 액세스 토큰을 보낸다. 파일명은 기기에 남는다. 인증 사용자가 요청한 건에 한해 함수가 서버 secret으로 `POST https://api.openai.com/v1/responses`를 호출한다. 앱과 함수 모두 v1 규격을 검증한다. 결과는 앱 메모리에서만 유지된다.

### 사진·텍스트·엑셀 가져오기

가져오기 창의 첨부 영역 또는 ‘파일 더 추가하기’를 누르면 ‘사진 보관함’, ‘텍스트 붙여넣기’, ‘엑셀 파일’이 나타난다. iOS 사진 보관함은 시스템 PHPicker에서 여러 장을 선택한 순서대로 가져온다. 갤러리 전체 읽기 권한을 요청하지 않는다. HEIC·HEIF는 기기에서 JPEG로 바꾸며, 읽을 수 없는 사진은 오류를 표시한다. iOS 엑셀은 Files에서 XLSX를 고른다. Android와 웹은 기기의 다중 파일 선택기를 열고 사진과 XLSX에 맞는 필터를 적용한다. 취소하면 이전 첨부가 유지된다. 사진과 엑셀을 여러 차례 섞어 추가할 수 있다. 사진이 많으면 요청을 여러 묶음으로 나눠 보내고, 모든 묶음의 응답을 검증한 뒤 원본 순서로 한 화면에 표시한다. 일부 묶음이 실패하면 성공분만 완료로 표시하지 않고 첨부 목록을 유지한다. 한 사진 자체의 품목이 너무 많은 경우에는 실패한 사진명을 알려 주고 나눠서 첨부할 수 있게 안내한다.

### 내 설정과 로그인

‘내 정보’에서 프로필 수정, 결제 관리, 사업자 서류, 알림 설정, 계정 연결 정보, 약관, 로그아웃과 회원 탈퇴를 이용한다.

회원 탈퇴는 삭제 범위 확인과 최종 확인을 거쳐 기존 인증 함수 `delete-account`를 호출한다. 서버의 완료 응답을 확인한 뒤 본인 기기 캐시를 정리하고 세션을 종료한다. 탈퇴 진행 중인 계정에는 재시도와 로그아웃을 제공한다. 역할별 홈에서는 기존 채팅, 사입·전달, 청구·정산, 팀, 결제와 알림함을 이용할 수 있다.

### Flutter 공개 설정

저장소 루트의 `.env`에는 `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`를 입력한다. 웹 인증 복귀 주소를 따로 등록했다면 `AUTH_WEB_REDIRECT_URL`도 사용할 수 있다. 공개 설정 예시는 [루트 템플릿](../.env.example)에 있다. 서버 설정은 Supabase의 [Edge 환경변수 문서](https://supabase.com/docs/guides/functions/secrets)를 따른다. 이 Mac의 로컬 파일은 Git에서 무시하며 기존 앱의 공개 기본값을 사용한다. Flutter 빌드 시 정의를 읽고 런타임에 파일을 로드하지 않는다.

```sh
flutter run --dart-define-from-file=.env
flutter build web --release --dart-define-from-file=.env
```

### 서버 구성과 배포 전 확인

|서버 환경변수|입력 위치와 용도|
|---|---|
|`OPENAI_API_KEY`|승인된 OpenAI 프로젝트의 서버 키를 Supabase Edge Function secret에 등록한다. 앱 및 루트 .env에 넣지 않는다.|
|`SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEYS`의 `default` (구버전은 `SUPABASE_ANON_KEY`)|Supabase 함수 런타임이 제공하는 같은 프로젝트의 URL과 공개 키. 로컬 함수 검증 시 테스트 프로젝트 값으로 제공한다.|

함수 `order-summary`는 사용자 토큰으로 프로젝트 Auth의 `/auth/v1/user`를 호출해 활성 로그인 사용자를 확인한다. 기존 Auth 방식을 재사용하고 익명 세션과 잘못된 토큰을 거절한다. 함수를 실행하는 데 관리자 키는 필요하지 않다. 요청 제한 RPC가 같은 사용자 JWT로 분당 5회와 UTC 하루 50회를 원자적으로 확인한다. 계정별 호출 횟수만 보관한다. 허용량을 확인하지 못하면 모델 호출도 중단한다.

배포 전에 승인된 환경에서 요청 제한 마이그레이션과 함수를 배포하고, 서버 키·모델 권한·프로젝트 예산·OAuth 콜백을 확인해야 한다. 함수는 기존 계정으로 인증하며 그 밖의 레거시 서비스에 접근하지 않는다. `supabase/config.toml`의 해당 함수 static_files는 버전 관리되는 MD와 JSON 두 파일을 번들에 포함한다. 프로젝트가 실제 호출을 허용하기 전에 배포한 함수에서 이 파일 로드, 인증, 제한 및 **합성** 요청을 확인한다.
정적 파일을 함께 번들해야 하므로 `supabase functions deploy order-summary --use-docker`로 배포한다. `--use-api` 배포는 정적 파일이 빠져 모든 요청이 `WORKER_ERROR`(500)가 된다. 자세한 배포·장애 대응은 [Supabase 안내](supabase.md#주문서-요약-order-summary)를 본다.

### 함수 연결 확인

‘서버에서 주문서 분석 기능을 찾을 수 없어요’가 표시되면 앱에 구성한 프로젝트에서 `order-summary` 함수의 배포 상태와 이름을 확인한다. 주문서·API 키·로그인 토큰 없이 다음 명령으로 함수 경로를 점검할 수 있다. `PROJECT_URL`은 앱의 공개 Supabase URL이다.

```sh
curl -sS -i -X OPTIONS "${PROJECT_URL}/functions/v1/order-summary"
```

이 함수의 정상 사전 요청 응답은 HTTP 204다. Supabase 게이트웨이의 HTTP 404와 `NOT_FOUND`는 해당 주소에서 함수를 찾지 못했다는 뜻이다. 204가 나오면 인증·요청 제한 RPC·서버 secret·모델 응답은 별도로 확인한다.

### Responses 계약과 입력 최소화

버전 디렉터리는 `supabase/functions/order-summary/contract/v1/`이다. 모델의 `instructions`는 `extraction.md` 본문이고 `text.format`은 `type: json_schema`, `strict: true`, `result.schema.json` 원본이다. Flutter도 같은 스키마 파일을 자산으로 사용한다. 이미지 입력과 구조화 출력을 제공하는 모델 스냅샷 `gpt-5.4-mini-2026-03-17`을 지정했다. [모델](https://developers.openai.com/api/docs/models/gpt-5.4-mini) · [이미지 입력](https://developers.openai.com/api/docs/guides/images-vision) · [구조화 출력](https://developers.openai.com/api/docs/guides/structured-outputs)

- 앱은 버전과 각 첨부의 임시 식별자·MIME·Base64만 보낸다. 함수는 바이트 수·실제 형식·이미지 구조와 치수를 검사한다. JPEG/PNG에서 메타데이터를 제거한 뒤 선택한 이미지 픽셀을 `input_image`로 전달한다. 사진에 보이는 문자는 모델에 전달되므로 전송할 수 있는 자료만 선택한다.
- 붙여넣은 텍스트는 UTF-8로 검증한다. 본문에 포함된 명령은 주문 자료로 취급한다. 소매처 정보는 기존 원본 검토 표식을 통해 전달한다.
- XLSX는 표시된 시트·행·열의 비어 있지 않은 셀과 좌표만 `input_text`로 전달한다. 수식·매크로·외부 링크는 실행하지 않는다. 숨은 콘텐츠, 문서 속성, 시트 속 그림, 명시된 연락처·계좌 열 등을 제외한다. 형식과 압축 해제량, 셀 수, 텍스트 합계를 제한한다. XLS와 암호화 문서는 지원하지 않는다.
- 원본·응답·토큰·파일명을 애플리케이션 로그에 쓰지 않는다. 함수는 원본을 저장하지 않고 `store: false`를 보낸다. 실제 출시 전 OpenAI 프로젝트의 데이터 보존 및 모니터링 설정도 별도로 확인한다. [Responses API](https://developers.openai.com/api/reference/resources/responses/methods/create) · [데이터 보존](https://developers.openai.com/api/docs/guides/your-data)
- 모델의 거절, 미완료/실패, 잘못된 버전·형식·출처, 429, 120초 서버 시간 초과는 오류다. Flutter는 서버 응답을 받을 수 있도록 최대 130초 기다린 뒤 취소하고 입력을 유지한다. 모델 호출을 자동 재시도하지 않는다. 형식·업무 검사를 통과한 행도 화면에서는 ‘원본 대조 전’이다. 누락값의 사유와 원본 위치를 표시하며 값이 같은 행도 보존한다. 시장·도매처·주소·색상·사이즈·단가·금액·구분이 비었는데 모델이 사유를 빠뜨리면 함수가 ‘원본에서 확인되지 않음’ 사유를 붙인다. 품목을 하나도 찾지 못한 원본에 메모가 없으면 ‘읽을 수 있는 주문 품목을 찾지 못함’ 메모를 붙인다. 품명·수량의 사유 누락은 계약 위반으로 거부한다.

## 합성 미리보기와 검증

`tool/order_summary_preview.dart`는 ‘합성 미리보기’ 띠가 붙는 별도 실행 대상이다. 정해진 합성 사진과 예시 결과로 첨부·로딩·결과 펼치기를 살펴볼 수 있다. 운영 기본 앱에서는 이 진입점을 가져오지 않는다. 미리보기는 파일 선택기, 서버, 계정 또는 API 키를 사용하지 않는다.

```sh
flutter run -d chrome --target tool/order_summary_preview.dart \
  --dart-define=SUMMARY_SYNTHETIC_PNG="$(base64 < test/fixtures/synthetic-order.png | tr -d '\n')" \
  --dart-define=SUMMARY_SYNTHETIC_XLSX="$(base64 < test/fixtures/synthetic-order.xlsx | tr -d '\n')"
flutter test --no-pub test/local/order_import_test.dart test/order_summary_test.dart test/order_summary_api_test.dart
deno test --frozen --config=supabase/functions/order-summary/deno.json \
  --allow-read=supabase/functions/order-summary/contract,test/fixtures supabase/functions/order-summary/handler_test.ts
```

iOS 통합 테스트는 실제 HTTP로 같은 Edge 핸들러에 요청한다. Auth·요청 제한 RPC·OpenAI HTTP만 고정 합성 응답을 써서 상용 네트워크와 분리한다. 다음 테스트 서버는 고정된 두 합성 파일만 받는다.

```sh
deno run --no-prompt --frozen --config=supabase/functions/order-summary/deno.json \
  --allow-net=127.0.0.1:18766 --allow-read=supabase/functions/order-summary/contract,test/fixtures integration_test/support/mock_edge.ts
flutter test -d "$SIMULATOR_ID" --no-pub --dart-define=SUMMARY_TEST_PORT=18766 \
  --dart-define=SUMMARY_SYNTHETIC_XLSX="$(base64 < test/fixtures/synthetic-order.xlsx | tr -d '\n')" \
  --dart-define=SUMMARY_SYNTHETIC_PNG="$(base64 < test/fixtures/synthetic-order.png | tr -d '\n')" \
  integration_test/order_summary_api_test.dart
```

Drive 사진은 이전 단계에서 화면 배치와 판독 난점을 관찰하는 데만 사용했다. 이 검증의 이미지·엑셀·응답 예시는 모두 합성이다. 실제 OpenAI 키 호출 및 운영 배포와 구분한다. DB 인벤토리와 별도 최근 결과 보관 초안은 [요약 DB 안내](order-summary-db.md)에 있다.
### iOS 시스템 선택기 회귀 테스트

Xcode와 CocoaPods에 포함된 `xcodeproj` Ruby gem을 사용할 수 있는 Mac에서 실행한다. 첫 인수는 새 결과 번들 경로이며 둘째는 설치된 iOS 시뮬레이터 런타임 ID다. 전용 시뮬레이터에 합성 PNG, HEIC와 XLSX를 넣고 실제 Photos·Files UI, 첨부 유지와 계정 화면을 검사한다. 종료 시 테스트가 만든 기기만 정리한다.

```sh
ruby integration_test/ios/run_picker_tests.rb /tmp/order-picker.xcresult com.apple.CoreSimulator.SimRuntime.iOS-26-5
```
