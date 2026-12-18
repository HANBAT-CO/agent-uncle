# Transformer 내부 검토 연동

개발 빌드에서 `--dart-define=AGENT_UNCLE_TRANSFORMER_REVIEW=true`로 켜면
기존 AI 주문서 요약에 **사진으로 Transformer 검토**가 추가된다. 기존
첨부 대화상자가 먼저 열리면 닫는다. 기본 빌드, 웹, 배포 빌드에는 이 경로가
없다. 기존 주문서 첨부·요약·검토 기능과 결과·기록을 공유하지 않는다.

## 실기기 비공개 시연

기존 앱의 별도 **비공개 릴리즈 후보**는
`--target=lib/main.dart --dart-define=AGENT_UNCLE_TRANSFORMER_RELEASE_PILOT=true`로
켜고, `--dart-define=AGENT_UNCLE_TRANSFORMER_RELEASE_HOST=<비공개 Windows 호스트>`를
지정해 빌드한다. 주소와 자격 증명은 저장소에 커밋하지 않는다. 기존 로그인으로 들어가 **AI 주문서 → 동의하고 사진 선택**을
누르면, 사진 선택 시 사전에 안내된 외부 검토에 따라 Transformer 응답의
원본 근거와 서명 확인표를 검사한 뒤 동일 첨부로 Terra를 한 번만 요청한다.
확인표가 없거나 사진별 근거가 부족하면 Terra에 보내지 않는다.
사진 전체가 Windows 및 OpenAI Terra로 전달된다고 동의 전에 안내한다.
Terra API는 메타데이터를 제외한 전체 이미지의 픽셀을 받으며 자르지 않는다.
Responses 요청은 `store: false`를 지정한다. 이는 API 프로젝트의 별도
모니터링 보존 설정을 바꾸지 않는다. 결과는 주문 기록이나
발주 기능으로 전달되지 않는다.

이 후보는 앱 빌드에 데모 Bearer나 Terra API 키를 넣지 않는다.
Windows에 고정된 비공개 주소에서만 기존 앱의 인증 세션을 전달하며,
서버에 Tailnet 사용자와 해당 앱 계정 검증이 모두 준비돼 있어야 한다.
서버가 이 인증 경로를 허용하지 않으면 일반 로그인이나 다른 서버로
우회하지 않는다. 플래그가 없는 운영 빌드의 기존 주문 흐름은 유지된다.

독립 시연 화면은 네이티브 디버그 빌드의
`--target=lib/main_transformer_demo.dart`로 시작한다. 이 화면은
운영 로그인을 거치거나 실제 주문 기능을 사용하지 않는다. 기존 일반
앱은 `lib/main.dart`를 그대로 사용한다.
Android 시연은 Java 21과 Flutter SDK가 요구하는 Gradle 9.3.1로
빌드한다. 배포 검증을 건너뛰는 옵션은 사용하지 않는다.

개발 빌드에서 `AGENT_UNCLE_TRANSFORMER_DEMO_HOST`와 필요 시
`AGENT_UNCLE_TRANSFORMER_DEMO_PORT`를 지정하면, 사진을 선택하기 전에
비공개 Windows 서버 전송을 확인한다. 이 버전은 한 번에 최대 두 장만
받는다. 실기기에서 Tailscale을 켜고 허용된 같은 Tailnet에 로그인해야
한다. 목적지는 설정된 Tailnet 호스트의 HTTPS `/v1/review` 한 곳이며
프록시·리다이렉트·공개 대체 서버는 사용하지 않는다.

- 로컬 인증서가 지정되면 그 인증서만 신뢰한다. 지정하지 않는 시연
  빌드는 Tailnet 호스트의 정상 TLS 인증서를 검증한다. HTTPS 검증
  실패를 무시하거나 HTTP로 재시도하지 않는다.
- 서버와 테스트 앱은 폐기 가능한 전용 Bearer 토큰을 사용한다.
  `AGENT_UNCLE_TRANSFORMER_LOCAL_TOKEN`은 접근 제한된 일회성
  dart-define 파일로만 전달하고 공개 저장소나 상용 빌드에 넣지 않는다.
- 먼저 Transformer만 호출한다. Terra가 활성화된 경우 같은 비공개 호스트의
  `/v1/terra-review`를 별도 사용자 확인 후에만 호출한다. 모바일 앱은
  확인표와 원본 사진을 보낼 뿐, 모델 API 키를 가지지 않는다.
