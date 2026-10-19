# 청구·현장 지급 모델

현장 지급, 고객별 배분, 청구, 회수, 환급·반환을 같은 데이터 모델로 다루는 계약이다.

## 수령 후 운영 계좌 입금

소매업자의 최초 사입 신청에는 금액을 입력하지 않는다. 도매처·위치·요청 내용을 전달하며,
초안 저장·신청 전송 시 금액 필드는 저장 대상에서 제외한다. 상품값과 배송비는 사입 완료 후
사입삼촌이 청구서를 작성할 때 설정하고, 양쪽 완료 확인 이후 발행한다.

신규 입금 흐름은 **사입삼촌의 사입 완료 + 소매업자의 수령 완료 → 사입삼촌의 상품값·배송비 청구 → 운영 계좌 무통장입금 → 송금 신고 → 운영자의
실제 입금 확인 → 사입삼촌 계좌로 무통장 지급**이다. 운영 계좌는 **우리은행
1002-364-917884, 예금주 강이수**다. 앱과 서버 RPC는 은행 이체를 실행하지 않는다.

| 단계 | 소매업자 탭 | 사입삼촌 탭 |
| --- | --- | --- |
| 삼촌 수락 전 | 대기 | 사입 요청 |
| 수락 후, 양쪽 완료 확인 전 | 진행 중 | 사입 중 |
| 한쪽만 완료 확인 | 진행 중 맨 위 · 남은 확인 안내 | 사입 중 맨 위 · 남은 확인 안내 |
| 양쪽 완료 확인 후, 전액 송금 신고 전 | 수령(입금 전) | 배송 완료 |
| 연결된 모든 청구의 전액 송금 신고 후, 운영 확인 전 | 입금 완료 · 운영 확인 대기 | 배송 완료 · 운영 확인 대기 |
| 연결된 모든 청구의 실제 입금 확인 후 | 입금 완료 | 배송 완료 및 입금 완료 |

전액 신고 후에도 운영 확인 전에는 `운영 확인 대기`를 함께 표시한다. 신고만으로
실제 회수액이나 삼촌 지급 완료를 확정하지 않는다. 운영자가 신고를 반려하여 신고액이
청구액보다 작아지면 입금 전 단계로 돌아간다. 7일 경과에 따른 자동 완료는 사용하지 않는다.
미청구 배분·초안·금액 미입력·재정산이 있으면 입금 완료로 분류하지 않는다.

