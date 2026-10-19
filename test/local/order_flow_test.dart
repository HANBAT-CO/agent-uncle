import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/domain/order_payment.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_test.dart' show Fixture;

Future<String> _order(Fixture f, {bool received = false}) async {
  await f.session.signIn(f.retailer);
  final id = newId();
  await f.workspace.saveDraft(id, {
    'requestType': 'wholesaler',
    'uncleId': f.uncle,
    'wholesalers': [
      {'wholesaler': '남평화', 'location': '1층', 'paymentMode': 'review'},
      {'wholesaler': '청평화', 'location': '2층', 'paymentMode': 'review'},
    ],
    'address': '서울시 중구',
    'addressDetail': '101호',
  });
  await f.workspace.sendDraft(id, newId());
  await f.accept(id);
  if (received) {
    await f.session.signIn(f.retailer);
    await f.workspace.workflow('wf.billing.completeOrderReceipt', {
      'requestId': id,
      'version': f.workspace.request(id)!.version,
    }, newId());
    await f.session.signIn(f.uncle);
    await f.workspace.workflow('wf.billing.completeOrderPurchase', {
      'requestId': id,
      'version': f.workspace.request(id)!.version,
    }, newId());
  }
  return id;
}

Data _invoice(Fixture f, String id) => {
  'requestId': id,
  'version': f.workspace.request(id)!.version,
  'goods': [
    {'wholesaler': '남평화', 'amount': 40000},
    {'wholesaler': '청평화', 'amount': 60000},
  ],
  'deliveryFeeAmount': 3000,
  'paymentIds': <String>[],
  'paymentVersions': <String, int>{},
};

