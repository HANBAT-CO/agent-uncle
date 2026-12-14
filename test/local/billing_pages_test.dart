import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/domain/order_payment.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/billing_summary.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart'
    show drainClose, drainWork, enter, settle, tapButton;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;
import '../support/request_workflow.dart';

Future<void> _pumpBillingPage(
  WidgetTester tester,
  Fixture fixture,
  Widget page,
) async {
  final services = AppServices(
    session: fixture.session,
    workspace: fixture.workspace,
    attachments: fixture.attachments,
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await drainClose(tester, fixture.close());
  });
  await tester.pumpWidget(AppScope(services: services, child: branded(page)));
  await settle(tester);
}

String _dateOnly(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '${value.year}-$month-$day';
}

Map<String, String> _stringEntryIfPresent(String key, String? value) =>
    value == null ? const {} : {key: value};

Future<String> _prepareInvoice(
  Fixture fixture, {
  String? dueAt,
  bool send = true,
}) async {
  final requestId = await fixture.request();
  await fixture.accept(requestId);
  final paymentId = await fixture.workspace.recordFieldPayment({
    'requestId': requestId,
    'fundingSource': 'personal',
    'settlementKind': 'advance',
    'actualPaidAmount': 100000,
    'cashAllocatedAmount': 100000,
    'customerChargeAmount': 100000,
    'directPaidAmount': 0,
    'supplierFeeAmount': 0,
  });
  final invoiceId = await fixture.workspace.createInvoiceDraft({
    'paymentIds': [paymentId],
    'deliveryFeeAmount': 5000,
    'label': '10월 1차 청구',
    ..._stringEntryIfPresent('dueAt', dueAt),
  });
  final invoice = fixture.workspace.invoices.firstWhere(
    (row) => row.id == invoiceId,
  );
  if (send) await fixture.workspace.sendInvoice(invoice.id, invoice.version);
  final quantity = fixture.workspace.request(requestId)!.quantity;
  await shareResult(
    fixture,
    requestId,
    acquired: quantity,
    backorder: 0,
    needsReply: false,
  );
  final deliveryId = await deliverRequest(fixture, requestId, quantity);
  await receiveDelivery(fixture, deliveryId, quantity);
  return invoiceId;
}