사입삼촌 홈에는 사입 요청·사입 중·입금완료 / 배송완료와 재확인, 청구 요약을 표시한다.
`입금완료 / 배송완료`의 분자는 운영자가 실제 입금을 확인한 주문 수, 분모는 양쪽 담당자가
완료 확인을 마친 주문 수다. 송금 신고만 남긴 주문은 분자에 포함하지 않는다.
홈 상태를 누르면 업무 탭의 해당 필터로 이동한다. `입금완료 / 배송완료`는 업무 탭의
`배송 완료`로 연결한다. 업무 탭은 `배송 완료`, `입금 완료` 순서로 표시하며, 배송 완료에는
입금 여부와 관계없이 양쪽 완료 확인된 주문이 포함된다. 업무 건수는 제목과 분리해 오른쪽에 표시한다.
공통 홈의 청구 섹션은 사입내역과 같은 탭·건수 UI를 쓰며, 탭 아래에서 같은 제목과 건수를 반복하지 않는다.
소매업자 홈 탭은 `송금 전 청구서`, `송금 완료` 순서다.
`송금 전 청구서`는 초안을 제외하고 실제 청구액보다 송금 신고액이 적은 청구서를,
`송금 완료`는 실제 청구액 이상으로 송금 신고가 끝난 청구서를 보여 준다.
사입삼촌 홈 탭은 `청구 전`, `청구 전송`, `입금 완료` 순서다.
`청구 전`은 발행 가능한 미청구 주문과 기존 청구 초안을 함께 보여 주되, 같은 주문이 주문과 초안으로 중복 노출되면 안 된다.
`청구 전송`은 발행 후 운영자의 전액 입금 확인이 남은 항목을, `입금 완료`는 실제 입금 확인이 끝난 항목을 보여 준다. 소매업자가 전액 송금 신고를 했어도 운영 확인 전에는 삼촌의 `청구 전송`에 남는다. 청구액이 0원인 발행 청구서는 추가 송금이 필요 없으므로 완료로 분류한다.
`청구 내역 모두 보기` 목록은 도매처·담당 삼촌·청구 금액·발행 날짜와 시간을 간결하게 표시하고,
사입삼촌 화면에서는 소매처도 함께 표시한다. 청구 초안은 작성 시각을 표시하며 선택 발행과 상세 수정 진입을 유지한다.
아직 청구서가 없는 주문의 금액은 최종 청구액과 구분해 기록 금액으로 표시한다.
업무 화면은 `사입 내역` 제목을 반복하지 않고, 소매업자의 `사입하기`는 최상단 `업무` 오른쪽에 배치한다.
사입내역은 업무 탭에 모으고,
양쪽 완료 확인한 위치형 주문을 누르면 상품값·배송비 청구서로 바로 연결한다.
두 완료 버튼은 누르는 순서에 관계없이 각각 담당자의 확인만 기록한다. 한쪽만 확인한 주문은
진행 중으로 남기고 목록에서 우선 표시하며, 본인의 확인이 필요한지 상대방 확인을 기다리는지 안내한다.
사입삼촌이 `사입 완료`를 누르면 요청 상세를 거치지 않고 청구서 작성 화면으로 바로 이어진다.
소매업자 수령 확인 전에도 금액을 입력·복원할 수 있지만, 청구서 확인 버튼은 양쪽 완료 확인 후 활성화된다.
소매업자는 `수령 완료` 후 청구서 대기 화면을 보며, 청구서가 발행되면 청구 상세로 갱신된다.
완료 후 목록·채팅·알림에서 같은 요청을 다시 열어도 이 청구 단계로 연결한다.
발행된 청구서에서 운영 계좌와 금액을 확인하고 실제 송금 후 신고한다.

청구서 작성·대기·발행 상세의 가장 위에는 도매처와 위치, 소매처와 담당 연락처, 수령지,
수령 날짜·시간을 표시한다. `receiptConfirmedAt`을 우선하며, 기존 주문은 `receivedAt` 또는
수령 기록 시각을 사용한다. 주문의 수정 시각을 수령 시각으로 표시하지 않는다.
각 도매처 상품값 아래에는 `+1,000`, `+5,000`, `+10,000`, `+100,000`,
배송비 아래에는 `+100`, `+500`, `+1,000` TDS 추가 버튼을 제공한다.
버튼은 해당 입력에만 누적하며, 잘못된 숫자·금액 상한 초과는 입력을 보존한 채 안내한다.
발행 결과 확인 중에는 입력과 추가 버튼을 잠가 같은 작업의 금액이 바뀌지 않도록 한다.

금액 입력 후 `청구서 확인`을 누르면 도매처·소매처 정보와 청구 요약만 있는 청구 상세를 연다.
이 단계에서는 아직 발행하지 않으며, 하단 `이전`으로 돌아가 입력한 금액을 수정할 수 있다.
`청구서 발행`을 누르면 `이대로 (소매업자 상호명)님에게 청구서를 보낼까요?`를 한 번 확인하고
발행한다. 확인창을 취소하면 청구 상세에 남고, 저장된 초안도 `이전`으로 수정한 뒤 발행할 수 있다.
발행된 청구 상세에는 별도의 문의·회수·조정·기한·환급 관리 입력란을 표시하지 않는다.
소매업자에게는 청구 요약 아래 운영 계좌의 은행·계좌번호·예금주와 송금할 금액을 추가로 표시한다.
계좌번호를 복사할 수 있고, 실제 송금 후 `송금 알림 남기기`로 운영 확인을 요청한다.
전액 송금 알림을 남긴 뒤에는 중복 입금을 막기 위한 안내를 표시한다.

신규 가입에서 두 역할 모두 은행명·계좌번호·예금주명을 입력한다. 개인 계좌는 거래처 검색,
상대 프로필과 일반 거래처 데이터에 포함하지 않는다. 운영 지급 시 사용한 수취 계좌는
비공개 감사 장부에 보존한다. 기존 계좌 미등록 회원은 프로필에서 추가 등록해야 지급받을 수 있다.

