import 'dart:async';

import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/domain/payments.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_test.dart' show Fixture;

class _Gateway implements PaymentGateway {
  final orders = <PaymentOrder>[];
  Future<PaymentCheckout> Function(PaymentOrder)? prepare;

  @override
  bool get cardPaymentsAvailable => true;

  @override
  Future<PaymentCheckout> prepareCheckout(PaymentOrder order) async {
    orders.add(order);
    return prepare == null ? checkoutFor(order) : await prepare!(order);
  }
}

PaymentCheckout checkoutFor(
  PaymentOrder order, {
  String? invoiceId,
  int? amount,
  String url = 'https://checkout.example.test/order',
  DateTime? expiresAt,
}) => PaymentCheckout(
  orderId: 'test-${order.operationId}',
  invoiceId: invoiceId ?? order.invoiceId,
  amount: amount ?? order.amount,
  url: Uri.parse(url),
  expiresAt: expiresAt ?? DateTime.now().add(const Duration(minutes: 10)),
);

/// 서버가 소매업자에게 공개하는 주문·청구서 투영만 제공한다.
/// 내부 지급 원장이 없어도 정상 청구서를 결제 준비할 수 있어야 한다.
class _PublicWorkspace extends WorkspaceRepository {
  _PublicWorkspace(WorkspaceRepository source)
    : snapshot = WorkspaceSnapshot({
        for (final table in ['requests', 'invoices', 'invoiceReceipts'])
          table: {for (final row in source.records(table)) row.id: row.data},
      });

  @override
  final WorkspaceSnapshot snapshot;

  @override
  List<Record> records(String table) => snapshot.all(table);