- 가상 응답 검증은 `AGENT_UNCLE_TRANSFORMER_TERRA_STUB=true`인 시연 빌드로
  한정한다. 앱이 요청한 모드와 서버가 반환한 모드가 일치해야 화면에
  결과가 표시된다. 모의 응답은 실제 Terra 성능으로 해석하지 않는다.

## 같은 머신에서 사진으로 검토

1. 테스트 앱과 테스트 브리지를 **같은 머신**에서 실행한다.
   브리지는 `https://127.0.0.1:18447/v1/review`만 열며 외부 호스트나 LAN에
   바인딩하지 않는다. 실물 아이폰에서는 루프백이 아이폰 자체다. Mac에서
   준비되는 경우에는 iOS 시뮬레이터로만 이 경로를 사용한다.
2. IP SAN이 `127.0.0.1`인 짧은 수명의 PEM 개발용 TLS 인증서와 키,
   그리고 `openssl rand -hex 32`로 발급한 64자리 16진 토큰을 준비한다.
   키와 토큰은 저장소에 넣지 않고 테스트 종료 시 폐기한다. 브리지에
   `AGENT_UNCLE_TRANSFORMER_LOCAL_TOKEN`을 환경 변수로 주고, Flutter에는
   같은 토큰과 PEM 파일 전체의 base64 값을 `AGENT_UNCLE_TRANSFORMER_LOCAL_CERT`
   빌드 변수로 준다. Flutter는 이 인증서만 신뢰하며 프록시와 리다이렉트를
   사용하지 않는다. 플래그는 배포 빌드에 넣지 않는다.
3. 사진 1~4장(장당 10MB 이하, 합계 12MB 이하)을 선택한다. 앱이 요청에
   파일명, 절대 경로 또는 다른 주문 정보를 추가하지 않는다. 브리지와 앱은
   사진이나 결과를 로그·파일·주문 이력에 쓰지 않는다. 응답은 입력 순번,
   원문 좌표와 미확인 상태뿐이다. 입력 순번이 맞지 않거나 주문 확정 권한
   표시가 들어간 응답은 거부한다. 파일에 EXIF가 포함되어 있으면 원본
   바이트의 일부로 루프백 연결 안에서만 전달된다.

### 실제 모델 브리지의 준비 상태

`tool/transformer_photo_bridge/bridge.py`는 다음과 같이 Windows에서 기존
가중치와 CPU 환경을 이용하는 검토용 진입점을 제공한다. 기본 앱의 모델
설정이나 서버를 바꾸지 않는다. 새로 빌드할 실기기용 주소는 제공하지 않는다.

```powershell
python -B tool/transformer_photo_bridge/bridge.py --cert <PEM> --key <PEM> --checkout <Transformer-a5a0489-checkout> --python <existing-CPU-python>
```

브리지는 체크아웃이 고정 커밋 `a5a0489fc5c982ac0d87f069f150e86ee06e9293`인지
검사하고 제공된 사진 배열을 PyTorch·ONNX 병렬 검토 루틴으로 전달한다.
검토 루틴 검증을 통과한 경우에만 `review_result.positions`로 내보낸다.
현재 고정된 연구 아티팩트는 Windows의 `D:` 경로, 체크포인트, 검증 매니페스트,
Paddle OCR 환경에 바인딩되어 있다. **Mac mini에는 이 모델 번들과 휴대용
실행기가 아직 없다.** 따라서 Mac mini에서 실제 사진을 실행한 것으로
간주하지 않는다. Mac 실행기 이식 또는 별도 승인된 개발 장비 연결이 남았다.
실사진 품질 판정은 이 연동과 별개다.

## 호환 검토 파일

**Transformer 검토 결과 열기**는 동일 버전의 안전한 좌표 JSON을 로컬에서
별도로 여는 도구다. 연구용 `evidence_entry.py export` 출력 또는 동봉한
합성 좌표 자료를 사용할 수 있다. 원본 순번은 해당 실행의 입력 순서이며
이 JSON만으로 이미지나 발신자를 인증할 수 없다. 합성용 구조 검토는 별도
표시한다. 이 작업은 주문 초안 생성, 확정, 전송 또는 배포를 하지 않는다.