## 목적

- 현장 지급 총액과 고객별 배분을 분리해 기록한다.
- 직접 결제분은 고객 청구 원금에서 제외한다.
- 송금 알림과 실제 회수 확인을 분리한다.
- 개인 대납 반환과 팀 회수를 같은 회수 확인 안에서 중복 없이 계산한다.
- 과회수 뒤 환급 필요액과 실제 환급 완료액을 따로 추적한다.

## 컬렉션

### `fieldPayments`

현장에서 실제로 지급한 총액 기록이다.

주요 필드:
- `requestId`, `retailerId`, `uncleId`
- `teamId`, `roundId`, `wholesaler`
- `payerId`, `payeeId`
- `fundingSource`: `personal | team_fund | unknown`
- `settlementKind`: `advance | direct | review`
- `actualPaidAmount`, `cashAllocatedAmount`, `allocatedAmount`, `unallocatedAmount`
- `customerChargeAmount`, `directPaidAmount`, `supplierFeeAmount`
- `cashAllocatedAmountMissing`, `customerChargeAmountMissing`, `directPaidAmountMissing`, `supplierFeeAmountMissing`
- `allocationIds`, `invoiceId`, `reimbursementId`
- `readers`, `createdAt`, `updatedAt`, `version`

불변식:
- `actualPaidAmount` 는 0도 허용한다.
- 금액 4종(`cashAllocatedAmount`, `customerChargeAmount`, `directPaidAmount`, `supplierFeeAmount`)을 명시하면 각 `*Missing` 플래그는 모두 `false` 가 된다. 값이 0이어도 미입력이 아니다.
- `directPaidAmount <= customerChargeAmount`
- `settlementKind = direct` 이면 고객 부담액 전액이 직접 결제액이어야 한다.
- 개인 대납(`fundingSource = personal` 이고 `payerId != payeeId`)이면 `payer_reimbursement` 정산이 지급과 함께 동기화된다.

### `supplierPaymentAllocations`

하나의 `fieldPayment` 를 고객 요청별로 쪼갠 배분 단위다.

주요 필드:
- `paymentId`, `requestId`, `retailerId`, `uncleId`
- `teamId`, `roundId`, `payerId`, `payeeId`
- `cashAllocatedAmount`, `allocatedAmount`
- `customerChargeAmount`, `directPaidAmount`, `supplierFeeAmount`
- `invoiceId`, `note`, `readers`, `createdAt`, `updatedAt`, `version`

불변식:
- `allocatedAmount = cashAllocatedAmount`
- 청구 원금은 각 배분의 `customerChargeAmount - directPaidAmount` 합으로 계산된다.
- 같은 배분을 정정할 때는 `allocationId` 와 `allocationVersion` 을 함께 사용한다.
- 기존 배분의 `requestId` 는 정정으로 바꿀 수 없다.
- 발행된 청구, 공급자 환불, 이미 정산된 반환이 걸린 배분은 수정할 수 없다.

### `invoices`

소매업자에게 보내는 청구 단위다.

주요 필드:
- `retailerId`, `teamId`, `roundId`, `payeeId`
- `managerIds`, `fieldPaymentIds`, `allocationIds`, `label`
- `status`: `draft | sent | partial | collected`
- `principalAmount`, `deliveryFeeAmount`, `baseTotalAmount`
- `adjustmentTotalAmount`, `adjustedTotalAmount`
- `reportedReceiptAmount`, `confirmedReceiptAmount`, `confirmedRefundAmount`
- `pendingReceiptCount`, `pendingReceiptAmount`
- `missingAmountCount`, `needsReviewCount`
- `remainingDueAmount`, `refundRequiredAmount`
- `sentAt`, `readers`, `createdAt`, `updatedAt`, `version`

불변식:
- `principalAmount` 는 연결된 배분들의 청구 원금 합이다.
- `adjustedTotalAmount = max(baseTotalAmount + adjustmentTotalAmount, 0)`
- `remainingDueAmount = max(adjustedTotalAmount - confirmedReceiptAmount, 0)`
- `refundRequiredAmount = max(confirmedReceiptAmount - adjustedTotalAmount - confirmedRefundAmount, 0)`

