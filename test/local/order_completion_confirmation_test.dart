import 'package:flutter_test/flutter_test.dart';

import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';

import 'workspace_test.dart' show Fixture;

Future<String> _wholesalerOrder(Fixture fixture) async {
  await fixture.session.signIn(fixture.retailer);
  final id = newId();
  await fixture.workspace.saveDraft(id, {
    'requestType': 'wholesaler',
    'uncleId': fixture.uncle,
    'wholesalers': [
      {'wholesaler': '남평화', 'location': '1층', 'paymentMode': 'review'},
      {'wholesaler': '청평화', 'location': '2층', 'paymentMode': 'review'},
    ],
    'address': '서울시 중구',
    'addressDetail': '101호',
  });
  await fixture.workspace.sendDraft(id, newId());
  await fixture.accept(id);
  return id;
}

void main() {
  late Fixture f;

  setUp(() async {
    f = Fixture();
    await f.start();
  });

  tearDown(() => f.close());

  test('삼촌 확인 후 소매업자 최종 확인에서만 기록을 만들고 양쪽 timestamp를 보존한다', () async {
    final id = await _wholesalerOrder(f);

    await f.session.signIn(f.uncle);
    final purchaseOp = newId();
    await f.workspace.completeOrderPurchase(
      id,
      f.workspace.request(id)!.version,
      operationId: purchaseOp,
    );
    await f.workspace.completeOrderPurchase(
      id,
      f.workspace.request(id)!.version - 1,
      operationId: purchaseOp,
    );

    var request = f.workspace.request(id)!;
    expect(request.s('status'), 'accepted');
    expect(request.unclePurchaseComplete, isTrue);
    expect(request.retailerReceiptConfirmed, isFalse);
    expect(request.awaitingCompletionConfirmation, isTrue);
    expect(f.workspace.records('deliveries'), isEmpty);
    expect(f.workspace.records('receipts'), isEmpty);

    await f.session.signIn(f.retailer);
    await f.workspace.completeOrderReceipt(id, request.version);

    request = f.workspace.request(id)!;
    expect(request.receiptComplete, isTrue);
    expect(request.unclePurchaseComplete, isTrue);
    expect(request.retailerReceiptConfirmed, isTrue);
    expect(request.awaitingCompletionConfirmation, isFalse);
    expect(request.s('purchaseCompletedAt'), isNotEmpty);
    expect(request.s('receiptConfirmedAt'), isNotEmpty);
    expect(f.workspace.records('deliveries'), hasLength(1));
    expect(f.workspace.records('receipts'), hasLength(1));
    expect(f.workspace.records('receipts').single.s('actorId'), f.retailer);
  });

  test('변경 협의를 만들면 기존 완료 확인 timestamp를 무효화한다', () async {
    final id = await _wholesalerOrder(f);

    await f.session.signIn(f.retailer);
    await f.workspace.completeOrderReceipt(
      id,
      f.workspace.request(id)!.version,
    );
    expect(f.workspace.request(id)!.retailerReceiptConfirmed, isTrue);

    await f.workspace.propose(
      id,
      'cancel',
      {
        'wholesalerIndexes': [0],
        'reason': '한 곳만 취소',
      },
      f.workspace.request(id)!.version,
      newId(),
    );

    final request = f.workspace.request(id)!;
    expect(request.retailerReceiptConfirmed, isFalse);
    expect(request.unclePurchaseComplete, isFalse);
    expect(request.s('proposalId'), isNotEmpty);
  });

  test('한쪽만 완료 확인한 활성 위치 주문의 draft 청구서는 발행할 수 없다', () async {
    final id = await _wholesalerOrder(f);

    await f.session.signIn(f.uncle);
    await f.workspace.completeOrderPurchase(
      id,
      f.workspace.request(id)!.version,
    );
    final paymentId = await f.workspace.recordFieldPayment({
      'requestId': id,
      'wholesaler': '남평화',
      'fundingSource': 'personal',
      'settlementKind': 'advance',
      'actualPaidAmount': 100000,
      'cashAllocatedAmount': 100000,
      'customerChargeAmount': 100000,
      'directPaidAmount': 0,
      'supplierFeeAmount': 0,
    });
    final payment = f.workspace.fieldPayments.singleWhere(
      (row) => row.id == paymentId,
    );
    final invoiceId = await f.workspace.createInvoiceDraft({
      'paymentIds': [paymentId],
      'paymentVersions': {paymentId: payment.version},
      'deliveryFeeAmount': 3000,
      'label': '중간 저장 청구',
    });
    final invoice = f.workspace.invoices.singleWhere(
      (row) => row.id == invoiceId,
    );

    await expectLater(
      f.workspace.sendInvoice(invoice.id, invoice.version),
      throwsA(isA<AppFailure>()),
    );
    expect(
      f.workspace.invoices.singleWhere((row) => row.id == invoiceId).status,
      'draft',
    );
  });
}
