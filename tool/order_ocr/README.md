# 주문서 OCR 독립 검증

macOS에서 저장소 루트 기준으로 실행합니다.

```sh
swift tool/order_ocr/vision_synthetic.swift
```

Apple Vision이 실제 픽셀에서 텍스트를 인식하고, 줄의 좌표를 사용해 화면 위에서 아래로 정렬합니다. 스크립트가 밝은 테마·어두운 테마에 한글·영문 상가명과 합성 주소를 직접 그립니다. 파일이나 API를 입력받지 않으며 주소 원문, 사용자 이미지, 고객 정보는 출력하거나 전송하지 않습니다. 앱의 운영 경로에는 연결하지 않았습니다.

| 합성 세트 | 예정 주소 | 일치 | 누락 | 예상 밖/중복 | 순서 오류 사진 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 12장 × 25행 | 300 | 300 | 0 | 0 | 0 |
| 17장 × 25행 | 425 | 425 | 0 | 0 | 0 |

위는 12장 결과를 포함하는 17장 픽셀 테스트이며, 주소 토큰만 확인합니다. OCR 기준 중앙·95백분위 시간도 화면별로 출력합니다. 합성 글꼴과 일정한 간격에서 얻은 결과라 원본 카톡·저해상도·잘림·겹침·개인정보 가림 또는 실제 품목·가격·수량·상가 매핑 정확도를 의미하지 않습니다. 별도로 앱/서버 모의 테스트는 12장×25행, 17장×20·30행, 여러 상가가 섞인 25주소, 잘못된 재판독 및 동일 수량의 다른 호수를 검사합니다.

## 운영 적용 기준

1. 이미지마다 독립적인 OCR 후보 줄, 좌표, 신뢰도, 출처 ID를 만들고, 모델은 후보를 업무·상가·도매처·품목에 해석해 연결합니다. OCR 및 모델이 서로 다른 근거를 내면 재판독하거나 확인을 요청합니다.
2. 원본에 보이는 후보 줄마다 해석·제외 사유를 기록합니다. 여러 사진에 같은 주소가 있는 것만으로 삭제하지 않습니다. 동일 말풍선임이 확인되기 전에는 각 원본을 보존합니다.
3. 익명 처리한 독립 정답 세트에서 주소 및 품목 재현율/정밀도, 업무·가격·수량 오류, 겹침/잘림·판독 불가 처리, p95 지연, 처리 토큰과 비용을 비교해 도입 여부를 결정합니다. 결제 안내나 가려진 주소를 모델이 임의 생성하면 실패로 평가합니다. 로컬 비교를 먼저 하고, 승인 없는 실제 사진의 외부 전송은 하지 않습니다.

참고: [Apple Vision 텍스트 및 좌표](https://developer.apple.com/documentation/vision/locating-and-displaying-recognized-text), [Android ML Kit의 한글·좌표 OCR](https://developers.google.com/ml-kit/vision/text-recognition/v2), [Microsoft Document Intelligence 레이아웃](https://learn.microsoft.com/en-us/azure/ai-services/document-intelligence/concept-layout), [Google Document AI 평가](https://docs.cloud.google.com/document-ai/docs/evaluate), [OpenAI 구조화 출력의 한계](https://developers.openai.com/api/docs/guides/structured-outputs).