### `invoiceAdjustments`

발행 후 금액 조정 이력이다.

주요 필드:
- `invoiceId`, `kind`, `amount`, `reason`
- `kind`: `charge | discount | cancel`
- 최종 금액 변경 시 `actorId`, `previousAmount`, `finalAmount`
- `readers`, `createdAt`, `updatedAt`, `version`

### `invoiceReceipts`

소매업자가 남긴 송금 알림과 확인 결과다.

주요 필드:
- `invoiceId`, `reporterId`, `paidToId`, `amount`, `note`
- `status`: `reported | confirmed | rejected`
- `reimbursementId`
- `confirmedAt`, `confirmedBy`
- `readers`, `createdAt`, `updatedAt`, `version`

불변식:
- `reported` 는 알림만 저장한다.
- `confirmed` 만 `confirmedReceiptAmount` 에 합산된다.

### `reimbursements`

개인 대납 반환, 고객 환급, 팀 회수 같은 사후 정산 단위다.

주요 필드:
- `invoiceId`, `fieldPaymentId`
- `kind`: `payer_reimbursement | customer_refund | team_recovery`
- `fromId`, `toId`
- `totalAmount`, `settledAmount`, `status`
- `settlementIds`, `settlements`
- `readers`, `createdAt`, `updatedAt`, `version`

정산 항목(`settlements`)의 `kind`:
- `manual`
- `receipt_credit`
- `supplier_refund_credit`

불변식:
- `status` 는 `open | partial | settled`
- `customer_refund` 는 청구서의 `refundRequiredAmount` 와 동기화된다.
- `confirmedRefundAmount` 는 `customer_refund` 의 실제 `settledAmount` 합이다.
- `team_recovery` 는 회수 확인 시 invoice 범위로 생성·갱신된다.

### `supplierRefunds`

공급자 환불 기록이다.

주요 필드:
- `paymentId`, `invoiceId`
- `actualRecipientId`, `reimbursementId`
- `amount`, `note`
- `readers`, `createdAt`, `updatedAt`, `version`

불변식:
- 환불 금액은 같은 지급의 실제 지급액을 넘을 수 없다.
- 개인 대납 지급에 환불이 들어오면 반환/팀 회수 정산과 함께 맞물려 반영된다.

## 명령

### `billing.recordFieldPayment`

현장 지급을 생성하거나, 아직 발행·환불·정산이 걸리지 않은 단일 배분 지급을 같은 요청 범위에서 바로잡는다.

필수 인자:
- `requestId`

선택 인자:
- `id`, `version`
- `payerId`, `payeeId`, `teamId`, `roundId`, `wholesaler`, `note`
- `fundingSource`, `settlementKind`
- `actualPaidAmount`
- `cashAllocatedAmount`, `customerChargeAmount`, `directPaidAmount`, `supplierFeeAmount`

규칙:
- 생성 시 `actualPaidAmount` 는 반드시 보내야 한다. 생략은 0원 입력과 다르다.
- 금액 4종 중 하나라도 수정하면 네 값을 모두 함께 보내야 한다.
- 0은 유효한 명시값이다.
- 기존 지급을 `direct` 로 바꿀 때는 연결 배분 기준으로도 직접 결제 조건을 만족해야 한다.
- 단일 배분만 달린 초안 지급은 같은 `allocationId` 를 유지한 채 배분·초안·반환 정산이 함께 갱신된다.

권한:
- 담당 삼촌, 또는 같은 팀/회차/도매처의 실제 배정 팀 동료

### `billing.allocateSupplierPayment`

현장 지급을 다른 고객 요청으로 배분하거나, 기존 배분 하나를 정정한다.

필수 인자:
- `paymentId`
- `cashAllocatedAmount`, `customerChargeAmount`, `directPaidAmount`, `supplierFeeAmount`

선택 인자:
- `version`
- `requestId`
- `allocationId`, `allocationVersion`
- `id`, `note`

