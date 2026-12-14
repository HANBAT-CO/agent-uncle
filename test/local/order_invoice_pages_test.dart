import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/data/billing_commands.dart';
import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/domain/order_payment.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/local/presentation/uncle_orders.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart'
    show drainClose, drainWork, enter, settle, tapButton;
import 'brand_surfaces_test.dart' show branded;
import 'request_completion_detail_test.dart' show patchRequestRecord;
import 'workspace_test.dart' show Fixture;

Future<String> _order(Fixture f, {bool received = false}) async {
  await f.start();
  final id = newId();
  await f.workspace.saveDraft(id, {
    'requestType': 'wholesaler',
    'uncleId': f.uncle,
    'wholesalers': [
      {'wholesaler': '첫 도매처', 'location': 'A동 1층', 'paymentMode': 'review'},
      {'wholesaler': '두 번째 도매처', 'location': 'B동 2층', 'paymentMode': 'review'},
    ],
    'address': '서울시 중구',
    'addressDetail': '101호',
  });
  await f.workspace.sendDraft(id, 'send-$id');
  await f.accept(id);
  if (received) {
    await f.workspace.workflow('wf.billing.completeOrderPurchase', {
      'requestId': id,
      'version': f.workspace.request(id)!.version,
    }, 'purchase-$id');
    await f.session.signIn(f.retailer);
    await f.workspace.workflow('wf.billing.completeOrderReceipt', {
      'requestId': id,
      'version': f.workspace.request(id)!.version,
    }, 'receive-$id');
    await f.session.signIn(f.uncle);
  }
  return id;
}

AppServices _services(WidgetTester tester, Fixture f) {
  final services = AppServices(
    session: f.session,
    workspace: f.workspace,
    attachments: f.attachments,
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await drainClose(tester, f.store.close());
  });
  return services;
}

Future<void> _show(WidgetTester tester, AppServices app, Widget page) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(AppScope(services: app, child: branded(page)));
  await settle(tester);
}

Future<void> _confirm(WidgetTester tester, {String label = '확인'}) async {
  await tester.tap(find.text(label).last);
  await settle(tester);
  await settle(tester);
}

Future<void> _waitForIssuedDetail(WidgetTester tester) async {
  // DB 발행 이후 입력 삭제와 미리보기 라우트 제거까지 완료되어야 한다.
  for (var i = 0; i < 10 && find.text('청구서 발행').evaluate().isNotEmpty; i++) {
    await settle(tester);
  }
  expect(find.text('청구서 발행'), findsNothing);
}

Data _invoiceArguments(Fixture f, String id) => {
  'requestId': id,
  'version': f.workspace.request(id)!.version,
  'goods': [
    {'wholesaler': '첫 도매처', 'amount': 100000},
    {'wholesaler': '두 번째 도매처', 'amount': 200000},
  ],
  'deliveryFeeAmount': 5000,
  'paymentIds': <String>[],
  'paymentVersions': <String, int>{},
};

Future<String> _issue(Fixture f, String id) =>
    f.workspace.issueOrderInvoice(_invoiceArguments(f, id));

// 현재 화면의 로그인은 유지하고 상대방의 작업이 도착하는 상황을 재현한다.
Future<void> _remoteWorkflow(
  Fixture f,
  String actor,
  String command,
  Data args,
) => f.store
    .write(actor, newId(), (state) => applyBilling(state, actor, command, args))
    .then((_) {});