  @override
  RequestRecord? request(String id) {
    final row = snapshot.get('requests', id);
    return row == null ? null : RequestRecord(row.id, row.data);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late Fixture fixture;
  late String requestId;
  late String invoiceId;
  late _Gateway gateway;
  late PaymentService payments;

  setUp(() async {
    fixture = Fixture();
    await fixture.start();
    requestId = newId();
    await fixture.workspace.saveDraft(requestId, {
      'requestType': 'wholesaler',
      'uncleId': fixture.uncle,
      'wholesalers': [
        {'wholesaler': '남평화', 'location': '1층', 'paymentMode': 'review'},
      ],
      'address': '서울시 중구',
      'addressDetail': '101호',
    });
    await fixture.workspace.sendDraft(requestId, newId());
    await fixture.accept(requestId);
    await fixture.session.signIn(fixture.retailer);
    await fixture.workspace.completeOrderReceipt(
      requestId,
      fixture.workspace.request(requestId)!.version,
    );
    await fixture.session.signIn(fixture.uncle);
    await fixture.workspace.completeOrderPurchase(
      requestId,
      fixture.workspace.request(requestId)!.version,
    );
    invoiceId = await fixture.workspace.issueOrderInvoice({
      'requestId': requestId,
      'version': fixture.workspace.request(requestId)!.version,
      'goods': [
        {'wholesaler': '남평화', 'amount': 40000},
      ],
      'deliveryFeeAmount': 3000,
      'paymentIds': <String>[],
      'paymentVersions': <String, int>{},
    });
    await fixture.session.signIn(fixture.retailer);
    gateway = _Gateway();
    payments = PaymentService(
      session: fixture.session,
      workspace: fixture.workspace,
      gateway: gateway,
    );
  });
  tearDown(() => fixture.close());

  Future<void> patchInvoice(Data patch) =>
      fixture.store.write(fixture.uncle, newId(), (state) {
        state.put('invoices', invoiceId, {
          ...state.require('invoices', invoiceId),
          ...patch,
        });
        return invoiceId;
      });

  test('기본 결제 서비스는 결제창과 입금 기록을 만들지 않는다', () async {
    final service = PaymentService(
      session: fixture.session,
      workspace: fixture.workspace,
    );
    expect(service.cardPaymentsAvailable, isFalse);
    await expectLater(
      service.prepareCardCheckout(invoiceId, operationId: newId()),
      throwsA(isA<AppFailure>()),
    );
    expect(fixture.workspace.invoiceReceipts, isEmpty);
    expect(fixture.workspace.invoices.single.confirmedReceiptAmount, 0);
  });

  test('소매업자 공개 snapshot만으로 최신 청구서를 준비하고 입금 상태는 유지한다', () async {
    final workspace = _PublicWorkspace(fixture.workspace);
    addTearDown(workspace.dispose);
    final service = PaymentService(
      session: fixture.session,
      workspace: workspace,
      gateway: gateway,
    );
    expect(workspace.records('fieldPayments'), isEmpty);
    expect(workspace.invoices.single.list('requestIds'), [requestId]);
    final before = Map<String, Object?>.from(workspace.invoices.single.data);
    final checkout = await service.prepareCardCheckout(
      invoiceId,
      operationId: 'stable-attempt',
    );
    expect(checkout.amount, 43000);
    expect(gateway.orders.single.invoiceId, invoiceId);
    expect(gateway.orders.single.invoiceVersion, before['version']);
    expect(gateway.orders.single.operationId, 'stable-attempt');
    expect(gateway.orders.single.currency, 'KRW');
    expect(workspace.invoices.single.data, before);
    expect(fixture.workspace.invoiceReceipts, isEmpty);
  });

  test('부분 입금이 확인된 청구서는 확인된 금액을 뺀 잔액만 전달한다', () async {
    await patchInvoice({
      'status': 'partial',
      'reportedReceiptAmount': 10000,
      'confirmedReceiptAmount': 10000,
      'remainingDueAmount': 33000,
    });
    await payments.prepareCardCheckout(invoiceId, operationId: newId());
    expect(gateway.orders.single.amount, 33000);
  });

  test('삼촌과 다른 소매업자는 청구서 결제창을 요청할 수 없다', () async {
    await fixture.session.signIn(fixture.uncle);
    await expectLater(
      payments.prepareCardCheckout(invoiceId, operationId: newId()),
      throwsA(isA<AppFailure>()),
    );
    await fixture.account('다른 소매업자', AppRole.retailer);
    await expectLater(
      payments.prepareCardCheckout(invoiceId, operationId: newId()),
      throwsA(isA<AppFailure>()),
    );
    expect(gateway.orders, isEmpty);
  });

  for (final patch in <Data>[
    {'status': 'draft'},
    {'status': 'collected'},
    {'demoBatch': 'test-fixture'},
    {'requiresReconciliation': true},
    {'missingAmountCount': 1},
    {'inquiryOpenCount': 1},
    {'refundRequiredAmount': 1000},
    {'remainingDueAmount': 40000},
  ]) {
    test('안전하게 결제할 수 없는 청구서 $patch 는 외부 요청 전에 차단한다', () async {
      await patchInvoice(patch);
      await expectLater(
        payments.prepareCardCheckout(invoiceId, operationId: newId()),
        throwsA(isA<AppFailure>()),
      );
      expect(gateway.orders, isEmpty);
    });
  }

  test('한쪽 완료만 있는 사입과 테스트 사입은 결제 대상에서 제외한다', () async {
    final original = fixture.workspace.request(requestId)!.data;
    for (final patch in <Data>[
      {'status': 'accepted', 'received': 0},
      {'demoBatch': 'test-fixture'},
    ]) {
      await fixture.store.write(fixture.retailer, newId(), (state) {
        state.put('requests', requestId, {...original, ...patch});
        return requestId;
      });
      await expectLater(
        payments.prepareCardCheckout(invoiceId, operationId: newId()),
        throwsA(isA<AppFailure>()),
      );
    }
    expect(gateway.orders, isEmpty);
  });

  test('송금 알림의 입금 확인이 끝나기 전에는 카드 중복 결제를 막는다', () async {
    await fixture.workspace.reportInvoiceReceipt({
      'invoiceId': invoiceId,
      'amount': 10000,
    });
    await expectLater(
      payments.prepareCardCheckout(invoiceId, operationId: newId()),
      throwsA(isA<AppFailure>()),
    );
    expect(gateway.orders, isEmpty);
  });

  for (final change in ['account', 'invoice', 'transfer']) {
    test('결제 준비 중 $change 변경 시 오래된 결제창을 반환하지 않는다', () async {
      final completer = Completer<PaymentCheckout>();
      gateway.prepare = (_) => completer.future;
      final pending = payments.prepareCardCheckout(
        invoiceId,
        operationId: newId(),
      );
      final expectation = expectLater(pending, throwsA(isA<AppFailure>()));
      if (change == 'account') {
        await fixture.session.signIn(fixture.uncle);
      } else if (change == 'invoice') {
        await fixture.session.signIn(fixture.uncle);
        await fixture.workspace.setInvoiceFinalAmount({
          'invoiceId': invoiceId,
          'invoiceVersion': fixture.workspace.invoices.single.version,
          'finalAmount': 45000,
        });
        await fixture.session.signIn(fixture.retailer);
      } else {
        await fixture.workspace.reportInvoiceReceipt({
          'invoiceId': invoiceId,
          'amount': 10000,
        });
      }
      completer.complete(checkoutFor(gateway.orders.single));
      await expectation;
    });
  }

  test('다른 주문·다른 금액·만료·안전하지 않은 URL의 응답은 열지 않는다', () async {
    for (final build in <PaymentCheckout Function(PaymentOrder)>[
      (order) => checkoutFor(order, invoiceId: 'another-invoice'),
      (order) => checkoutFor(order, amount: 1),
      (order) => checkoutFor(order, url: 'http://checkout.example.test'),
      (order) =>
          checkoutFor(order, url: 'https://secret@checkout.example.test'),
      (order) => checkoutFor(order, expiresAt: DateTime(2020)),
    ]) {
      gateway.prepare = (order) async => build(order);
      await expectLater(
        payments.prepareCardCheckout(invoiceId, operationId: newId()),
        throwsA(isA<AppFailure>()),
      );
    }
    expect(fixture.workspace.invoices.single.confirmedReceiptAmount, 0);
  });
}