규칙:
- 새 배분은 `requestId` 를 바꿔 여러 고객으로 분리할 수 있다.
- 정정은 `allocationId` 와 `allocationVersion` 을 요구한다.
- 정정 시 `requestId` 는 기존 값으로 고정된다.
- 전체 배분이 끝난 뒤에도 `현재 미배분 + 수정 대상 배분액` 범위 안에서는 정정할 수 있다.
- 발행된 청구, 공급자 환불, 이미 settled 된 반환이 걸린 배분은 수정할 수 없다.

권한:
- 현장 지급 당사자, 또는 같은 팀/회차/도매처의 실제 배정 팀 동료

### `billing.createInvoiceDraft`

현장 지급 또는 배분을 묶어 청구 초안을 만든다.

입력:
- `paymentIds` 또는 `allocationIds`
- 선택: `deliveryFeeAmount`, `label`, `invoiceId`

### `billing.sendInvoice`

청구 초안을 발행한다.

입력:
- `invoiceId`
- 선택: `version`

### `billing.sendInvoices`

여러 청구 초안을 한 번에 발행한다. 단건이면 `billing.sendInvoice` 와 같은 검증을 적용한다.

입력:
- `items`: `{ invoiceId, version? }` 배열
- 또는 단건 fallback 으로 `invoiceId`, `version`

### `billing.completeOrderPurchase` / `billing.completeOrderReceipt`

위치형(`requestType = wholesaler`) 주문에서 담당 사입삼촌이 사입 완료를, 소유 소매업자가
수령 완료를 확인한다. 두 확인이 모두 있어야 배송 완료로 처리한다.

입력:
- `requestId`
- `version`

규칙:
- 요청 상태가 `accepted` 여야 한다.
- `held`, `openIssues`, `needsReply`, `proposalId` 가 남아 있으면 거부한다.
- 첫 확인은 해당 담당자의 완료 시각만 저장하며 `accepted` 상태를 유지한다. 청구서를 발행할 수 없다.
- 둘째 확인 시 기존 미확인 전달(`deliveries.receiptRecorded = false`)을 같은 트랜잭션에서 수령 확인으로 바꾼다.
- 둘째 확인 시 `quantity - cancelled` 와 `delivered` 차이만큼만 새 `deliveries`/`receipts` 를 추가해 전량 수령 상태를 맞춘다.
- 적용 전에 이미 완료된 주문은 완료 상태를 유지한다.
- 새 작업 번호로 이미 완료한 주문을 다시 완료시키지 않는다. 같은 workflow 작업 ID 재시도만 멱등하게 허용한다.

권한:
- `completeOrderPurchase`: 요청 담당 사입삼촌
- `completeOrderReceipt`: 요청 소유 소매업자

### `billing.issueOrderInvoice`

위치형 주문이 `receiptComplete` 상태가 된 뒤, 소유 삼촌이 주문 청구서를 바로 발행한다.

입력:
- `requestId`
- `version`
- `goods`: `{ wholesaler, amount }` 배열
- `deliveryFeeAmount`
- `paymentIds`
- `paymentVersions`

규칙:
- 주문과 연결된 청구서가 이미 있으면 초안 포함 새 발행을 거부한다.
- 상품값과 `deliveryFeeAmount` 는 각각 0원 이상 정수만 허용하며, 각 금액과 합계는 2,147,483,647원 이하여야 한다.
- 기존 지급이 없는 주문은 `goods` 로 도매처별 상품값을 넣는다.
  - 요청 도매처 전체를 빠짐없이 포함해야 한다.
  - 중복 도매처는 서버에서 합친다.
  - 상품값과 배송비의 합계가 0원 초과여야 한다. 상품값이 0원인 배송비 전용 청구도 주문 연결을 유지한다.
  - 내부적으로 `billing.recordFieldPayment` → `billing.createInvoiceDraft` → `billing.sendInvoice` 를 같은 트랜잭션에서 실행한다.
- 기존 지급이 있는 주문은 `goods` 를 비워 두고, 해당 주문의 미청구 지급 전체를 `paymentIds` 와 `paymentVersions` 로 정확히 전달해야 한다.
  - 지급 범위(`retailerId`, `teamId`, `roundId`, `payeeId`)가 섞이면 거부한다.
  - 다른 주문과 공유된 배분, 이미 청구서에 연결된 배분은 자동 발행 대신 기존 상세 정리 경로로 돌린다.

권한:
- 요청 소유 삼촌

