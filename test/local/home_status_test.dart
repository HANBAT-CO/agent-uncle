import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/uncle_home.dart';
import 'package:agent_uncle/local/presentation/uncle_orders.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show settle, drainClose;
import 'brand_surfaces_test.dart' show branded;
import '../support/request_workflow.dart';
import 'workspace_test.dart' show Fixture;

void main() {
  testWidgets('삼촌 홈 상태를 누르면 업무 탭의 해당 필터로 이동한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.reset);
    final fixture = Fixture();
    final ids = <String, String>{};
    await tester.runAsync(() async {
      await fixture.start();
      for (final entry in {
        'pending': '새 셔츠',
        'sourcing': '진행 바지',
        'delivery': '전달 원피스',
        'receipt': '수령 재킷',
        'recheck': '재확인 신발',
        'completed': '완료 모자',
      }.entries) {
        ids[entry.key] = await createRetailerRequest(
          fixture,
          product: entry.value,
        );
      }
      for (final entry in ids.entries.where(
        (entry) => entry.key != 'pending',
      )) {
        await acceptRequest(fixture, entry.value);
      }
      await shareResult(fixture, ids['delivery']!, acquired: 2, backorder: 1);
      await shareResult(fixture, ids['receipt']!, acquired: 3, backorder: 0);
      await deliverRequest(fixture, ids['receipt']!, 2);
      await fixture.workspace.act(
        ids['recheck']!,
        'result',
        {
          'acquired': 1,
          'backorder': 2,
          'recheck': dateOnly(DateTime.now()),
          'reason': '오늘 다시 확인',
          'needsReply': false,
        },
        fixture.workspace.request(ids['recheck']!)!.version,
        newId(),
      );
      await shareResult(fixture, ids['completed']!, acquired: 3, backorder: 0);
      final delivery = await deliverRequest(fixture, ids['completed']!, 3);
      await receiveDelivery(fixture, delivery, 3);
      await fixture.session.signIn(fixture.uncle);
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
    expect(find.text('업무 시작하기'), findsNothing);
    expect(find.text('사입 업무 시작하기'), findsNothing);
    expect(find.text('청구, 회수 현황'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('uncle-status-awaitingReply')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('uncle-status-awaitingDelivery')),
      findsNothing,
    );

    final cases = <UncleOrderFilter, (String, Set<String>)>{
      UncleOrderFilter.incoming: ('1', {'pending'}),
      UncleOrderFilter.inProgress: ('2', {'sourcing', 'receipt'}),
      UncleOrderFilter.delivered: ('1', {'completed'}),
      UncleOrderFilter.completed: ('0', {}),
      UncleOrderFilter.recheck: ('2', {'delivery', 'recheck'}),
    };
    for (final entry in cases.entries) {
      final status = find.byKey(ValueKey('uncle-status-${entry.key.name}'));
      expect(
        find.descendant(of: status, matching: find.text(entry.value.$1)),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TdsText>(
              find.descendant(
                of: status,
                matching: find.byWidgetPredicate(
                  (w) => w is TdsText && w.data == entry.value.$1,
                ),
              ),
            )
            .textAlign,
        TextAlign.right,
      );
      await tester.ensureVisible(status);
      await tester.tap(status);
      await settle(tester);
      expect(find.byType(TdsTopNavigationBackButton), findsNothing);
      expect(find.byType(UncleWorkTab), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is TdsChipItem && w.text == '재확인'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TdsChipItem, '문제·협의'), findsNothing);
      expect(
        tester
            .state<UncleOrdersSectionState>(find.byType(UncleOrdersSection))
            .filter,
        entry.key,
      );
      expect(find.text('사입 내역'), findsNothing);
      expect(find.byType(AppSearchField).hitTestable(), findsOneWidget);
      expect(
        find.widgetWithText(TdsChipItem, entry.key.label).hitTestable(),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TdsLiquidTabBar>(find.byType(TdsLiquidTabBar))
            .selectedIndex,
        AppRole.uncle.tabOrder.indexOf(AppTab.business),
      );
      for (final order in ids.entries) {
        expect(
          find.byKey(ValueKey('uncle-order-${order.value}')),
          entry.value.$2.contains(order.key) ? findsOneWidget : findsNothing,
          reason: '${entry.key.name}: ${order.key}',
        );
      }
      await tester.tap(find.widgetWithText(TdsTextButton, '홈'));
      await settle(tester);
    }

    await tester.tap(find.widgetWithText(TdsTextButton, '업무'));
    await settle(tester);
    await tester.ensureVisible(find.widgetWithText(TdsChipItem, '전체 내역'));
    await tester.tap(find.widgetWithText(TdsChipItem, '전체 내역'));
    await settle(tester);
    expect(
      find.byWidgetPredicate(
        (w) => w is Section && w.title == '전체 내역' && w.count == '6',
      ),
      findsNothing,
    );
    for (final id in ids.values) {
      expect(find.byKey(ValueKey('uncle-order-$id')), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await drainClose(tester, fixture.store.close());
  });
}