void main() {
  for (final role in AppRole.values) {
    testWidgets('$role 청구 전체 목록은 핵심 정보로 표시하고 상세를 연다', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 844);
      addTearDown(tester.view.reset);
      final fixture = Fixture();
      late String invoiceId;
      await tester.runAsync(() async {
        await fixture.start();
        invoiceId = await _prepareInvoice(fixture);
        await fixture.session.signIn(
          role == AppRole.retailer ? fixture.retailer : fixture.uncle,
        );
      });
      await _pumpBillingPage(
        tester,
        fixture,
        const PageFrame(title: '홈', children: [BillingHistorySection()]),
      );
      if (role == AppRole.uncle) {
        await tester.tap(find.text('청구 전송'));
        await settle(tester);
      }
      await tester.ensureVisible(find.text('청구 내역 모두 보기'));
      await tester.tap(find.text('청구 내역 모두 보기'));
      await settle(tester);
      expect(find.byType(InvoiceListPage), findsOneWidget);
      final card = find.byType(BillingInvoiceCard);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.textContaining('도매상')),
        findsOneWidget,
      );
      expect(find.text('105,000원'), findsOneWidget);
      expect(find.textContaining('사입 업체'), findsOneWidget);
      expect(find.byType(QuantityRow), findsNothing);
      expect(find.textContaining('셔츠'), findsNothing);
      final invoice = fixture.workspace.invoices.single;
      final sentAt = DateTime.parse(invoice.s('sentAt')).toLocal();
      final time =
          '${sentAt.hour.toString().padLeft(2, '0')}:${sentAt.minute.toString().padLeft(2, '0')}';
      expect(
        find.textContaining('발행 ${_dateOnly(sentAt)} $time'),
        findsOneWidget,
      );
      if (role == AppRole.uncle) {
        expect(find.textContaining('소매 매장'), findsOneWidget);
      }
      await tester.tap(find.descendant(of: card, matching: find.byType(Item)));
      await settle(tester);
      expect(
        tester
            .widget<InvoiceDetailPage>(find.byType(InvoiceDetailPage))
            .invoiceId,
        invoiceId,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('작은 화면의 청구 초안에서 선택과 상세 수정 진입을 각각 유지한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 844);
    addTearDown(tester.view.reset);
    final fixture = Fixture();
    late String invoiceId;
    await tester.runAsync(() async {
      await fixture.start();
      invoiceId = await _prepareInvoice(fixture, send: false);
      await fixture.session.signIn(fixture.uncle);
    });
    final services = AppServices(
      session: fixture.session,
      workspace: fixture.workspace,
      attachments: fixture.attachments,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      services.dispose();
      await drainClose(tester, fixture.store.close());
    });
    await tester.pumpWidget(
      AppScope(
        services: services,
        child: branded(const InvoiceListPage(), scale: 180),
      ),
    );
    await settle(tester);
    expect(find.text('105,000원'), findsOneWidget);
    await tester.ensureVisible(find.byType(TdsCheckbox));
    await tester.tap(find.byType(TdsCheckbox));
    await settle(tester);
    expect(
      tester.widget<TdsCheckbox>(find.byType(TdsCheckbox)).checked,
      isTrue,
    );
    expect(find.byType(InvoiceDetailPage), findsNothing);
    final draft = find.descendant(
      of: find.byType(BillingInvoiceCard),
      matching: find.textContaining('도매상'),
    );
    await tester.ensureVisible(draft);
    await tester.tap(draft);
    await settle(tester);
    expect(find.byType(InvoiceDetailPage), findsOneWidget);
    await tester.ensureVisible(find.widgetWithText(TdsTextButton, '이전'));
    await tester.tap(find.widgetWithText(TdsTextButton, '이전'));
    await settle(tester);
    expect(find.text('청구서 수정'), findsOneWidget);
    expect(fixture.workspace.invoices.single.id, invoiceId);
    expect(fixture.workspace.invoices.single.status, 'draft');
    expect(tester.takeException(), isNull);
  });

  testWidgets('기존 초안도 이전으로 돌아가 수정한 뒤 한 번 확인하고 발행한다', (tester) async {
    final fixture = Fixture();
    late String invoiceId;
    await tester.runAsync(() async {
      await fixture.start();
      invoiceId = await _prepareInvoice(fixture, send: false);
      await fixture.session.signIn(fixture.uncle);
    });
    await _pumpBillingPage(
      tester,
      fixture,
      InvoiceDetailPage(invoiceId: invoiceId),
    );

    expect(find.text('청구 상세'), findsOneWidget);
    expect(find.byType(Field), findsNothing);
    expect(find.byType(Section), findsOneWidget);
    await tester.tap(find.widgetWithText(TdsTextButton, '이전'));
    await settle(tester);
    expect(find.text('청구서 수정'), findsOneWidget);
    await enter(tester, '배송비', '3000');
    await tapButton(tester, '청구서 확인');
    await settle(tester);
    var invoice = fixture.workspace.invoices.single;
    expect(invoice.status, 'draft');
    expect(invoice.deliveryFeeAmount, 3000);
    expect(find.text('총 청구 103,000원'), findsOneWidget);

    await tapButton(tester, '청구서 발행');
    expect(find.text('청구서를 발송하시겠어요?'), findsOneWidget);
    expect(find.text('받는 사람: 소매 매장'), findsOneWidget);
    expect(find.text('총 청구 금액: 103,000원'), findsOneWidget);
    await tester.tap(find.text('취소').last);
    await settle(tester);
    expect(fixture.workspace.invoices.single.status, 'draft');
    await tapButton(tester, '청구서 발행');
    await tester.tap(find.text('발송').last);
    await settle(tester);
    await settle(tester);
    invoice = fixture.workspace.invoices.single;
    expect(invoice.status, 'sent');
    expect(invoice.adjustedTotalAmount, 103000);
    expect(find.text('청구서 발행'), findsNothing);
    expect(find.widgetWithText(TdsTextButton, '이전'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('현장 지급 페이지가 기록을 남기고 기존 지급을 보여 준다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 844);
    addTearDown(tester.view.reset);
    final fixture = Fixture();
    late String requestId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await fixture.request();
      await fixture.accept(requestId);
    });
    await _pumpBillingPage(
      tester,
      fixture,
      FieldPaymentPage(requestId: requestId),
    );

    expect(find.text('현장 지급'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await enter(tester, '실제 지급액', '105000');
    await enter(tester, '배분할 실제 현금', '70000');
    await enter(tester, '고객 부담액', '100000');
    await enter(tester, '고객 직접 결제액', '30000');
    await enter(tester, '도매처 수수료·차액', '5000');
    await enter(tester, '메모', '현장 확인 완료');
    await tapButton(tester, '현장 지급 기록');
    await settle(tester);

    expect(find.textContaining('이미 기록한 지급'), findsOneWidget);
    expect(find.textContaining('청구 반영'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('0원 현장 지급도 기록할 수 있다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await fixture.request();
      await fixture.accept(requestId);
    });

    await _pumpBillingPage(
      tester,
      fixture,
      FieldPaymentPage(requestId: requestId),
    );

    await enter(tester, '실제 지급액', '0');
    await enter(tester, '메모', '0원 확인');
    await tapButton(tester, '현장 지급 기록');
    await settle(tester);

    final payment = fixture.workspace.fieldPayments.singleWhere(
      (row) => row.requestId == requestId,
    );
    expect(payment.actualPaidAmount, 0);
    expect(find.textContaining('이미 기록한 지급'), findsOneWidget);
    expect(find.text('0원 확인'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('배분 완료된 지급도 기존 배분을 개별 수정할 수 있다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    late String allocationId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await fixture.request();
      await fixture.accept(requestId);
      final paymentId = await fixture.workspace.recordFieldPayment({
        'requestId': requestId,
        'fundingSource': 'personal',
        'settlementKind': 'advance',
        'actualPaidAmount': 100000,
        'cashAllocatedAmount': 100000,
        'customerChargeAmount': 100000,
        'directPaidAmount': 0,
        'supplierFeeAmount': 0,
      });
      allocationId = fixture.workspace.supplierPaymentAllocations
          .firstWhere((row) => row.paymentId == paymentId)
          .id;
    });

    await _pumpBillingPage(
      tester,
      fixture,
      FieldPaymentPage(requestId: requestId),
    );

    expect(find.text('이 배분 수정'), findsOneWidget);
    await tapButton(tester, '이 배분 수정');
    await settle(tester);

    expect(find.text('배분 수정 저장'), findsOneWidget);
    final allocationCash = find.widgetWithText(Field, '배분할 실제 현금').last;
    await tester.ensureVisible(allocationCash);
    await tester.enterText(
      find.descendant(of: allocationCash, matching: find.byType(EditableText)),
      '95000',
    );
    await enter(tester, '배분할 고객 부담액', '100000');
    await enter(tester, '배분할 직접 결제액', '0');
    await enter(tester, '배분할 수수료·차액', '5000');
    await enter(tester, '배분 메모', '배분 수정 완료');
    await tapButton(tester, '배분 수정 저장');
    await settle(tester);

    final allocation = fixture.workspace.supplierPaymentAllocations.firstWhere(
      (row) => row.id == allocationId,
    );
    expect(allocation.cashAllocatedAmount, 95000);
    expect(allocation.customerChargeAmount, 100000);
    expect(allocation.directPaidAmount, 0);
    expect(allocation.supplierFeeAmount, 5000);
    expect(allocation.note, '배분 수정 완료');
    expect(allocation.version, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('빈 submitted 맵은 현장 지급 폼을 고정하지 않는다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await fixture.request();
      await fixture.accept(requestId);
      await fixture.workspace
          .saveWorkflowInput('billing-field-payment:$requestId', {
            'actualPaidAmount': '120000',
            'note': '다시 입력',
            'operationId': 'stale-op',
            'submitted': <String, Object?>{},
          });
    });

    await _pumpBillingPage(
      tester,
      fixture,
      FieldPaymentPage(requestId: requestId),
    );

    expect(find.textContaining('전송 확인 중'), findsNothing);
    await enter(tester, '메모', '수정 후 재시도');
    await tapButton(tester, '현장 지급 기록');
    await settle(tester);

    expect(find.textContaining('이미 기록한 지급'), findsOneWidget);
    expect(find.text('수정 후 재시도'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('운영 계좌 송금 신고는 삼촌이 확인할 수 없고 운영 확인을 기다린다', (tester) async {
    final fixture = Fixture();
    late String invoiceId;
    await tester.runAsync(() async {
      await fixture.start();
      invoiceId = await _prepareInvoice(fixture);
      await fixture.session.signIn(fixture.retailer);
    });
    await _pumpBillingPage(
      tester,
      fixture,
      InvoiceDetailPage(invoiceId: invoiceId),
    );

    await enter(tester, '송금 금액', '60000');
    await tapButton(tester, '송금 알림 남기기');
    await settle(tester);

    expect(find.text('확인 대기'), findsWidgets);
    expect(find.text('1건 · 60,000원'), findsOneWidget);
    expect(fixture.workspace.invoiceReceipts.single.status, 'reported');

    await tester.pumpWidget(const SizedBox());
    await drainWork(tester, fixture.session.signIn(fixture.uncle));
    await tester.pumpWidget(
      AppScope(
        services: AppServices(
          session: fixture.session,
          workspace: fixture.workspace,
          attachments: fixture.attachments,
        ),
        child: branded(InvoiceDetailPage(invoiceId: invoiceId)),
      ),
    );
    await settle(tester);

    expect(find.text('회수 확인'), findsNothing);
    expect(find.text('송금 알림 반려'), findsNothing);
    expect(find.textContaining('운영 확인 대기'), findsWidgets);

    final invoice = fixture.workspace.invoices.firstWhere(
      (row) => row.id == invoiceId,
    );
    expect(invoice.confirmedReceiptAmount, 0);
    expect(invoice.remainingDueAmount, 105000);
    expect(fixture.workspace.invoiceReceipts.single.status, 'reported');
    expect(tester.takeException(), isNull);
  });

  testWidgets('청구 상세는 기존 문의와 송금 이력이 있어도 거래처와 요약만 표시한다', (tester) async {
    final fixture = Fixture();
    late String invoiceId;
    await tester.runAsync(() async {
      await fixture.start();
      invoiceId = await _prepareInvoice(
        fixture,
        dueAt: _dateOnly(DateTime.now().subtract(const Duration(days: 1))),
      );
      final invoice = fixture.workspace.invoices.firstWhere(
        (row) => row.id == invoiceId,
      );
      await fixture.session.signIn(fixture.retailer);
      await fixture.workspace.reportInvoiceReceipt({
        'invoiceId': invoice.id,
        'amount': 60000,
        'paidToId': platformPayeeId,
        'note': '오늘 송금했어요',
      });
      await fixture.workspace.flagInvoiceInquiry({
        'invoiceId': invoice.id,
        'note': '정산 금액 확인 부탁드려요',
      });
      await fixture.session.signIn(fixture.uncle);
    });

    await _pumpBillingPage(
      tester,
      fixture,
      const InvoiceListPage(initialTab: BillingHistoryTab.uncleIssued),
    );

    expect(find.text('105,000원'), findsOneWidget);
    expect(find.textContaining('기한 지남'), findsNothing);
    expect(find.text('확인 대기'), findsNothing);
    expect(find.byType(QuantityRow), findsNothing);

    await tester.pumpWidget(
      AppScope(
        services: AppServices(
          session: fixture.session,
          workspace: fixture.workspace,
          attachments: fixture.attachments,
        ),
        child: branded(InvoiceDetailPage(invoiceId: invoiceId)),
      ),
    );
    await settle(tester);

    expect(find.widgetWithText(Section, '청구 요약'), findsOneWidget);
    expect(find.byType(Section), findsOneWidget);
    expect(find.byType(Field), findsNothing);
    expect(find.text('입금 기한'), findsOneWidget);
    for (final removed in [
      '최종 발행 금액',
      '금액 문의',
      '회수 처리',
      '조정',
      '선택한 문의 해결',
      '송금 알림 반려',
      '운영 계좌 입금',
    ]) {
      expect(find.text(removed), findsNothing);
    }

    final inquiry = fixture.workspace.invoiceInquiries.single;
    final receipt = fixture.workspace.invoiceReceipts.single;
    expect(inquiry.status, 'open');
    expect(receipt.status, 'reported');
    expect(tester.takeException(), isNull);
  });

  testWidgets('소매 홈 청구 섹션은 송금 상태별 탭으로 청구서를 나눈다', (tester) async {
    final fixture = Fixture();
    await tester.runAsync(() async {
      await fixture.start();
      await _prepareInvoice(fixture);
      final paidInvoiceId = await _prepareInvoice(fixture);
      await fixture.session.signIn(fixture.retailer);
      final paidInvoice = fixture.workspace.invoices.firstWhere(
        (row) => row.id == paidInvoiceId,
      );
      await fixture.workspace.reportInvoiceReceipt({
        'invoiceId': paidInvoice.id,
        'amount': paidInvoice.adjustedTotalAmount,
        'paidToId': platformPayeeId,
      });
    });

    await _pumpBillingPage(tester, fixture, const BillingHistorySection());

    expect(find.text('청구, 입금 현황'), findsOneWidget);
    expect(find.text('받은 청구서'), findsNothing);
    expect(find.text('송금 전 청구서'), findsOneWidget);
    expect(find.text('105,000원'), findsOneWidget);
    expect(find.byType(QuantityRow), findsNothing);

    await tester.tap(find.text('송금 완료').first);
    await settle(tester);
    expect(find.text('105,000원'), findsOneWidget);
    expect(find.byType(QuantityRow), findsNothing);
  });

  testWidgets('삼촌 홈 청구 섹션은 초안과 발행 가능 주문을 중복 없이 구분한다', (tester) async {
    final fixture = Fixture();
    await tester.runAsync(() async {
      await fixture.start();
      await _prepareInvoice(fixture, send: false);
      final requestId = await createRetailerRequest(fixture, product: '바지');
      await acceptRequest(fixture, requestId);
      await shareResult(
        fixture,
        requestId,
        acquired: 3,
        backorder: 0,
        needsReply: false,
      );
      final deliveryId = await deliverRequest(fixture, requestId, 3);
      await receiveDelivery(fixture, deliveryId, 3);
      await fixture.session.signIn(fixture.uncle);
    });

    await _pumpBillingPage(tester, fixture, const BillingHistorySection());

    expect(find.text('청구, 회수 현황'), findsOneWidget);
    expect(find.text(billingDraftGroupTitle), findsOneWidget);
    expect(find.text('발행 가능한 주문'), findsOneWidget);
    expect(find.textContaining('동대문 도매상'), findsOneWidget);
    expect(find.text('확정 수량'), findsNothing);
    expect(find.text('바지'), findsNothing);
    expect(find.text('셔츠'), findsNothing);

    await tester.tap(find.textContaining('동대문 도매상').first);
    await settle(tester);
    expect(find.text('현장 지급'), findsOneWidget);
  });
}