### 주문 청구 자동화 상태

- `supabase/migrations/202610160003_order_flow.sql`은 2026-10-16 운영 DB에 적용했다.
  전체 수령 완료·청구서 발행 명령, 비공개 함수 실행 제한과 기존 업무 데이터 보존을 확인했다.
  새 수령·청구 화면을 사용하려면 변경된 앱 빌드가 필요하다.
- `supabase/migrations/202610160004_invoice_final_amount.sql`도 같은 날 운영 DB에 적용했다.
  송금 신고 전 최종 금액 수정 명령과 권한·버전·중복 처리 검증을 추가했다.
- 카드결제 PG는 토스페이먼츠로 정했으며, 사용자 요청에 따라 아직 연동하지 않는다. 현재는 현장 지급과 운영 계좌 확인 흐름만 사용한다.

### `billing.setFinalAmount`

담당 사입삼촌이 발행한 청구서의 입금 전 최종 금액을 수정하는 도메인 명령이다.
일반 청구 상세에는 이 명령의 입력란을 표시하지 않는다. 앱의 금액 수정은 발행 전
청구 상세에서 `이전`으로 돌아가는 흐름을 사용한다.

필수 입력:
- `invoiceId`, `invoiceVersion`
- `finalAmount`: 1원 이상 2,147,483,647원 이하의 정수

규칙:
- `status = sent`이며 미입력 금액·재정산·운영 지급 완료가 없어야 한다.
- 송금 신고, 미확인 입금, 실제 입금 확인 또는 환급 이력이 있으면 거부한다.
  합계가 갱신되지 않았더라도 실제 `reported`/`confirmed` 송금 기록을 함께 확인한다.
- 담당 삼촌만 수정할 수 있다. 화면을 열었을 때의 청구 버전으로 검사하여 다른 변경을 덮어쓰지 않는다.
- 기존 최종 금액과 차이가 나면 추가 청구 또는 감액 이력을 남긴다. 변경자·변경 전후 금액도 기록한다.
  원래 상품값·배송비·현장 지급·배분은 보존하고 조정 후 청구 총액과 입금할 잔액을 갱신한다.
- 같은 금액이면 청구 버전과 조정 이력을 변경하지 않는다. 같은 작업 ID 재전송도 중복 반영하지 않는다.
- 금액과 조정 이력은 하나의 트랜잭션으로 저장한다. 실패하면 모두 취소한다.

### `billing.addAdjustment`

발행 후 추가 청구, 감액, 취소를 기록한다.

입력:
- `invoiceId`, `kind`, `amount`
- 선택: `reason`, `id`

### `billing.reportReceipt`

소매업자가 운영 계좌에 실제 송금한 뒤 알림을 남긴다. 해당 청구의 상품을 전량 수령 확인했고,
청구가 발행되었으며 금액 미입력·재정산 상태가 없어야 한다. 부분 신고는 가능하지만 신고액의
합이 청구액을 넘을 수 없고, 전액 신고 후 중복 신고는 거부한다.

입력:
- `invoiceId`, `amount`
- 선택: `note`, `id`. `paidToId`는 생략하거나 `platform`만 허용한다.

### `billing.confirmReceipt`

전환 이전에 생성된 삼촌 직접 수취 기록에 한해 삼촌이 확인하거나 반려한다.
`paidToId = platform`인 신규 운영 계좌 신고는 이 명령으로 확인·반려할 수 없다.
운영 계좌 신고는 아래 운영자 전용 RPC로 처리한다.

입력:
- `receiptId`
- 선택: `version`, `confirmed`

기존 직접 수취 기록의 회수 계산 규칙:
- `paidToId = invoice.payeeId` 면 일반 회수로만 반영한다.
- `paidToId != invoice.payeeId` 면 먼저 `payer_reimbursement` 에 `receipt_credit` 를 쌓는다.
- `receipt_credit` 상한은 다음의 최솟값이다.
  - 이번 receipt 금액의 남은 부분
  - 해당 반환 정산의 남은 미정산 금액
  - 같은 invoice 의 남은 청구 원금
  - 같은 invoice 에 연결된 해당 지급의 배분 원금 합에서, 더 이른 `receipt_credit` 로 이미 상계한 금액을 뺀 값
