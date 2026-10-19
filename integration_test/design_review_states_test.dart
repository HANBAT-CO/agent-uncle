import 'dart:async';

import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/core/address/address_search.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/account_deletion.dart';
import 'package:agent_uncle/local/presentation/address_search.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/delivery.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../test/local/workspace_test.dart' show Fixture;
import 'all_pages_capture.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  final platform = ios ? 'ios' : 'android';
  var convertedSurface = false;

  setUp(() {
    convertedSurface = false;
  });

  Future<void> settle(WidgetTester tester, {int frames = 24}) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 120));
      if (!tester.binding.hasScheduledFrame) break;
    }
    await tester.pump(const Duration(milliseconds: 120));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (!ios && !convertedSurface) {
      await binding.convertFlutterSurfaceToImage();
      convertedSurface = true;
      await settle(tester);
    }
    expect(tester.takeException(), isNull, reason: name);
    await captureAllPageContent(tester, binding, 'design-$platform-$name');
  }

  Future<void> back(WidgetTester tester) async {
    final button = find.byType(TdsTopNavigationBackButton).hitTestable();
    if (button.evaluate().isNotEmpty) {
      await tester.tap(button);
    } else {
      await tester.binding.handlePopRoute();
    }
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, String label) async {
    final button = find.widgetWithText(TdsButton, label).last;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  Future<void> tab(WidgetTester tester, String label) async {
    final bar = tester.widget<TdsLiquidTabBar>(find.byType(TdsLiquidTabBar));
    final index = bar.items.indexWhere((item) => item.label == label);
    expect(index, greaterThanOrEqualTo(0), reason: label);
    expect(await bar.onSelected(index), isTrue, reason: label);
    await settle(tester);
  }

  Finder fieldInput(String label) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is Field && widget.label == label,
    ),
    matching: find.byType(EditableText),
  );

  Future<void> pumpApp(WidgetTester tester, AppServices services) async {
    await tester.pumpWidget(AgentUncleApp(services: services));
    await settle(tester);
  }

  AppServices servicesFor(Fixture fixture) => AppServices(
    session: fixture.session,
    workspace: fixture.workspace,
    attachments: fixture.attachments,
  );

  Future<void> disposeHarness(
    WidgetTester tester,
    AppServices services,
    Fixture fixture,
  ) async {
    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await fixture.store.close();
  }

  Future<({String requestId, String invoiceId})> prepareInvoice(
    Fixture fixture,
  ) async {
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
      'label': '테스트 청구서',
    });
    final invoice = fixture.workspace.invoices.firstWhere(
      (row) => row.id == invoiceId,
    );
    await fixture.workspace.sendInvoice(invoice.id, invoice.version);
    await fixture.result(requestId, 3, 0);
    final deliveryId = await fixture.deliver(requestId, 3);
    await fixture.receive(deliveryId, 3);
    return (requestId: requestId, invoiceId: invoiceId);
  }

  testWidgets('진입 역할 소매 가입 주소 오류 UI', (tester) async {
    final fixture = Fixture();
    late AppServices services;
    await tester.runAsync(() async {
      await fixture.start();
      await fixture.session.signOut();
      services = servicesFor(fixture);
    });
    addTearDown(() async => disposeHarness(tester, services, fixture));

    await pumpApp(tester, services);
    await capture(tester, 'states-local-login');

    final loginInput = fieldInput('계정 이름').last;
    await tester.tap(loginInput);
    await settle(tester);
    await tester.enterText(loginInput, '상태 검수 계정');
    await settle(tester);
    await capture(tester, 'states-local-login-keyboard');

    unawaited(
      openPage(
        tester.element(find.byType(LocalLoginPage).first),
        const SocialLoginPage(),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-social-login');
    await back(tester);

    unawaited(
      openPage(
        tester.element(find.byType(LocalLoginPage).first),
        const OnboardingPage(),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-onboarding-first');
    await tapButton(tester, '다음');
    await capture(tester, 'states-onboarding-second');
    await tapButton(tester, '다음');
    await capture(tester, 'states-onboarding-third');
    await tester.binding.handlePopRoute();
    await settle(tester);

    await tester.runAsync(() async {
      await fixture.session.createAccount('가입 진행 매장');
    });
    await settle(tester);
    expect(find.byType(RolePage), findsOneWidget);
    await capture(tester, 'states-role-selection');

    tester.binding.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(
      tester.binding.platformDispatcher.clearTextScaleFactorTestValue,
    );
    await settle(tester);
    await capture(tester, 'states-role-selection-large');
    tester.binding.platformDispatcher.clearTextScaleFactorTestValue();
    await settle(tester);

    await tester.runAsync(() async {
      await fixture.session.chooseRole(AppRole.retailer);
      await fixture.session.saveProfile({
        'name': '한밭 스토어',
        'businessName': '한밭 스토어',
        'contact': '김소매',
        'phone': '01012345678',
        'bankName': '우리은행',
        'bankAccount': '123456789012',
        'bankHolder': '김소매',
        'salesChannel': '온라인',
      }, complete: false);
    });
    await settle(tester);
    expect(find.byType(ProfileForm), findsOneWidget);
    await capture(tester, 'states-retailer-signup-contact');

    await tapButton(tester, '다음');
    expect(find.text('가입 · 2 / 6'), findsOneWidget);
    await capture(tester, 'states-retailer-signup-business');

    unawaited(
      openPage(
        tester.element(find.byType(ProfileForm).first),
        AddressSearchPage(gateway: const _FailingAddressSearchGateway()),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-address-search-error');
  });

  testWidgets('알림 설정 연결 파트너 UI', (tester) async {
    final fixture = Fixture();
    late AppServices services;
    late String extraUncleId;
    late String extraUncleCode;
    await tester.runAsync(() async {
      await fixture.start();
      await fixture.session.finishOnboarding();
      extraUncleId = await fixture.account('추가 삼촌', AppRole.uncle);
      await fixture.session.signIn(extraUncleId);
      extraUncleCode = fixture.session.current!.s('code');
      await fixture.session.signIn(fixture.retailer);
      await fixture.workspace.connect(extraUncleId, newId());
      services = servicesFor(fixture);
    });
    addTearDown(() async => disposeHarness(tester, services, fixture));

    await pumpApp(tester, services);
    expect(find.byType(HomeTabPage), findsWidgets);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        const NotificationSettingsPage(),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-notification-settings');
    await back(tester);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        const AccountDeletionPage(),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-account-deletion');
    await back(tester);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        const AddConnectionPage(),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-connection-search');

    await tester.enterText(find.byType(EditableText).first, '없는 거래처');
    await tester.pump(const Duration(milliseconds: 450));
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester);
    await capture(tester, 'states-connection-empty');

    await tester.tap(find.text('초대코드'));
    await settle(tester);
    final codeInput = find.descendant(
      of: find.byKey(const ValueKey('partner-invite-code')),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(codeInput);
    await tester.enterText(codeInput, extraUncleCode);
    await settle(tester);
    await tapButton(tester, '상대방 확인');
    await capture(tester, 'states-invite-code-preview');
    await back(tester);

    await tab(tester, '사입삼촌');
    await capture(tester, 'states-connection-pending');

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        PartnerPage(extraUncleId),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-partner-detail');
  });

  testWidgets('요청 상태 청구 입력 협의 전달 UI', (tester) async {
    final fixture = Fixture();
    late AppServices services;
    late String pendingRequestId;
    late String progressRequestId;
    late String proposalRequestId;
    late String billingRequestId;
    late String invoiceId;
    await tester.runAsync(() async {
      await fixture.start();
      await fixture.session.finishOnboarding();

      pendingRequestId = await fixture.wholesalerRequest(
        wholesalers: [
          {'wholesaler': '한밭 도매', 'location': '디오트 2층 21호'},
        ],
      );

      progressRequestId = await fixture.wholesalerRequest(
        wholesalers: [
          {'wholesaler': '동대문 웨어', 'location': '청평화 1층 12호'},
        ],
      );
      await fixture.accept(progressRequestId);
      await fixture.session.signIn(fixture.uncle);
      await fixture.workspace.completeOrderPurchase(
        progressRequestId,
        fixture.workspace.request(progressRequestId)!.version,
      );

      proposalRequestId = await fixture.request();
      await fixture.accept(proposalRequestId);
      await fixture.result(proposalRequestId, 1, 2);

      final invoice = await prepareInvoice(fixture);
      billingRequestId = invoice.requestId;
      invoiceId = invoice.invoiceId;

      await fixture.session.signIn(fixture.retailer);
      services = servicesFor(fixture);
    });
    addTearDown(() async => disposeHarness(tester, services, fixture));

    await pumpApp(tester, services);
    expect(find.byType(HomeTabPage), findsWidgets);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        RequestDetailPage(pendingRequestId),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-request-pending');
    await back(tester);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        RequestDetailPage(progressRequestId),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-request-one-sided-complete');
    await back(tester);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        ProposalPage(proposalRequestId, 'change'),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-proposal-change');
    await back(tester);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        ProposalPage(proposalRequestId, 'cancel'),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-proposal-cancel');
    await back(tester);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        BackorderReplyPage(proposalRequestId),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-backorder-reply');
    await back(tester);

    await tester.runAsync(() async {
      await fixture.session.signIn(fixture.uncle);
    });
    await settle(tester);
    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        FieldPaymentPage(requestId: billingRequestId),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-field-payment');
    await back(tester);

    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        DeliveryBatchPage([proposalRequestId]),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-delivery-batch');
    await back(tester);

    await tester.runAsync(() async {
      await fixture.session.signIn(fixture.retailer);
    });
    await settle(tester);
    unawaited(
      openPage(
        tester.element(find.byType(HomeTabPage).first),
        InvoiceDetailPage(invoiceId: invoiceId),
      ),
    );
    await settle(tester);
    await capture(tester, 'states-remittance-detail');
  });
}

class _FailingAddressSearchGateway extends AddressSearchGateway {
  const _FailingAddressSearchGateway();

  @override
  bool get requiresUserGesture => true;

  @override
  Future<void> cancel() async {}

  @override
  Future<void> prepare() async {
    throw const AddressSearchFailure('테스트 주소 검색을 준비하지 못했어요.');
  }

  @override
  Future<AddressSearchResult?> search() async => null;
}