void main() {
  testWidgets('청구 상세에서 이전으로 돌아가 수정하고 확인을 한 번 거쳐 발행한다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f, received: true));
    final app = _services(tester, f);
    await _show(tester, app, OrderInvoicePage(requestId: id));
    await enter(tester, '첫 도매처 상품값', '100000');
    await enter(tester, '두 번째 도매처 상품값', '200000');
    await enter(tester, '배송비', '5000');
    await tapButton(tester, '청구서 확인');
    expect(find.text('청구 상세'), findsOneWidget);
    expect(find.byType(Field), findsNothing);
    expect(find.text('305,000원'), findsOneWidget);
    expect(f.workspace.invoices, isEmpty);
    expect(f.workspace.fieldPayments, isEmpty);
    expect(find.byType(Section), findsOneWidget);

    await tester.tap(find.widgetWithText(TdsTextButton, '이전'));
    await settle(tester);
    for (final entry in {
      '첫 도매처 상품값': '100000',
      '두 번째 도매처 상품값': '200000',
      '배송비': '5000',
    }.entries) {
      expect(
        tester
            .widget<Field>(find.widgetWithText(Field, entry.key))
            .controller
            .text,
        entry.value,
      );
    }
    await enter(tester, '배송비', '3000');
    await tapButton(tester, '청구서 확인');
    expect(find.text('303,000원'), findsOneWidget);
    await tapButton(tester, '청구서 발행');
    expect(find.text('청구서를 발송하시겠어요?'), findsOneWidget);
    expect(find.text('총 청구 금액: 303,000원'), findsOneWidget);
    expect(find.text('받는 사람: 소매 매장'), findsOneWidget);
    await tester.tap(find.text('취소').last);
    await settle(tester);
    expect(f.workspace.invoices, isEmpty);
    await tapButton(tester, '청구서 발행');
    await _confirm(tester, label: '발송');
    await _waitForIssuedDetail(tester);
    expect(f.workspace.invoices.single.adjustedTotalAmount, 303000);
    expect(f.workspace.invoices.single.status, 'sent');
    expect(f.workspace.fieldPayments, hasLength(2));
    expect(find.byType(InvoiceDetailPage), findsOneWidget);
    expect(find.text('청구서 발행'), findsNothing);
    expect(find.byType(Field), findsNothing);
    expect(find.byType(Section), findsOneWidget);
    expect(find.text(platformBankAccount), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('미리보기 뒤 변경된 주문을 낡은 내용으로 발행하지 않는다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f, received: true));
    final app = _services(tester, f);
    await _show(tester, app, OrderInvoicePage(requestId: id));
    await enter(tester, '첫 도매처 상품값', '100000');
    await enter(tester, '두 번째 도매처 상품값', '200000');
    await tapButton(tester, '청구서 확인');
    await drainWork(
      tester,
      patchRequestRecord(
        f,
        id,
        (current) => {...current, 'version': numberOf(current, 'version') + 1},
      ),
    );
    await tapButton(tester, '청구서 발행');
    await _confirm(tester, label: '발송');
    expect(f.workspace.invoices, isEmpty);
    expect(f.workspace.fieldPayments, isEmpty);
    expect(
      find.text('다른 작업으로 내용이 변경됐어요. 최신 내용을 확인하고 다시 시도해 주세요.'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TdsTextButton, '이전'));
    await settle(tester);
    await tapButton(tester, '청구서 확인');
    await tapButton(tester, '청구서 발행');
    await _confirm(tester, label: '발송');
    expect(f.workspace.invoices.single.adjustedTotalAmount, 300000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('업무 목록에서 수령한 도매처 주문을 누르면 청구서 작성으로 바로 이동한다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f, received: true));
    await _show(
      tester,
      _services(tester, f),
      const PageFrame(
        title: '업무',
        children: [
          UncleOrdersSection(initialFilter: UncleOrderFilter.delivered),
        ],
      ),
    );
    final orderRow = find
        .descendant(
          of: find.byKey(ValueKey('uncle-order-$id')),
          matching: find.byType(TdsListRow),
        )
        .first;
    await tester.ensureVisible(orderRow);
    await tester.tap(orderRow);
    await settle(tester);
    expect(find.byType(OrderInvoicePage), findsOneWidget);
    expect(find.text('청구서 확인'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('양쪽 완료 확인 후 청구 발행과 운영 계좌 송금 알림까지 이어진다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async {
      id = await _order(f);
      await f.session.signIn(f.retailer);
    });
    final app = _services(tester, f);
    await _show(tester, app, RequestDetailPage(id));
    expect(find.text('수령 완료'), findsOneWidget);
    expect(f.workspace.request(id)!.receiptComplete, isFalse);

    await tapButton(tester, '수령 완료');
    await _confirm(tester);
    expect(f.workspace.request(id)!.receiptComplete, isFalse);
    expect(f.workspace.request(id)!.retailerReceiptConfirmed, isTrue);
    expect(f.workspace.request(id)!.awaitingCompletionConfirmation, isTrue);
    expect(f.workspace.request(id)!.paymentComplete, isFalse);
    expect(find.text('청구서 대기'), findsOneWidget);
    expect(find.text('요청 관리'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await drainWork(tester, f.session.signIn(f.uncle));
    await _show(tester, app, RequestDetailPage(id));
    await tapButton(tester, '사입 완료');
    await _confirm(tester);
    expect(f.workspace.request(id)!.receiptComplete, isTrue);
    expect(f.workspace.request(id)!.awaitingCompletionConfirmation, isFalse);
    expect(find.byType(OrderInvoicePage), findsOneWidget);
    expect(find.text('요청 관리'), findsNothing);
    expect(find.text('입금·정산'), findsNothing);
    await enter(tester, '첫 도매처 상품값', '100000');
    await enter(tester, '두 번째 도매처 상품값', '200000');
    await enter(tester, '배송비', '5000');
    await tapButton(tester, '청구서 확인');
    await tapButton(tester, '청구서 발행');
    expect(find.text('청구서를 발송하시겠어요?'), findsOneWidget);
    expect(find.text('받는 사람: 소매 매장'), findsOneWidget);
    await _confirm(tester, label: '발송');

    final invoice = f.workspace.invoices.single;
    expect(invoice.adjustedTotalAmount, 305000);
    expect(invoice.status, isNot('draft'));
    expect(f.workspace.fieldPayments, hasLength(2));
    expect(f.workspace.workflowInput('billing-order:$id'), isEmpty);
    expect(find.byType(InvoiceDetailPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await drainWork(tester, f.session.signIn(f.retailer));
    await _show(tester, app, RequestDetailPage(id));
    expect(find.byType(InvoiceDetailPage), findsOneWidget);
    expect(find.text(platformBankName), findsOneWidget);
    expect(find.text(platformBankAccount), findsOneWidget);
    expect(find.text(platformBankHolder), findsOneWidget);
    expect(find.textContaining('카드결제'), findsNothing);
    await enter(tester, '송금 금액', '305000');
    await tapButton(tester, '송금 알림 남기기');
    expect(f.workspace.invoiceReceipts.single.status, 'reported');
    expect(f.workspace.invoices.single.confirmedReceiptAmount, 0);
    expect(f.workspace.request(id)!.b('paymentConfirmed'), isFalse);
    expect(find.textContaining('운영 확인 대기'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('양쪽 완료 확인 전에는 주문 청구서를 발행할 수 없다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f));
    await _show(tester, _services(tester, f), OrderInvoicePage(requestId: id));
    expect(find.text('청구서 발행'), findsNothing);
    expect(find.textContaining('모두 확인되면'), findsOneWidget);
    expect(f.workspace.invoices, isEmpty);
  });

  testWidgets('삼촌이 먼저 완료하면 금액 입력을 보존한 채 수령 확인 후 발행한다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f));
    final app = _services(tester, f);
    await _show(tester, app, RequestDetailPage(id));
    await tapButton(tester, '사입 완료');
    await _confirm(tester);
    expect(find.byType(OrderInvoicePage), findsOneWidget);
    expect(find.text('요청 관리'), findsNothing);
    final waiting = find.widgetWithText(ActionButton, '소매업자 수령 확인 대기');
    expect(tester.widget<ActionButton>(waiting).enabled, isFalse);
    await enter(tester, '첫 도매처 상품값', '100000');
    await enter(tester, '두 번째 도매처 상품값', '200000');
    await enter(tester, '배송비', '5000');
    expect(f.workspace.invoices, isEmpty);

    await drainWork(
      tester,
      _remoteWorkflow(f, f.retailer, 'billing.completeOrderReceipt', {
        'requestId': id,
        'version': f.workspace.request(id)!.version,
      }),
    );
    await settle(tester);
    expect(
      tester.widget<Field>(find.widgetWithText(Field, '배송비')).controller.text,
      '5000',
    );
    expect(find.text('청구서 확인'), findsOneWidget);
    await tapButton(tester, '청구서 확인');
    await tapButton(tester, '청구서 발행');
    await _confirm(tester, label: '발송');
    expect(f.workspace.invoices.single.adjustedTotalAmount, 305000);
    expect(find.byType(InvoiceDetailPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('소매업자 청구서 대기는 발행 시 청구 상세로 바로 갱신된다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async {
      id = await _order(f, received: true);
      await f.session.signIn(f.retailer);
    });
    final app = _services(tester, f);
    await _show(tester, app, RequestDetailPage(id));
    expect(find.text('청구서 대기'), findsOneWidget);
    await drainWork(
      tester,
      _remoteWorkflow(
        f,
        f.uncle,
        'billing.issueOrderInvoice',
        _invoiceArguments(f, id),
      ),
    );
    await settle(tester);
    expect(find.text('청구서 대기'), findsNothing);
    expect(find.byType(InvoiceDetailPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('청구서 작성과 발행 후 상단에 거래처와 실제 수령 확인 시각을 표시한다', (tester) async {
    final f = Fixture();
    late String id;
    const receiptTime = '2026-10-17T03:04:00Z';
    await tester.runAsync(() async {
      id = await _order(f, received: true);
      await patchRequestRecord(
        f,
        id,
        (current) => {
          ...current,
          'receiptConfirmedAt': receiptTime,
          'receivedAt': '2026-10-18T03:04:00Z',
          'updatedAt': '2026-10-19T03:04:00Z',
        },
      );
    });
    final app = _services(tester, f);
    await _show(tester, app, OrderInvoicePage(requestId: id));
    final info = find.byKey(ValueKey('invoice-order-info:$id'));
    void expectInformationBefore(String nextSection) {
      for (final text in [
        '첫 도매처 · A동 1층',
        '두 번째 도매처 · B동 2층',
        '소매 매장',
        '서울시 중구 101호',
        '2026년 ${displayTime(receiptTime)}',
      ]) {
        expect(
          find.descendant(of: info, matching: find.text(text)),
          findsOneWidget,
        );
      }
      expect(
        tester.getTopLeft(info).dy,
        lessThan(tester.getTopLeft(find.byType(Section).first).dy),
      );
      expect(find.widgetWithText(Section, nextSection), findsOneWidget);
    }

    expectInformationBefore('상품값·배송비');
    await drainWork(tester, _issue(f, id).then((_) {}));
    final invoiceId = f.workspace.invoices.single.id;
    await _show(tester, app, InvoiceDetailPage(invoiceId: invoiceId));
    expectInformationBefore('청구 요약');
    expect(tester.takeException(), isNull);
  });

  testWidgets('상품값과 배송비 추가 버튼은 각 입력에 누적하고 다시 열어도 복원한다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f, received: true));
    final app = _services(tester, f);
    await _show(tester, app, OrderInvoicePage(requestId: id));
    String value(String label) =>
        tester.widget<Field>(find.widgetWithText(Field, label)).controller.text;
    Future<void> add(String field, int amount) async {
      final button = find.byKey(ValueKey('invoice-add:$field:$amount'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester);
    }

    for (final increment in [1000, 5000, 10000, 100000]) {
      await add('첫 도매처', increment);
    }
    await add('첫 도매처', 1000);
    expect(value('첫 도매처 상품값'), '117000');
    expect(value('두 번째 도매처 상품값'), isEmpty);
    await add('두 번째 도매처', 5000);
    for (final increment in [100, 500, 1000]) {
      await add('deliveryFee', increment);
    }
    expect(value('배송비'), '1600');
    for (final increment in [5000, 10000, 100000]) {
      expect(
        find.byKey(ValueKey('invoice-add:deliveryFee:$increment')),
        findsNothing,
      );
    }
    expect(find.text('123,600원'), findsOneWidget);
    await _show(tester, app, OrderInvoicePage(requestId: id));
    expect(value('첫 도매처 상품값'), '117000');
    expect(value('두 번째 도매처 상품값'), '5000');
    expect(value('배송비'), '1600');
    await tapButton(tester, '청구서 확인');
    await tapButton(tester, '청구서 발행');
    await _confirm(tester, label: '발송');
    expect(f.workspace.invoices.single.adjustedTotalAmount, 123600);
    expect(tester.takeException(), isNull);
  });

  testWidgets('추가 버튼은 잘못된 입력과 상한 초과를 덮어쓰지 않는다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f, received: true));
    await _show(tester, _services(tester, f), OrderInvoicePage(requestId: id));
    final button = find.byKey(const ValueKey('invoice-add:첫 도매처:1000'));
    for (final invalid in ['100.5', '-1', '문자', '${0x7fffffff}']) {
      await enter(tester, '첫 도매처 상품값', invalid);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester);
      final field = tester.widget<Field>(
        find.widgetWithText(Field, '첫 도매처 상품값'),
      );
      expect(field.controller.text, invalid);
      expect(field.error, isNotNull);
    }
    expect(f.workspace.invoices, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('상품값 누락과 소수 금액을 표시하고 발행하지 않는다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f, received: true));
    await _show(tester, _services(tester, f), OrderInvoicePage(requestId: id));
    await enter(tester, '첫 도매처 상품값', '100.5');
    await tapButton(tester, '청구서 확인');
    expect(find.text('상품값을 0 이상의 정수로 입력해 주세요.'), findsNWidgets(2));
    expect(f.workspace.invoices, isEmpty);
    expect(f.workspace.fieldPayments, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('기존 지급 금액을 재사용하고 이미 발행한 주문은 청구서를 연다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async {
      id = await _order(f, received: true);
      await f.workspace.recordFieldPayment({
        'requestId': id,
        'wholesaler': '첫 도매처',
        'fundingSource': 'personal',
        'settlementKind': 'advance',
        'actualPaidAmount': 120000,
        'cashAllocatedAmount': 120000,
        'customerChargeAmount': 120000,
        'directPaidAmount': 0,
        'supplierFeeAmount': 0,
      });
    });
    final app = _services(tester, f);
    await _show(tester, app, OrderInvoicePage(requestId: id));
    expect(find.widgetWithText(Field, '첫 도매처 상품값'), findsNothing);
    expect(find.text('이미 기록한 지급 금액을 청구서에 반영해요.'), findsOneWidget);
    await enter(tester, '배송비', '3000');
    await tapButton(tester, '청구서 확인');
    await tapButton(tester, '청구서 발행');
    await _confirm(tester, label: '발송');
    expect(f.workspace.fieldPayments, hasLength(1));
    expect(f.workspace.invoices.single.adjustedTotalAmount, 123000);
    final invoiceId = f.workspace.invoices.single.id;
    await _show(tester, app, OrderInvoicePage(requestId: id));
    expect(
      tester
          .widget<InvoiceDetailPage>(find.byType(InvoiceDetailPage))
          .invoiceId,
      invoiceId,
    );
    expect(find.text('청구서 발행'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('청구 입력을 다시 열면 도매처별 금액과 배송비를 복원한다', (tester) async {
    final f = Fixture();
    late String id;
    await tester.runAsync(() async => id = await _order(f, received: true));
    final app = _services(tester, f);
    await _show(tester, app, OrderInvoicePage(requestId: id));
    await enter(tester, '첫 도매처 상품값', '40000');
    await enter(tester, '배송비', '2500');
    await _show(tester, app, OrderInvoicePage(requestId: id));
    final goods = tester.widget<Field>(find.widgetWithText(Field, '첫 도매처 상품값'));
    final delivery = tester.widget<Field>(find.widgetWithText(Field, '배송비'));
    expect(goods.controller.text, '40000');
    expect(delivery.controller.text, '2500');
    expect(f.workspace.invoices, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
