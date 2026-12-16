# 사입 주문서 모델 비교 (로컬)

운영 Edge 진입점은 설정이나 HTTP 요청 필드로 모델을 고르지 않는다.
기존 기본값은 `gpt-5.4-mini-2026-03-17`이다. 코드 안의
`compareSyntheticOrderModels`만 별도 처리기로 두 모델을 구성한다.
`gpt-6.1-terra` 비교에는 `reasoning.effort: low`를 명시한다.
[OpenAI 모델 문서](https://developers.openai.com/api/docs/models/gpt-6.1-terra)에서
이미지 입력, Responses 및 Structured Outputs 지원을 확인했다.

두 경로에 같은 합성 사진 2장(총 27행), 같은 지시문, 엄격한 주문서 스키마와
12,000 출력 토큰 한도를 사용한다. 품목·색상·사이즈·원본을 기준으로 행을
다중집합으로 비교하고, 누락/추가 행, 수량, 단가, 수량·단가 동시 일치를 별도로
집계한다. 같은 행도 각각 세며, 확인하지 못한 값과 숫자 0은 구분한다.
동일 품목 행의 개별 위치까지 맞췄는지는 이 점수에 포함하지 않는다.
요청 실패·규격 위반은 점수를 산출하지 않는다.

```sh
deno test --cached-only --config supabase/functions/order-summary/deno.json \
  --allow-read supabase/functions/order-summary/comparison_test.ts
```

테스트의 답변은 가짜이며 두 모델의 실제 정확도나 지연 시간을 뜻하지 않는다.
비교 모듈 자체는 네트워크나 비밀키를 읽지 않는다. 실제 합성 사진을 모델에
보내는 유료 평가 또는 운영 모델 교체는 별도 승인과 비용 확인이 필요하다.