Future<String> _payment(Fixture f, String id) =>
    f.workspace.recordFieldPayment({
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

Data _reuseInvoice(Fixture f, String id) => {
  ..._invoice(f, id),
  'goods': <Data>[],
  'paymentIds': [for (final p in f.workspace.fieldPayments) p.id],
  'paymentVersions': {
    for (final p in f.workspace.fieldPayments) p.id: p.version,
  },
};

void main() {
  late Fixture f;
  setUp(() async {
    f = Fixture();
    await f.start();
  });
  tearDown(() => f.close());

  test('최초 사입 신청은 상위·도매처별 금액을 저장하지 않는다', () async {
    final id = newId();
    final money = <String, Object>{
      'amount': 30000,
      'finalAmount': 33000,
      'deliveryFeeAmount': 3000,
      'actualPaidAmount': 30000,
      'customerChargeAmount': 30000,
    };
    await f.workspace.saveDraft(id, {
      ...money,
      'requestType': 'wholesaler',
      'uncleId': f.uncle,
      'wholesalers': [
        {
          ...money,
          'wholesaler': '남평화',
          'location': '1층',
          'paymentMode': 'review',
        },
      ],
      'address': '서울시 중구',
      'addressDetail': '101호',
    });
    void expectNoMoney(Data data) {
      for (final key in money.keys) {
        expect(data.containsKey(key), isFalse, reason: key);
      }
      for (final wholesaler in data['wholesalers'] as List) {
        for (final key in money.keys) {
          expect((wholesaler as Map).containsKey(key), isFalse, reason: key);
        }
      }
    }

    expectNoMoney(f.workspace.records('drafts').single.data);
    await f.workspace.sendDraft(id, newId());
    expectNoMoney(f.workspace.request(id)!.data);
    expect(f.workspace.invoices, isEmpty);
    expect(f.workspace.fieldPayments, isEmpty);
  });

  test('입금 전 최종 금액을 올리고 내려도 실제 지급·배분 원금은 유지하고 이력을 남긴다', () async {
    final id = await _order(f, received: true);
    final invoiceId = await f.workspace.issueOrderInvoice(_invoice(f, id));
    final payments = {
      for (final row in f.workspace.fieldPayments) row.id: row.data,
    };
    final allocations = {
      for (final row in f.workspace.supplierPaymentAllocations)
        row.id: row.data,
    };
    final args = {
      'invoiceId': invoiceId,
      'invoiceVersion': f.workspace.invoices.single.version,
      'finalAmount': 110000,
    };
    final op = newId();
    await f.workspace.setInvoiceFinalAmount(args, operationId: op);
    await f.workspace.setInvoiceFinalAmount(args, operationId: op);
    expect(f.workspace.invoices.single.adjustedTotalAmount, 110000);
    expect(f.workspace.invoices.single.remainingDueAmount, 110000);
    final first = f.workspace.records('invoiceAdjustments').single;
    expect(first.s('kind'), 'charge');
    expect(first.n('amount'), 7000);
    expect(first.n('previousAmount'), 103000);
    expect(first.n('finalAmount'), 110000);
    expect(first.s('actorId'), f.uncle);
    await f.workspace.setInvoiceFinalAmount({
      ...args,
      'invoiceVersion': f.workspace.invoices.single.version,
      'finalAmount': '99000',
    });
    final reduced = f.workspace.invoices.single;
    expect(reduced.adjustedTotalAmount, 99000);
    expect(reduced.remainingDueAmount, 99000);
    expect(reduced.principalAmount, 100000);
    expect(reduced.deliveryFeeAmount, 3000);
    expect(
      f.workspace
          .records('invoiceAdjustments')
          .where((row) => row.s('kind') == 'discount')
          .single
          .n('amount'),
      11000,
    );
    await f.workspace.setInvoiceFinalAmount({
      ...args,
      'invoiceVersion': reduced.version,
      'finalAmount': 99000,
    });
    expect(f.workspace.records('invoiceAdjustments'), hasLength(2));
    expect({
      for (final row in f.workspace.fieldPayments) row.id: row.data,
    }, payments);
    expect({
      for (final row in f.workspace.supplierPaymentAllocations)
        row.id: row.data,
    }, allocations);
    await f.session.signIn(f.retailer);
    expect(f.workspace.invoices.single.adjustedTotalAmount, 99000);
    expect(f.workspace.records('invoiceAdjustments'), hasLength(2));
  });

  test('최종 금액은 담당 삼촌·필수 최신 버전·양의 정수만 허용한다', () async {
    final id = await _order(f, received: true);
    final invoiceId = await f.workspace.issueOrderInvoice(_invoice(f, id));
    final args = <String, Object?>{
      'invoiceId': invoiceId,
      'invoiceVersion': f.workspace.invoices.single.version,
      'finalAmount': 90000,
    };
    for (final patch in <Data>[
      for (final amount in [null, true, 1.5, -1, 0, '1.5', 2147483648])
        {'finalAmount': amount},
      {'invoiceVersion': null},
      {'invoiceVersion': -1},
      {'invoiceVersion': 999},
    ]) {
      await expectLater(
        f.workspace.setInvoiceFinalAmount({...args, ...patch}),
        throwsA(isA<AppFailure>()),
        reason: '$patch',
      );
    }
    await f.session.signIn(f.retailer);
    await expectLater(
      f.workspace.setInvoiceFinalAmount(args),
      throwsA(isA<AppFailure>()),
    );
    await f.account('다른 삼촌', AppRole.uncle);
    await expectLater(
      f.workspace.setInvoiceFinalAmount(args),
      throwsA(isA<AppFailure>()),
    );
    await f.session.signIn(f.uncle);
    expect(f.workspace.invoices.single.adjustedTotalAmount, 103000);
    expect(f.workspace.records('invoiceAdjustments'), isEmpty);
  });

  for (final patch in <Data>[
    {'status': 'draft'},
    {'status': 'partial'},
    {'status': 'collected'},
    {'requiresReconciliation': true},
    {'missingAmountCount': 1},
    {'reportedReceiptAmount': 1},
    {'pendingReceiptCount': 1},
    {'confirmedReceiptAmount': 1},
    {'confirmedRefundAmount': 1},
    {'platformPayoutComplete': true},
  ]) {
    test('청구 상태 $patch 에서는 최종 금액을 수정하지 않는다', () async {
      final id = await _order(f, received: true);
      final invoiceId = await f.workspace.issueOrderInvoice(_invoice(f, id));
      await f.store.write(f.uncle, '', (s) {
        s.put('invoices', invoiceId, {
          ...s.require('invoices', invoiceId),
          ...patch,
        });
        return invoiceId;
      });
      final invoice = f.workspace.invoices.single;
      expect(invoice.canSetFinalAmount, isFalse);
      await expectLater(
        f.workspace.setInvoiceFinalAmount({
          'invoiceId': invoiceId,
          'invoiceVersion': invoice.version,
          'finalAmount': 90000,
        }),
        throwsA(isA<AppFailure>()),
      );
      expect(f.workspace.records('invoiceAdjustments'), isEmpty);
    });
  }

  test('집계가 오래됐어도 송금 신고가 있으면 최종 금액 변경을 거부한다', () async {
    final id = await _order(f, received: true);
    final invoiceId = await f.workspace.issueOrderInvoice(_invoice(f, id));
    await f.session.signIn(f.retailer);
    await f.workspace.reportInvoiceReceipt({
      'invoiceId': invoiceId,
      'amount': 1000,
      'paidToId': platformPayeeId,
    });
    await f.session.signIn(f.uncle);
    for (final status in ['reported', 'confirmed']) {
      await f.store.write(f.uncle, '', (s) {
        s.put('invoices', invoiceId, {
          ...s.require('invoices', invoiceId),
          'status': 'sent',
          'reportedReceiptAmount': 0,
          'pendingReceiptCount': 0,
          'confirmedReceiptAmount': 0,
        });
        final receipt = f.workspace.invoiceReceipts.single;
        s.put('invoiceReceipts', receipt.id, {
          ...receipt.data,
          'status': status,
        });
        return invoiceId;
      });
      await expectLater(
        f.workspace.setInvoiceFinalAmount({
          'invoiceId': invoiceId,
          'invoiceVersion': f.workspace.invoices.single.version,
          'finalAmount': 90000,
        }),
        throwsA(isA<AppFailure>()),
      );
    }
    expect(f.workspace.records('invoiceAdjustments'), isEmpty);
  });

  test('최종 금액 저장 실패는 이력과 총액을 함께 되돌리고 같은 작업으로 재시도한다', () async {
    final id = await _order(f, received: true);
    final invoiceId = await f.workspace.issueOrderInvoice(_invoice(f, id));
    final args = {
      'invoiceId': invoiceId,
      'invoiceVersion': f.workspace.invoices.single.version,
      'finalAmount': 90000,
    };
    final op = newId();
    f.store.failNextWrite = true;
    await expectLater(
      f.workspace.setInvoiceFinalAmount(args, operationId: op),
      throwsA(isA<AppFailure>()),
    );
    expect(f.workspace.invoices.single.adjustedTotalAmount, 103000);
    expect(f.workspace.records('invoiceAdjustments'), isEmpty);
    await f.workspace.setInvoiceFinalAmount(args, operationId: op);
    expect(f.workspace.invoices.single.adjustedTotalAmount, 90000);
    expect(f.workspace.records('invoiceAdjustments'), hasLength(1));
  });

  test('위치 주문은 양쪽 완료 확인 뒤에만 최종 수령 처리하고 같은 작업을 중복 기록하지 않는다', () async {
    final id = await _order(f);
    expect(f.workspace.request(id)!.acquired, 0);
    await f.session.signIn(f.retailer);
    final args = {'requestId': id, 'version': f.workspace.request(id)!.version};
    final op = newId();
    await f.workspace.workflow('wf.billing.completeOrderReceipt', args, op);
    await f.workspace.workflow('wf.billing.completeOrderReceipt', args, op);
    var request = f.workspace.request(id)!;
    expect(request.receiptComplete, isFalse);
    expect(request.retailerReceiptConfirmed, isTrue);
    expect(request.unclePurchaseComplete, isFalse);
    expect(request.awaitingCompletionConfirmation, isTrue);
    expect(f.workspace.records('receipts'), isEmpty);
    await f.session.signIn(f.uncle);
    final purchaseArgs = {'requestId': id, 'version': request.version};
    final purchaseOp = newId();
    await f.workspace.workflow(
      'wf.billing.completeOrderPurchase',
      purchaseArgs,
      purchaseOp,
    );
    await f.workspace.workflow(
      'wf.billing.completeOrderPurchase',
      purchaseArgs,
      purchaseOp,
    );
    request = f.workspace.request(id)!;
    expect(request.receiptComplete, isTrue);
    expect(request.paymentComplete, isFalse);
    expect(request.acquired, request.quantity);
    expect(request.delivered, request.quantity);
    expect(request.received, request.quantity);
    expect(f.workspace.records('receipts'), hasLength(1));
    final delivery = f.workspace.records('deliveries').single;
    expect(delivery.s('requestType'), 'wholesaler');
    expect(delivery.b('receiptRecorded'), isTrue);
    await expectLater(
      f.workspace.workflow('wf.billing.completeOrderPurchase', {
        ...args,
        'version': request.version,
      }, newId()),
      throwsA(isA<AppFailure>()),
    );
  });

  test('수령 확인은 본인 소매업자와 최신 버전만 허용한다', () async {
    final id = await _order(f);
    final args = {'requestId': id, 'version': f.workspace.request(id)!.version};
    await expectLater(
      f.workspace.workflow('wf.billing.completeOrderReceipt', args, newId()),
      throwsA(isA<AppFailure>()),
    );
    await f.account('다른 소매', AppRole.retailer);
    await expectLater(
      f.workspace.workflow('wf.billing.completeOrderReceipt', args, newId()),
      throwsA(isA<AppFailure>()),
    );
    await f.session.signIn(f.retailer);
    await expectLater(
      f.workspace.workflow('wf.billing.completeOrderReceipt', {
        ...args,
        'version': -1,
      }, newId()),
      throwsA(isA<AppFailure>()),
    );
    expect(f.workspace.records('receipts'), isEmpty);
  });

  for (final blocked in <Data>[
    {'held': 1},
    {'openIssues': 1},
    {'needsReply': true},
    {'proposalId': 'pending-proposal'},
  ]) {
    test('미해결 ${blocked.keys.single} 주문은 수령 완료할 수 없다', () async {
      final id = await _order(f);
      await f.store.write(f.uncle, '', (s) {
        s.put('requests', id, {...s.require('requests', id), ...blocked});
        return id;
      });
      await f.session.signIn(f.retailer);
      await expectLater(
        f.workspace.workflow('wf.billing.completeOrderReceipt', {
          'requestId': id,
          'version': f.workspace.request(id)!.version,
        }, newId()),
        throwsA(isA<AppFailure>()),
      );
      expect(f.workspace.records('receipts'), isEmpty);
    });
  }

  test('수령 전 청구와 소매업자·다른 삼촌의 청구는 거부한다', () async {
    final pending = await _order(f);
    await expectLater(
      f.workspace.issueOrderInvoice(_invoice(f, pending)),
      throwsA(isA<AppFailure>()),
    );
    final received = await _order(f, received: true);
    final invoiceArgs = _invoice(f, received);
    await f.session.signIn(f.retailer);
    await expectLater(
      f.workspace.issueOrderInvoice(invoiceArgs),
      throwsA(isA<AppFailure>()),
    );
    await f.account('다른 삼촌', AppRole.uncle);
    await expectLater(
      f.workspace.issueOrderInvoice(invoiceArgs),
      throwsA(isA<AppFailure>()),
    );
    expect(f.workspace.invoices, isEmpty);
  });

  test('청구 발행 재시도는 같은 청구서를 반환하고 다른 내용·새 중복 발행을 거부한다', () async {
    final id = await _order(f, received: true);
    final args = _invoice(f, id);
    final op = newId();
    final invoice = await f.workspace.issueOrderInvoice(args, operationId: op);
    expect(await f.workspace.issueOrderInvoice(args, operationId: op), invoice);
    expect(f.workspace.invoices.single.adjustedTotalAmount, 103000);
    expect(f.workspace.invoices.single.status, 'sent');
    expect(f.workspace.fieldPayments, hasLength(2));
    expect(f.workspace.supplierPaymentAllocations, hasLength(2));
    await expectLater(
      f.workspace.issueOrderInvoice({
        ...args,
        'deliveryFeeAmount': 5000,
      }, operationId: op),
      throwsA(isA<AppFailure>()),
    );
    await expectLater(
      f.workspace.issueOrderInvoice(_invoice(f, id)),
      throwsA(isA<AppFailure>()),
    );
    expect(f.workspace.invoices, hasLength(1));
  });

  test('잘못된 금액·합계·도매처·입력 구조는 금융 기록을 만들지 않는다', () async {
    final id = await _order(f, received: true);
    final args = _invoice(f, id);
    final invalid = <Data>[
      for (final value in [-1, 1.5, true, null, '1.5', 2147483648])
        {'deliveryFeeAmount': value},
      for (final value in [-1, 1.5, true, null, '1.5', 2147483648])
        {
          'goods': [
            {'wholesaler': '남평화', 'amount': value},
            {'wholesaler': '청평화', 'amount': 0},
          ],
        },
      {'goods': null},
      {'paymentIds': null},
      {'paymentVersions': null},
      {
        'paymentIds': ['duplicate', 'duplicate'],
      },
      {
        'goods': [
          {'wholesaler': '다른 도매처', 'amount': 1},
        ],
      },
      {
        'goods': [
          {'wholesaler': '남평화', 'amount': 1},
        ],
      },
      {
        'goods': [
          {'wholesaler': '남평화', 'amount': 2147483647},
          {'wholesaler': '남평화', 'amount': 1},
          {'wholesaler': '청평화', 'amount': 0},
        ],
      },
      {
        'goods': [
          {'wholesaler': '남평화', 'amount': 2147483647},
          {'wholesaler': '청평화', 'amount': 0},
        ],
      },
      {
        'goods': [
          {'wholesaler': '남평화', 'amount': 0},
          {'wholesaler': '청평화', 'amount': 0},
        ],
        'deliveryFeeAmount': 0,
      },
      {'version': 0},
    ];
    for (final patch in invalid) {
      await expectLater(
        f.workspace.issueOrderInvoice({...args, ...patch}),
        throwsA(isA<AppFailure>()),
        reason: '$patch',
      );
    }
    expect(f.workspace.invoices, isEmpty);
    expect(f.workspace.fieldPayments, isEmpty);
    expect(f.workspace.supplierPaymentAllocations, isEmpty);
  });

  test('상품값이 0원이어도 배송비 청구는 주문 연결을 유지한다', () async {
    final id = await _order(f, received: true);
    final invoice = await f.workspace.issueOrderInvoice({
      ..._invoice(f, id),
      'goods': [
        {'wholesaler': '남평화', 'amount': 0},
        {'wholesaler': '청평화', 'amount': 0},
      ],
    });
    final row = f.workspace.invoices.single;
    expect(row.id, invoice);
    expect(row.adjustedTotalAmount, 3000);
    expect(invoiceRequestIds(f.workspace.snapshot, row), contains(id));
  });

  test('저장 실패 시 지급·배분·청구·알림을 모두 되돌리고 같은 작업으로 재시도한다', () async {
    final id = await _order(f, received: true);
    final request = f.workspace.request(id)!;
    final notices = f.workspace.records('notices').length;
    final args = _invoice(f, id);
    final op = newId();
    f.store.failNextWrite = true;
    await expectLater(
      f.workspace.issueOrderInvoice(args, operationId: op),
      throwsA(isA<AppFailure>()),
    );
    expect(f.workspace.fieldPayments, isEmpty);
    expect(f.workspace.supplierPaymentAllocations, isEmpty);
    expect(f.workspace.invoices, isEmpty);
    expect(f.workspace.records('notices'), hasLength(notices));
    expect(f.workspace.request(id)!.data, request.data);
    await f.workspace.issueOrderInvoice(args, operationId: op);
    expect(f.workspace.invoices.single.adjustedTotalAmount, 103000);
  });

  test('기존 지급은 전체 목록과 최신 버전을 선택해야 하며 초안 연결 시 중복 청구하지 않는다', () async {
    final id = await _order(f, received: true);
    final paymentId = await _payment(f, id);
    final args = _reuseInvoice(f, id);
    for (final patch in <Data>[
      {'paymentIds': <String>[]},
      {'paymentVersions': <String, int>{}},
      {
        'paymentVersions': {paymentId: 999},
      },
      {
        'paymentVersions': {paymentId: 1.5},
      },
    ]) {
      await expectLater(
        f.workspace.issueOrderInvoice({...args, ...patch}),
        throwsA(isA<AppFailure>()),
      );
    }
    await f.workspace.createInvoiceDraft({
      'paymentIds': [paymentId],
      'deliveryFeeAmount': 3000,
    });
    await expectLater(
      f.workspace.issueOrderInvoice(_reuseInvoice(f, id)),
      throwsA(isA<AppFailure>()),
    );
    expect(f.workspace.fieldPayments, hasLength(1));
    expect(f.workspace.invoices.single.status, 'draft');
  });

  test('다른 주문과 배분을 공유하는 지급은 단일 주문 청구에 합치지 않는다', () async {
    final id = await _order(f, received: true);
    await _payment(f, id);
    final allocation = f.workspace.supplierPaymentAllocations.single;
    await f.store.write(f.uncle, '', (s) {
      s.put('supplierPaymentAllocations', allocation.id, {
        ...allocation.data,
        'requestId': 'another-request',
      });
      return allocation.id;
    });
    await expectLater(
      f.workspace.issueOrderInvoice(_reuseInvoice(f, id)),
      throwsA(isA<AppFailure>()),
    );
    expect(f.workspace.invoices, isEmpty);
  });
}
