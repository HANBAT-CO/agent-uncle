# 사입 주문서 요약

기본 진입점 `lib/main.dart`는 `LocalBootstrap`에서 세션을 복구하고 역할별 홈을 연다. 홈 상단에서 **AI 주문서**를 누르면 카톡 캡처(JPEG/PNG)와 엑셀(XLSX)을 한 번에 최대 20개까지 선택하고 삭제하거나 추가할 수 있다. 파일당 10 MiB, 전체 20 MiB까지 처리한다. 로그인과 역할 선택, 가입, 이용 안내는 기존 앱과 동일하다. 두 역할 모두 가입 후에 분석할 수 있고 소매업자만 사입 요청을 보낼 수 있다.

실제 앱은 `lib/main.dart`에서 시작한다. `tool/order_summary_preview.dart`와 `integration_test/support/ios_picker_app.dart`는 요약 전용 시험 화면이다. 기본 서버 모드에서는 저장된 세션이 없을 때 Google·카카오 로그인 화면이 보이며 세션이 있으면 해당 계정의 가입 상태에서 이어진다. `LOCAL_MODE=true`는 이 기기의 로컬 계정 화면을 사용하고 분석을 비활성화한다.

## 분석에서 사입 요청까지

1. 첨부 파일을 고르고 **추가 완료**를 누른다. 여러 장에 걸쳐 대화가 이어지면 **이어지는 자료라 한 번에 분석**을 선택한다. 전송 범위와 분석 횟수를 확인하고 **분석 요청**을 누른다.
2. 사진이나 엑셀이 여러 개면 기본적으로 선택 순서대로 2~4묶음으로 나눠 한 묶음씩 보낸다. 사진 12장은 3장씩 네 번 처리한다. 한 번에 분석을 선택하거나 파일이 하나면 한 번만 보낸다. 각 요청과 사용자가 시작한 재시도는 서버 사용 한도에 각각 반영된다.
3. 첫 묶음이 검증되면 결과 화면에서 처리한 파일 수와 발견한 도매처 건수를 보여준다. 판독 가능한 도매처가 없는 파일은 진행률에만 반영하고 사유를 표시한다. 소매업자는 **완료된 주문 먼저 검토**를 눌러 다음 묶음이 도착하는 동안 먼저 확인한 도매처를 수정할 수 있다. 한 번에 분석한 결과는 기존처럼 바로 검토 목록으로 열린다.
4. **주문서 검토**에는 새 결과가 뒤에 추가된다. 시장·도매처·주소, 원본 위치와 확인할 부분을 한 행씩 대조한다. 사진 속 위치나 엑셀 좌표는 점포 주소로 사용하지 않는다. 상호와 주소가 반복되어도 원본 행은 각각 보존한다. 다른 묶음과 시장·상호·주소 세 값이 모두 일치하면 양쪽에 겹침 확인 표시를 붙인다. 비교할 때는 공백과 영문 대소문자 차이를 무시한다.
5. 담당자와 결제 방식, 수령 정보를 확인한다. **요청 내용 확인**에서 **확인**해야 기존 `saveDraft`와 `sendDraft`를 순서대로 호출한다. 확인창이 열린 뒤 겹침이 새로 발견되면 원본을 다시 확인한다. 이미 전송한 행은 같은 요청 ID로 다시 열리며, 중복 가능성이 있어도 별도 행을 자동 삭제하거나 전송을 취소하지 않는다.

AI 주문서는 `requestType=wholesaler`로 도매처 단위의 사입 요청을 만든다. 사진·파일명은 요청에 첨부하지 않으며 표시한 도매처 이외의 거래 정보는 AI가 추출하지 않는다. **업무 → 사입하기**의 수기 작성과 과거 상품형 요청 기록을 그대로 사용할 수 있다.

### 중단과 재시도

