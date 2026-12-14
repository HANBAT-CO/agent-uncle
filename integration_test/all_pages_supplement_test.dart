import 'dart:async';

import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/core/presentation/app_splash.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/account_deletion.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/delivery.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/order_history.dart';
import 'package:agent_uncle/local/presentation/payment_management.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/local/presentation/retailer_orders.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:agent_uncle/local/presentation/uncle_orders.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../test/local/billing_history_test.dart' show seedInvoice;
import '../test/local/workspace_test.dart' show Fixture;
import '../test/support/service_region_picker.dart';
import 'all_pages_capture.dart';

// 운영 데이터에 쓰지 않고 같은 앱 화면을 메모리 저장소로 촬영한다.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  final platform = ios ? 'ios' : 'android';
  var converted = false;
  setUp(() => converted = false);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 120));
      if (!tester.binding.hasScheduledFrame) break;
    }
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (!ios && !converted) {
      await binding.convertFlutterSurfaceToImage();
      converted = true;
      await settle(tester);
    }
    expect(tester.takeException(), isNull, reason: name);
    await captureAllPageContent(
      tester,
      binding,
      'design-$platform-supplement-$name',
    );
  }

  Future<void> open(WidgetTester tester, Widget page) async {
    unawaited(openPage(tester.element(find.byType(HomeTabPage).first), page));
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    final button = find.byType(TdsTopNavigationBackButton).hitTestable();
    if (button.evaluate().isNotEmpty) {
      await tester.tap(button.first);
    } else {
      await tester.binding.handlePopRoute();
    }
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.widgetWithText(TdsButton, label).last;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  Future<void> tab(WidgetTester tester, int index) async {
    final bar = tester.widget<TdsLiquidTabBar>(find.byType(TdsLiquidTabBar));
    expect(await bar.onSelected(index), isTrue);
    await settle(tester);
  }

  Future<void> boot(
    WidgetTester tester,
    Fixture f, {
    Future<void> Function()? prepare,
  }) async {
    late AppServices services;
    await tester.runAsync(() async {
      await f.start();
      await f.session.finishOnboarding();
      if (prepare != null) await prepare();
      services = AppServices(
        session: f.session,
        workspace: f.workspace,
        attachments: f.attachments,
      );
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      services.dispose();
      await f.store.close();
    });
    await tester.pumpWidget(AgentUncleApp(services: services));
    await settle(tester);
  }

  Future<void> enter(WidgetTester tester, String label, String value) async {
    final input = find
        .descendant(
          of: find.byWidgetPredicate((w) => w is Field && w.label == label),
          matching: find.byType(EditableText),
        )
        .first;
    await tester.ensureVisible(input);
    await tester.enterText(input, value);
    await settle(tester);
  }

  Future<String> order(Fixture f, String name) => f.wholesalerRequest(
    wholesalers: [
      {'wholesaler': name, 'location': '디오트 2층 21호', 'paymentMode': 'advance'},
      {'wholesaler': '라온', 'location': '청평화 1층 12호', 'paymentMode': 'direct'},
    ],
  );

  Future<void> complete(Fixture f, String id) async {
    await f.accept(id);
    await f.workspace.workflow('wf.billing.completeOrderPurchase', {
      'requestId': id,
      'version': f.workspace.request(id)!.version,
    }, newId());
    await f.session.signIn(f.retailer);
    await f.workspace.workflow('wf.billing.completeOrderReceipt', {
      'requestId': id,
      'version': f.workspace.request(id)!.version,
    }, newId());
  }

  testWidgets('시작 화면과 두 역할 빈 화면, 설정, 결제 관리를 촬영한다', (tester) async {
    final f = Fixture();
    await boot(tester, f);
    await open(tester, const AppSplashScreen());
    await capture(tester, 'splash');
    await back(tester);
    for (final role in AppRole.values) {
      await tester.runAsync(
        () => f.session.signIn(role == AppRole.retailer ? f.retailer : f.uncle),
      );
      await settle(tester);
      await tab(tester, 0);
      await capture(tester, '${role.name}-home-empty');
      await tab(tester, 1);
      await capture(tester, '${role.name}-work-empty');
      await tab(tester, 2);
      await capture(tester, '${role.name}-chats-empty');
      await open(tester, const PaymentManagementPage());
      await capture(tester, '${role.name}-payments-empty');
      await back(tester);
      await tab(tester, 4);
      await tester.ensureVisible(find.text('사업자 서류'));
      await tester.tap(find.text('사업자 서류'));
      await settle(tester);
      await capture(tester, '${role.name}-business-documents');
      await back(tester);
    }
    await tap(tester, '로그아웃');
    await capture(tester, 'logout-confirm');
    await tap(tester, '취소');
    await open(tester, const AccountDeletionPage());
    final checkbox = find.byType(TdsCheckbox).last;
    await tester.ensureVisible(checkbox);
    await tester.tap(checkbox);
    await settle(tester);
    await tap(tester, '회원 탈퇴하기');
    await capture(tester, 'account-deletion-confirm');
    await tap(tester, '취소');
  });

  testWidgets('사입삼촌 가입 지역과 은행 선택을 촬영한다', (tester) async {
    final f = Fixture();
    await boot(
      tester,
      f,
      prepare: () async {
        await f.session.createAccount('사입 가입 촬영');
        await f.session.chooseRole(AppRole.uncle);
        await f.session.saveProfile({
          'contact': '김한밭',
          'phone': '01098765432',
          'bankName': '우리은행',
          'bankAccount': '123456789012',
          'bankHolder': '김한밭',
          'pickupArea': '서울 중구',
          'deliveryArea': '대전 유성구',
          'fee': '3000',
          'deadline': '22:00',
        }, complete: false);
      },
    );
    await tap(tester, '다음');
    final bank = find.byKey(const ValueKey('bank-selector'));
    await tester.ensureVisible(bank);
    await tester.tap(bank);
    await settle(tester);
    await capture(tester, 'bank-selector');
    await tester.tap(find.text('우리은행').last);
    await settle(tester);
    await tap(tester, '다음');
    expect(find.text('3 / 6'), findsOneWidget);
    await capture(tester, 'uncle-signup-regions');
    await openRegionPicker(tester, 'pickupArea');
    await capture(tester, 'pickup-region-metropolitan');
    await tapRegionChoice(tester, '경기');
    await tapRegionChoice(tester, '수원시');
    await capture(tester, 'pickup-region-city-district');
    await completeRegionSelection(tester);
    await openRegionPicker(tester, 'deliveryArea');
    await capture(tester, 'delivery-region');
    await completeRegionSelection(tester);
    await tap(tester, '다음');
    await tapRegionChoice(tester, '그 외');
    await capture(tester, 'uncle-signup-market-other');
  });

  testWidgets('역할별 요청 상태, 필터, 묶음과 결제 내역을 촬영한다', (tester) async {
    final f = Fixture();
    late String pending, accepted, received, waiting;
    await boot(
      tester,
      f,
      prepare: () async {
        pending = await order(f, '신규 도매처');
        accepted = await order(f, '모노룸');
        await f.accept(accepted);
        waiting = await order(f, '청평');
        await f.accept(waiting);
        await f.workspace.workflow('wf.billing.completeOrderPurchase', {
          'requestId': waiting,
          'version': f.workspace.request(waiting)!.version,
        }, newId());
        received = await order(f, '온유');
        await complete(f, received);
        await seedInvoice(f, 'capture-unpaid', total: 130000);
        await seedInvoice(
          f,
          'capture-paid',
          total: 90000,
          reported: 90000,
          confirmed: 90000,
          status: 'collected',
        );
        await f.session.signIn(f.retailer);
      },
    );
    for (final role in AppRole.values) {
      final retailer = role == AppRole.retailer;
      await tester.runAsync(
        () => f.session.signIn(retailer ? f.retailer : f.uncle),
      );
      await settle(tester);
      await tab(tester, 1);
      if (retailer) {
        final state = tester.state<RetailerOrdersSectionState>(
          find.byType(RetailerOrdersSection),
        );
        for (final filter in RetailerOrderFilter.values) {
          state.showFilter(filter);
          await settle(tester);
          await capture(tester, 'retailer-work-${filter.name.toLowerCase()}');
        }
        state.showFilter(RetailerOrderFilter.all);
      } else {
        final state = tester.state<UncleOrdersSectionState>(
          find.byType(UncleOrdersSection),
        );
        for (final filter in [
          UncleOrderFilter.all,
          UncleOrderFilter.incoming,
          UncleOrderFilter.inProgress,
          UncleOrderFilter.recheck,
          UncleOrderFilter.delivered,
          UncleOrderFilter.completed,
        ]) {
          state.showFilter(filter);
          await settle(tester);
          await capture(tester, 'uncle-work-${filter.name.toLowerCase()}');
        }
        state.showFilter(UncleOrderFilter.all);
      }
      await settle(tester);
      tester
          .widget<OrderHistoryGroupingPicker>(
            find.byType(OrderHistoryGroupingPicker),
          )
          .onChanged(true);
      await settle(tester);
      await capture(tester, '${role.name}-work-wholesalers');
      for (final entry in {
        'pending': pending,
        'accepted': accepted,
        'waiting-confirmation': waiting,
        'received': received,
      }.entries) {
        await open(tester, RequestDetailPage(entry.value));
        await capture(tester, '${role.name}-order-${entry.key}');
        await back(tester);
      }
      await open(tester, const PaymentManagementPage());
      await capture(tester, '${role.name}-payments');
      await back(tester);
      await open(tester, InvoiceDetailPage(invoiceId: 'capture-paid'));
      await capture(tester, '${role.name}-invoice-paid');
      await back(tester);
      await open(tester, PartnerPage(retailer ? f.uncle : f.retailer));
      await capture(tester, '${role.name}-partner');
      await back(tester);
    }
  });

  testWidgets('초안·요청 수정과 발송 확인창, 청구 발행 확인창을 촬영한다', (tester) async {
    final f = Fixture();
    late String draft, pending, received;
    await boot(
      tester,
      f,
      prepare: () async {
        pending = await order(f, '모노룸');
        received = await order(f, '모노룸');
        await complete(f, received);
        await f.session.signIn(f.retailer);
        draft = newId();
        await f.workspace.saveDraft(draft, {
          'requestType': 'wholesaler',
          'uncleId': f.uncle,
          'wholesalers': [
            {
              'wholesaler': '모노룸',
              'location': '디오트 2층 21호',
              'paymentMode': 'advance',
            },
          ],
        });
      },
    );
    await open(
      tester,
      const PageFrame(title: '요청 작성', children: [RequestHub()]),
    );
    await capture(tester, 'draft-list');
    await back(tester);
    await open(tester, RequestEditor(draftId: draft));
    await capture(tester, 'order-editor-filled');
    await tap(tester, '요청 내용 확인');
    await capture(tester, 'order-send-confirm');
    await tap(tester, '취소');
    await back(tester);
    await open(tester, RequestEditor(requestId: pending));
    await capture(tester, 'order-editor-edit');
    await tap(tester, '수정 내용 확인');
    await capture(tester, 'order-edit-confirm');
    await tap(tester, '취소');
    await back(tester);
    await tester.runAsync(() => f.session.signIn(f.uncle));
    await settle(tester);
    await open(tester, OrderInvoicePage(requestId: received));
    await enter(tester, '모노룸 상품값', '120000');
    await enter(tester, '라온 상품값', '80000');
    await enter(tester, '배송비', '5000');
    await tap(tester, '청구서 확인');
    await tap(tester, '청구서 발행');
    await capture(tester, 'invoice-send-confirm');
    await tap(tester, '취소');
  });

  testWidgets('기존 요청 처리·전달·협의 세부 페이지를 촬영한다', (tester) async {
    final f = Fixture();
    late String request, delivery, issue;
    late Record event;
    await boot(
      tester,
      f,
      prepare: () async {
        request = await f.request();
        await f.accept(request);
        await f.result(request, 2, 1);
        delivery = await f.deliver(request, 1);
        await f.session.signIn(f.retailer);
        await f.workspace.reportIssue(
          request,
          {'reason': '위치 확인', 'held': 1},
          f.workspace.request(request)!.version,
          newId(),
        );
        issue = f.workspace.records('issues').single.id;
        event = f.workspace.records('events').last;
        await f.session.signIn(f.uncle);
      },
    );
    for (final action in ['result', 'action', 'reject']) {
      await open(
        tester,
        RequestActionPage(
          request,
          action,
          issueId: action == 'action' ? issue : null,
        ),
      );
      await capture(tester, 'legacy-request-$action');
      await back(tester);
    }
    await open(
      tester,
      const PageFrame(title: '상품 전달', children: [DeliveryList()]),
    );
    for (final label in ['전달할 물품', '수령 대기', '전달 이력']) {
      await tapRegionChoice(tester, label);
      await capture(
        tester,
        'legacy-delivery-${['전달할 물품', '수령 대기', '전달 이력'].indexOf(label)}',
      );
    }
    await back(tester);
    for (final pair in [('acquisition', null), ('delivery', delivery)]) {
      await open(
        tester,
        ProposalPage(request, 'correction', deliveryId: pair.$2),
      );
      await capture(tester, 'legacy-correction-${pair.$1}');
      await back(tester);
    }
    await open(tester, DatePage('2026-10-19'));
    await capture(tester, 'request-recheck-date');
    await back(tester);
    await open(tester, EventPage(event));
    await capture(tester, 'legacy-event-history');
    await back(tester);
    await tester.runAsync(() => f.session.signIn(f.retailer));
    await settle(tester);
    await open(
      tester,
      RequestActionPage(request, 'receive', deliveryId: delivery),
    );
    await capture(tester, 'legacy-receive');
    await back(tester);
    await open(tester, RequestActionPage(request, 'issue'));
    await capture(tester, 'legacy-issue');
    await tapRegionChoice(tester, '전달 회차 선택');
    await capture(tester, 'legacy-delivery-round-picker');
  });
}