## 검사

```sh
(cd tool/transformer_photo_bridge && python3 -B -m unittest -v)
flutter test --no-pub test/transformer_review_test.dart test/order_summary_test.dart test/order_summary_api_test.dart
```

Flutter 테스트는 사진 선택, 요청 제한·전송 계약, 표시 및 실패를 합성 입력으로
확인한다. Python 테스트는 실제 로컬 TLS에서 승인 및 응답 경계를 검증한다.
둘 모두 모델 가중치 구동이나 실사진 정확도 시험을 대신하지 않는다.

Windows에서는 메모리에서 합성 스크린샷 1장을 생성하고 고정된 연구 루틴으로
검토했다. 검토 위치 2개, PyTorch·ONNX 결정 일치, 실행 금지를 확인했다.
이 검사는 Flutter와 Windows 사이에 네트워크 경로를 열지 않고 모델 호출을
따로 검증한 것이며, 실제 사진과 실물 iPhone은 사용하지 않았다.

## 선택 사항: Transformer 다음 Terra 추가 검토

사진을 고르면 먼저 Transformer만 작동한다. 사진 1~2장 모두에서
검토 위치를 찾은 경우, 브리지에 별도 서명 키가 있을 때만 5분짜리 검토
확인표를 발급한다. 사진 바이트와 순서를 확인표에 묶는다. 앱에서
`AGENT_UNCLE_TRANSFORMER_TERRA_REVIEW=true`를 별도로 켜고 **Terra 추가
검토 → 외부 전송 확인**을 눌러야 한 번 전송된다. JSON을 직접 가져온
경우, 실패하거나 근거가 없는 사진, 전송 취소에는 Terra 호출이 없다.
실패해도 자동 재시도나 분할 호출은 없다.

이 단계는 지금 배포되지 않은 개발용이다. 별도로 승인된 스테이징
Supabase 프로젝트와 인증 세션을 사용한다. 운영 프로젝트에는 설정하지
않는다. 브리지와 스테이징에 같은
`TRANSFORMER_TERRA_REVIEW_RECEIPT_KEY`(별도 64자리 16진수)를 두되 앱이나
Git에는 넣지 않는다. 스테이징 운영자가 아래 항목을 모두 구성해야
`/functions/v1/transformer-terra-review`가 열리며 하나라도 빠지면
비활성이다.

- `TRANSFORMER_TERRA_REVIEW_ENABLED=true`, 허용 테스트 사용자 UUID
  `TRANSFORMER_TERRA_REVIEW_OPERATOR_ID`, 이 검증의 UUID
  `TRANSFORMER_TERRA_REVIEW_RUN_ID`.
- 별도의 서버 전용 OpenAI 키 `TRANSFORMER_TERRA_REVIEW_OPENAI_KEY`와
  스테이징 프로젝트의 Supabase 인증·서비스 역할 키. 앱은 기존 사용자
  세션만 재사용한다.
- 스테이징 프로젝트에서만 `tool/transformer_photo_bridge/staging_terra_budget.sql`
  적용. 동일 실행 ID에서 최대 2회의 시도를 원자적으로 허용하고 같은
  확인표는 한 번만 쓸 수 있다. 외부 요청 이전에 한도를 차감하므로 실패도
  시도로 센다. 같은 시험의 실행 ID를 바꿔 한도를 초기화하지 않는다.

서버가 확인표, 바이트 순서, 로그인 사용자와 한도를 검증한 뒤 기존
`ba558ec`와 동일한 Terra 모델/low 프로필을 사용한다. 내부 주문서 형식은 시장·도매처·주소와 검토 근거만 담는 `order-summary.v2`다. 비공개 검토 서버도 이 버전을 지원해야 한다.
기존 이미지 정규화·메타데이터 제거와 구조 검증을 통과한 결과를
`transformer-terra-review.v1` 읽기 전용 표시로 격리한다. 주문서에
합치거나 전송하지 않는다. 기존 운영 주문 경로의 모델은 그대로다.

현재 검증에서는 Terra와 Supabase 외부망을 호출하지 않았다. 기존 고정
Transformer 구동은 별도의 Windows 오프라인 합성 시험에서 확인했다.
실물 iPhone이나 Mac mini의 실제 모델 호출은 배포 또는 이식 후 별도
확인이 필요하다.