- 첫 묶음에 오류가 생기면 첨부 목록에서 오류를 확인하고 파일을 수정할 수 있다. 이후 묶음이 실패하면 그 자리에서 멈춘다. **다시 시도**를 누르면 실패한 묶음부터 이어서 보내며, 성공한 파일은 다시 보내지 않는다. 묶음마다 서버 120초, 앱 130초의 제한을 적용한다.
- **남은 분석 중단**을 누르거나 요약 화면을 닫으면 진행 중인 요청을 취소하고 남은 파일을 해제한다. 이미 전달된 외부 요청 자체는 실행됐을 수 있다. 늦게 도착하는 응답은 반영하지 않는다. 검토·편집 화면을 열어 두는 동안에는 분석이 계속된다. 앱을 종료한 뒤 이어지는 서버 작업은 없다.
- 완료한 결과와 수정 중인 도매처는 같은 로그인 세션의 메모리에만 둔다. 날짜를 선택하고 **사입 요청 검토**를 누르면 그 날짜의 결과를 열 수 있다. 계정 변경·로그아웃·앱 종료 시 분석 기록이 사라진다. 최종 확인 후 저장한 요청은 사입 내역에 남으며 전송이 실패한 초안은 업무 탭에서 확인할 수 있다.

## 디자인 근거

