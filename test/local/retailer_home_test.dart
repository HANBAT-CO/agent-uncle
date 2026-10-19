import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/retailer_orders.dart';
import 'package:agent_uncle/local/presentation/retailer_purchase.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show drainClose, settle;
import 'brand_surfaces_test.dart' show branded;
import '../support/request_workflow.dart'
    show
        acceptRequest,
        createRetailerRequest,
        deliverRequest,
        receiveDelivery,
        shareResult;
import 'workspace_test.dart' show Fixture;

void main() {
  testWidgets('소매업자 홈 상태는 업무 탭 필터로 이동하고 검색을 초기화한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.reset);
    final font = FontLoader('Paperlogy')
      ..addFont(rootBundle.load('assets/fonts/Paperlogy-7Bold.ttf'));
    await font.load();
    final fixture = Fixture();
    late String pending, sourcing, delivery, receipt;
    Finder card(String id) => find.byKey(ValueKey('retailer-order-$id'));
    await tester.runAsync(() async {
      await fixture.start();
      pending = await createRetailerRequest(fixture, product: '대기 셔츠');
      sourcing = await createRetailerRequest(fixture, product: '진행 바지');
      delivery = await createRetailerRequest(fixture, product: '전달 원피스');
      receipt = await createRetailerRequest(fixture, product: '수령 재킷');
      await acceptRequest(fixture, sourcing);
      await acceptRequest(fixture, delivery);
      await shareResult(fixture, delivery, acquired: 2, backorder: 1);
      await acceptRequest(fixture, receipt);
      await shareResult(fixture, receipt, acquired: 3, backorder: 0);
      final deliveryId = await deliverRequest(fixture, receipt, 3);
      await receiveDelivery(fixture, deliveryId, 3);
      await fixture.session.signIn(fixture.retailer);
    });
    final services = AppServices(
      session: fixture.session,
      workspace: fixture.workspace,
      attachments: fixture.attachments,
    );

    await tester.pumpWidget(
      AppScope(services: services, child: branded(const HomeShell())),
    );
    await settle(tester);

    expect(find.text('주문 넣기'), findsNothing);
    expect(find.text('내 사입 현황'), findsOneWidget);
    expect(find.widgetWithText(TdsListRow, '사입 대기'), findsOneWidget);
    expect(find.widgetWithText(TdsListRow, '사입 중'), findsOneWidget);
    expect(find.widgetWithText(TdsListRow, '수령 완료'), findsOneWidget);
    expect(find.widgetWithText(TdsListRow, '재확인'), findsOneWidget);
    for (final label in ['사입 대기', '사입 중', '수령 완료', '입금 완료', '재확인']) {
      final chip = find.widgetWithText(TdsChipItem, label);
      final text = find.descendant(of: chip, matching: find.text(label));
      final center = tester.getCenter(chip);
      final labelCenter = tester.getCenter(text);
      expect(labelCenter.dx, closeTo(center.dx, .1), reason: '$label 가로 정렬');
      expect(labelCenter.dy, closeTo(center.dy, .1), reason: '$label 세로 정렬');
      expect(
        DefaultTextStyle.of(tester.element(text)).style.fontSize,
        TdsTheme.of(tester.element(text)).platform.size(TdsTypography.t6),
      );
    }
    expect(find.byType(RetailerOrdersSection), findsNothing);
    expect(find.text('청구, 입금 현황'), findsOneWidget);

    await tester.tap(find.widgetWithText(TdsListRow, '사입 대기'));
    await settle(tester);
    expect(find.byType(RetailerPurchaseTab), findsOneWidget);
    expect(find.text('사입 내역'), findsNothing);
    expect(find.byType(RetailerOrdersSection), findsOneWidget);
    expect(
      tester
          .widget<TdsLiquidTabBar>(find.byType(TdsLiquidTabBar))
          .selectedIndex,
      1,
    );
    expect(
      tester
          .state<RetailerOrdersSectionState>(find.byType(RetailerOrdersSection))
          .filter,
      RetailerOrderFilter.pendingConfirmation,
    );
    expect(card(pending), findsOneWidget);
    expect(card(sourcing), findsNothing);
    expect(card(delivery), findsNothing);
    expect(card(receipt), findsNothing);
    expect(find.byType(TdsTopNavigationBackButton), findsNothing);

    final search = find.descendant(
      of: find.byType(TdsSearchField),
      matching: find.byType(EditableText),
    );
    await tester.enterText(search, '없는 도매처');
    await settle(tester);
    expect(find.text('검색 결과가 없어요'), findsOneWidget);

    await tester.tap(find.widgetWithText(TdsTextButton, '홈'));
    await settle(tester);
    await tester.ensureVisible(find.widgetWithText(TdsListRow, '사입 중'));
    await tester.tap(find.widgetWithText(TdsListRow, '사입 중'));
    await settle(tester);
    expect(tester.widget<EditableText>(search).controller.text, isEmpty);
    expect(card(pending), findsNothing);
    expect(card(sourcing), findsOneWidget);
    expect(card(delivery), findsNothing);
    expect(card(receipt), findsNothing);

    await tester.tap(find.widgetWithText(TdsTextButton, '홈'));
    await settle(tester);
    await tester.ensureVisible(find.widgetWithText(TdsListRow, '재확인'));
    await tester.tap(find.widgetWithText(TdsListRow, '재확인'));
    await settle(tester);
    expect(card(delivery), findsOneWidget);
    expect(card(pending), findsNothing);
    expect(card(sourcing), findsNothing);
    expect(card(receipt), findsNothing);
    expect(find.byType(TdsTopNavigationBackButton), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await drainClose(tester, fixture.store.close());
  });
}
