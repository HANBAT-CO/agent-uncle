import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/order_history.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/local/presentation/retailer_orders.dart';
import 'package:agent_uncle/local/presentation/uncle_orders.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show drainClose, settle;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;

void main() {
  test('도매처 묶음은 여러 픽업처를 포함하고 위치와 중복을 구분한다', () {
    final first = RequestRecord('first', {
      'uncleId': 'uncle-a',
      'wholesalers': [
        {'wholesaler': '동대문 도매상', 'location': 'A동 2층'},
        {'wholesaler': '동대문 도매상', 'location': 'B동 3층'},
        {'wholesaler': ' 동대문  도매상 ', 'location': 'a동  2층'},
      ],
    });
    final second = RequestRecord('second', {
      'uncleId': 'uncle-b',
      'wholesaler': '동대문 도매상',
      'location': 'A동 2층',
    });
    final cancelled = RequestRecord('cancelled', {
      'status': 'cancelled',
      'uncleId': 'uncle-a',
      'wholesalers': <Data>[],
      'cancelledWholesalers': [
        {'wholesaler': '남대문 도매상', 'location': 'C동 1층'},
      ],
    });
    final requests = [first, second, cancelled];

    final groups = groupOrderHistory(
      requests,
      peerField: 'uncleId',
      byWholesaler: true,
    );
    expect(
      groups.map((group) => orderHistoryWholesalerLabel(group.wholesaler!)),
      ['동대문 도매상 · A동 2층', '동대문 도매상 · B동 3층', '남대문 도매상 · C동 1층'],
    );
    expect(groups.map((group) => group.requests.map((r) => r.id).toList()), [
      ['first', 'second'],
      ['first'],
      ['cancelled'],
    ]);

    final peers = groupOrderHistory(
      requests,
      peerField: 'uncleId',
      byWholesaler: false,
    );
    expect(peers.map((group) => group.peerId), ['uncle-a', 'uncle-b']);
    expect(peers.map((group) => group.requests.map((r) => r.id).toList()), [
      ['first', 'cancelled'],
      ['second'],
    ]);
  });

  for (final role in [AppRole.retailer, AppRole.uncle]) {
    testWidgets('${role.name} 묶음 변경은 주문 건수와 상태 필터·상세 이동을 유지한다', (tester) async {
      final fixture = Fixture();
      late String pendingId;
      late String acceptedId;
      await tester.runAsync(() async {
        await fixture.start();
        pendingId = await fixture.wholesalerRequest(
          wholesalers: [
            {
              'wholesaler': '동대문 도매상',
              'location': 'A동 2층',
              'paymentMode': 'direct',
            },
            {
              'wholesaler': '남대문 도매상',
              'location': 'B동 3층',
              'paymentMode': 'direct',
            },
          ],
        );
        acceptedId = await fixture.wholesalerRequest(
          wholesalers: [
            {
              'wholesaler': '동대문 도매상',
              'location': 'A동 2층',
              'paymentMode': 'direct',
            },
          ],
        );
        await fixture.accept(acceptedId);
        await fixture.session.signIn(
          role == AppRole.retailer ? fixture.retailer : fixture.uncle,
        );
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
          child: branded(
            PageFrame(
              title: '홈',
              back: false,
              children: [
                if (role == AppRole.retailer)
                  const RetailerOrdersSection()
                else
                  const UncleOrdersSection(),
              ],
            ),
          ),
        ),
      );
      await settle(tester);

      Finder card(String id) => find.byKey(ValueKey('${role.name}-order-$id'));
      expect(card(pendingId), findsOneWidget);
      expect(card(acceptedId), findsOneWidget);
      final allFilter = find.byWidgetPredicate(
        (w) => w is TdsChipItem && w.text == '전체 내역',
      );
      expect(allFilter, findsOneWidget);
      expect(find.text('전체 내역'), findsOneWidget);
      final filterCount = find.descendant(
        of: allFilter,
        matching: find.text('2'),
      );
      final filterLabel = find.descendant(
        of: allFilter,
        matching: find.text('전체 내역'),
      );
      expect(
        tester.widget<Text>(filterCount).style!.fontSize,
        lessThan(
          DefaultTextStyle.of(tester.element(filterLabel)).style.fontSize!,
        ),
      );
      expect(find.textContaining(RegExp(r'\d+건')), findsNothing);

      await tester.tap(find.text('도매처별'));
      await settle(tester);

      expect(card(pendingId), findsNWidgets(2));
      expect(card(acceptedId), findsOneWidget);
      expect(allFilter, findsOneWidget);
      expect(find.text('동대문 도매상 · A동 2층'), findsOneWidget);
      expect(find.text('남대문 도매상 · B동 3층'), findsOneWidget);

      await tester.tap(
        find.widgetWithText(
          TdsChipItem,
          role == AppRole.retailer ? '사입 대기' : '사입 요청',
        ),
      );
      await settle(tester);
      expect(card(acceptedId), findsNothing);
      expect(card(pendingId), findsNWidgets(2));
      expect(allFilter, findsOneWidget);

      final row = find
          .descendant(
            of: card(pendingId).first,
            matching: find.byType(TdsListRow),
          )
          .first;
      await tester.ensureVisible(row);
      await tester.tap(row);
      await settle(tester);
      expect(find.byType(RequestDetailPage), findsOneWidget);
      expect(find.text('잠금화면에서 진행 보기'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