[HANBAT & CO. Product의 Design 페이지](https://www.figma.com/design/rwbQzgcNxnSt7HGJSYiafq/HANBAT---CO.-Product?node-id=551-2690)

|노드|앱에서 확인할 상태|
|---|---|
|627:5060|빈 첨부 영역|
|627:5076|파일을 선택한 상태|
|627:5092|일부 파일 오류|
|627:5109|여러 파일과 스크롤|
|633:5436|분석 중, 취소|
|625:3495|날짜별 결과, 시장·도매처 접기/펼치기 및 추가|

360 × 780 기준에서 가져오기 창은 296 × 440, 첨부 영역은 200 × 200이다. 기존 요약 화면의 이미지는 `assets/icons`와 `assets/images`에 있다. 홈과 검토 화면은 앱 공용 TDS 컴포넌트를 사용한다. 결과 화면 오른쪽 위 **내 정보**는 기존 앱의 내 정보 탭을 연다. 시각·날짜와 행 수는 실제 제출 상태를 따라간다. 파일 선택기와 달력은 OS 및 Flutter 기본 UI를 사용한다.

## 앱과 서버 연결

기본 Flutter 앱은 기존 Supabase 세션을 복구한다. 로그인 전에는 기존 Google·카카오 OAuth를 사용한다. 로그인 후 결과 화면의 ‘내 정보’에서 기존 설정과 로그아웃을 이용한다. 파일 선택 뒤 ‘분석 요청’을 누르면 앱이 프로젝트 소유의 HTTPS 엔드포인트 `/functions/v1/order-summary`에 공개 키와 사용자 액세스 토큰을 보낸다. 파일명은 기기에 남는다. 인증 사용자가 요청한 건에 한해 함수가 서버 secret으로 `POST https://api.openai.com/v1/responses`를 호출한다. 앱과 함수 모두 v2 규격을 검증한다. 결과는 앱 메모리에서만 유지된다.

### 사진과 엑셀 가져오기

가져오기 창의 첨부 영역 또는 ‘파일 더 추가하기’를 누르면 ‘사진 보관함’과 ‘엑셀 파일’이 나타난다. iOS 사진 보관함은 시스템 PHPicker에서 여러 장을 선택한 순서대로 가져온다. 갤러리 전체 읽기 권한을 요청하지 않는다. HEIC·HEIF는 기기에서 JPEG로 바꾸며, 읽을 수 없는 사진은 오류를 표시한다. iOS 엑셀은 Files에서 XLSX를 고른다. Android와 웹은 기기의 다중 파일 선택기를 열고 사진과 XLSX에 맞는 필터를 적용한다. 취소하면 이전 첨부가 유지된다. 사진과 엑셀을 여러 차례 섞어 추가할 수 있다.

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

앱과 서버가 함께 사용하는 규격은 `order-summary.v2`다. 한 행에 `market`, `vendor`, `address`와 원본 식별자 `source_id`, 원본 위치 `location`, 확인 사유 `review`만 허용한다. 이외의 열은 빈 값으로도 허용하지 않는다. 앱과 서버의 규격이 다르면 409로 응답하므로 두 구성 요소를 함께 업데이트하고 이전 버전으로 복구할 때도 두 구성 요소를 함께 되돌린다. 별도 Transformer 검토의 읽기 전용 응답 안에서도 같은 v2 주문서 규격을 사용한다. 이 검토의 사진 제한과 확인표는 유지하며, 일반 주문서의 분할 전송을 적용하지 않는다.

버전 디렉터리는 `supabase/functions/order-summary/contract/v2/`이다. 모델의 `instructions`는 `extraction.md` 본문이고 `text.format`은 `type: json_schema`, `strict: true`, `result.schema.json` 원본이다. Flutter도 같은 스키마 파일을 자산으로 사용한다. 이미지 입력과 구조화 출력을 제공하는 모델 스냅샷 `gpt-5.4-mini-2026-03-17`을 지정했다. [모델](https://developers.openai.com/api/docs/models/gpt-5.4-mini) · [이미지 입력](https://developers.openai.com/api/docs/guides/images-vision) · [구조화 출력](https://developers.openai.com/api/docs/guides/structured-outputs)

- 앱은 버전과 각 첨부의 임시 식별자·MIME·Base64만 보낸다. 함수는 바이트 수·실제 형식·이미지 구조와 치수를 검사한다. JPEG/PNG에서 메타데이터를 제거한 뒤 선택한 이미지 픽셀을 `input_image`로 전달한다. 사진에 보이는 문자는 모델에 전달되므로 전송할 수 있는 자료만 선택한다.
- XLSX는 표시된 시트·행·열의 비어 있지 않은 셀과 좌표만 `input_text`로 전달한다. 수식·매크로·외부 링크는 실행하지 않는다. 숨은 콘텐츠, 문서 속성, 시트 속 그림, 명시된 연락처·계좌 열 등을 제외한다. 표 머리글이 명확하면 상품명·색상·사이즈·수량·단가·금액·구분 열도 제외하고 원본의 셀 좌표는 유지한다. 형식과 압축 해제량, 셀 수, 텍스트 합계를 제한한다. XLS와 암호화 문서는 지원하지 않는다.
- 원본·응답·토큰·파일명을 애플리케이션 로그에 쓰지 않는다. 함수는 원본을 저장하지 않고 `store: false`를 보낸다. 실제 출시 전 OpenAI 프로젝트의 데이터 보존 및 모니터링 설정도 별도로 확인한다. [Responses API](https://developers.openai.com/api/reference/resources/responses/methods/create) · [데이터 보존](https://developers.openai.com/api/docs/guides/your-data)
- 모델의 거절, 미완료/실패, 잘못된 버전·형식·출처, 429, 120초 서버 시간 초과는 오류다. Flutter는 서버 응답을 받을 수 있도록 최대 130초 기다린 뒤 취소하고 입력을 유지한다. 모델 호출을 자동 재시도하지 않는다. 형식·업무 검사를 통과한 행도 화면에서는 ‘원본 대조 전’이다. 누락값의 사유와 원본 위치를 표시하며 값이 같은 행도 보존한다. 시장·도매처·주소가 일부 비어 있고 모델이 사유를 생략하면 서버가 ‘원본에서 확인되지 않음’을 붙인다. 세 값이 모두 없는 행은 거부한다. 도매처가 하나도 없는 원본에 메모가 없으면 ‘읽을 수 있는 도매처 정보를 찾지 못함’을 표시한다.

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