- 상한을 넘는 나머지는 해당 invoice 전용 `team_recovery` 로 남긴다.

### 운영 입금 확인·사입삼촌 지급

`public.saip_process_platform_payment(operation_id, action, record_id,
expected_version, bank_reference, amount)`는 `service_role` 전용이다. 일반 앱에는 이 키나
RPC 실행 권한을 제공하지 않는다. 별도 관리자 화면과 은행 조회·이체 연동은 포함하지 않는다.

| action | record_id | 실행 시점 |
| --- | --- | --- |
| `confirm_receipt` | 송금 신고 ID | 은행 내역에서 실제 입금을 확인한 뒤, 신고액과 같은 실제 입금액을 전달 |
| `reject_receipt` | 송금 신고 ID | 확인 대기 신고를 반려할 때, 확인 기록·사유를 전달 |
| `pay_uncle` | 청구서 ID | 전액 운영 입금 확인과 삼촌 계좌 송금을 마친 뒤, 실제 지급액을 전달 |

`expected_version`은 해당 신고 또는 청구서의 현재 버전이다. `bank_reference`에는
확인 가능한 은행 거래 식별값을 사용하며, 반려에는 확인 기록을 넣는다. 같은 은행 거래를
중복 반영할 수 없다. 응답이 불명확하면 **같은 operation_id와 같은 인자**로 재시도하며,
은행 송금을 다시 실행하지 않는다.

삼촌 지급 기록은 수령 완료, 유효한 수취 계좌, 전액 운영 입금, 미해결 금액 문의·신고·환급·
재정산 없음과 청구액 일치를 검사한다. 지급 완료 청구의 금액·배분·수취인은 변경할 수 없다.
지급 계좌와 은행 확인 기록은 `saip_private.platform_payment_operations`에만 남긴다.

### `billing.settleReimbursement`

반환/환급 정산을 수동으로 기록한다.

입력:
- `reimbursementId`, `amount`
- 선택: `invoiceId`, `version`, `settlementId`, `note`

### `billing.recordSupplierRefund`

도매처 환불을 기록하고, 개인 대납 반환이 남아 있으면 `supplier_refund_credit` 로 먼저 상계한다.

입력:
- `paymentId`, `actualRecipientId`, `amount`
- 선택: `version`, `id`, `note`

규칙:
- `actualRecipientId` 는 해당 지급의 `payerId` 또는 `payeeId` 만 허용한다.
- 누적 환불액은 같은 지급의 `actualPaidAmount` 를 넘을 수 없다.
- 상계 후 남는 금액이 있고 실제 환급 수령자가 `payerId` 이면 지급 단위 `team_recovery` 로 남긴다.

### `billing.flagInvoiceInquiry`

소매업자가 청구 금액 문의를 남기고, 같은 청구 담당 삼촌에게 메시지와 inquiry 레코드를 만든다.

입력:
- `invoiceId`, `note`
- 선택: `id`, `messageId`, `version`

### `billing.resolveInvoiceInquiry`

청구 담당 삼촌이 열린 문의를 해결 처리한다.

입력:
- `inquiryId`
- 선택: `version`, `note`

## 테스트

- 로컬 명령 회귀: `test/local/billing_commands_test.dart`
- SQL 핸들러 회귀: `supabase/tests/billing_command_test.sql`
- 수령·입금 단계와 공개정보: `test/local/order_payment_test.dart`
- 운영 입금·지급 권한과 중복 처리: `supabase/tests/order_payment_test.sql`
- 주문 수령·청구 권한, 중복 방지, 저장 실패 원자성: `test/local/order_flow_test.dart`, `supabase/tests/order_flow_test.sql`
- 양쪽 완료 확인 순서·대기 상태·권한·중복 처리: `test/local/order_completion_confirmation_test.dart`, `supabase/tests/order_completion_confirmation_test.sql`
- 수령 버튼부터 청구 발행·입금 신고까지 화면 흐름과 입력 복구: `test/local/order_invoice_pages_test.dart`
- 홈 요약·업무 필터와 탭 전환: `test/local/home_status_test.dart`, `test/local/uncle_orders_test.dart`, `test/local/liquid_navigation_test.dart`
