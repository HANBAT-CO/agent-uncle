import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/delivery.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/local/presentation/uncle_orders.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show drainClose, settle;
import 'brand_surfaces_test.dart' show branded;
import '../support/request_workflow.dart';
import 'workspace_test.dart' show Fixture;

Future<void> patchRequestRecord(
  Fixture fixture,
  String requestId,
  Data Function(Data current) update,
) async {
  await fixture.store.write(fixture.uncle, 'patch-$requestId-${newId()}', (
    state,
  ) {
    final current = Map<String, Object?>.from(
      state.require('requests', requestId),
    );
    state.put('requests', requestId, update(current));
    return requestId;
  });
}

void main() {
  test('부분 업무와 완료 후 미해결 요청은 활성 업무에 남고 수령·입금 완료는 분리한다', () {
    RequestRecord order(String id, Data values) =>
        RequestRecord(id, {'status': 'accepted', 'quantity': 5, ...values});
    final today = dateOnly(DateTime.now());
    final rows = [
      order('new', {'status': 'pending'}),
      order('partial', {
        'acquired': 3,
        'delivered': 1,
        'resultShared': true,
        'needsReply': true,
        'recheck': today,
        'proposalId': 'proposal',
      }),
      order('recheck', {
        'acquired': 1,
        'delivered': 1,
        'received': 1,
        'resultShared': true,
        'recheck': today,
      }),
      order('scheduled', {
        'acquired': 2,
        'resultShared': true,
        'recheck': dateOnly(DateTime.now().add(const Duration(days: 1))),
      }),
      order('held', {'acquired': 5, 'held': 5, 'openIssues': 1}),
      order('received', {
        'status': 'completed',
        'acquired': 5,
        'delivered': 5,
        'received': 5,
      }),
      order('paid', {
        'status': 'completed',
        'acquired': 5,
        'delivered': 5,
        'received': 5,
        'paymentReported': true,
        'paymentConfirmed': true,
      }),
      order('reported', {
        'status': 'completed',
        'acquired': 5,
        'delivered': 5,
        'received': 5,
        'paymentReported': true,
      }),
      for (final status in ['completed', 'cancelled', 'rejected'])
        order(status, {
          'status': status,
          'acquired': 3,
          'delivered': 1,
          'resultShared': true,
          'needsReply': true,
          'recheck': today,
          'openIssues': 1,
          'proposalId': 'old-proposal',
        }),
    ];
    final expected = <UncleOrderFilter, Set<String>>{
      UncleOrderFilter.all: rows.map((row) => row.id).toSet(),
      UncleOrderFilter.incoming: {'new'},
      UncleOrderFilter.awaitingReply: {'partial', 'completed'},
      UncleOrderFilter.inProgress: {'scheduled'},
      UncleOrderFilter.awaitingDelivery: {'partial', 'scheduled', 'completed'},
      UncleOrderFilter.awaitingReceipt: {'partial', 'completed'},
      UncleOrderFilter.backorder: {
        'partial',
        'recheck',
        'scheduled',
        'completed',
      },
      UncleOrderFilter.recheck: {'partial', 'recheck', 'held', 'completed'},
      UncleOrderFilter.issues: {'partial', 'recheck', 'held', 'completed'},
      UncleOrderFilter.delivered: {'received', 'paid', 'reported'},
      UncleOrderFilter.completed: {'paid'},
    };
    for (final entry in expected.entries) {
      expect(
        filterUncleOrders(rows, entry.key).map((row) => row.id).toSet(),
        entry.value,
        reason: entry.key.name,
      );
    }
  });

  test('한쪽만 완료한 요청은 삼촌 진행 목록 최상단을 유지한다', () {
    RequestRecord order(String id, Data values) => RequestRecord(id, {
      'status': 'accepted',
      'quantity': 5,
      'createdAt': '2026-10-16T0${values['sort'] ?? 0}:00:00.000',
      ...values,
    });

    final retailerConfirmed = order('retailer-confirmed', {
      'receiptConfirmedAt': '2026-10-16T10:00:00.000',
      'sort': 1,
    });
    final uncleConfirmed = order('uncle-confirmed', {
      'purchaseCompletedAt': '2026-10-16T10:05:00.000',
      'sort': 2,
    });
    final normal = order('normal', {'sort': 3});
    final pending = order('pending', {'status': 'pending', 'sort': 4});

    final rows = [normal, pending, uncleConfirmed, retailerConfirmed]
      ..sort(compareUncleOrders);

    expect(rows.take(2).map((row) => row.id).toSet(), {
      'retailer-confirmed',
      'uncle-confirmed',
    });
    expect(
      uncleMatchesOrderFilter(retailerConfirmed, UncleOrderFilter.inProgress),
      isTrue,
    );
    expect(
      uncleMatchesOrderFilter(uncleConfirmed, UncleOrderFilter.inProgress),
      isTrue,
    );
    expect(
      uncleMatchesOrderFilter(retailerConfirmed, UncleOrderFilter.delivered),
      isFalse,
    );
  });

  testWidgets('삼촌 목록은 부분 확인 힌트와 배지 색·그룹 우선순위를 유지한다', (tester) async {
    final fixture = Fixture();
    late String normalA;
    late String partialA;
    late String waitingC;
    await tester.runAsync(() async {
      await fixture.start();
      await createRetailerRequest(fixture, product: '대기 셔츠');
      normalA = await createRetailerRequest(fixture, product: '일반 바지');
      partialA = await createRetailerRequest(fixture, product: '부분 확인 코트');
      waitingC = await createRetailerRequest(fixture, product: '대기 확인 니트');
      await acceptRequest(fixture, normalA);
      await acceptRequest(fixture, partialA);
      await acceptRequest(fixture, waitingC);
      await patchRequestRecord(
        fixture,
        normalA,
        (current) => {...current, 'wholesaler': 'A도매'},
      );
      await patchRequestRecord(
        fixture,
        partialA,
        (current) => {
          ...current,
          'wholesaler': 'A도매',
          'receiptConfirmedAt': '2026-10-16T10:00:00.000',
          'updatedAt': '2026-10-16T10:00:00.000',
        },
      );
      await patchRequestRecord(
        fixture,
        waitingC,
        (current) => {
          ...current,
          'wholesaler': 'C도매',
          'purchaseCompletedAt': '2026-10-16T10:05:00.000',
          'updatedAt': '2026-10-16T10:05:00.000',
        },
      );
      await fixture.session.signIn(fixture.uncle);
    });

    final services = AppServices(
      session: fixture.session,
      workspace: fixture.workspace,
      attachments: fixture.attachments,
    );
    await tester.pumpWidget(
      AppScope(
        services: services,
        child: branded(
          const PageFrame(
            title: '홈',
            back: false,
            children: [UncleOrdersSection()],
          ),
        ),
      ),
    );
    await settle(tester);

    final incomingBadge = tester.widget<TdsBadge>(
      find
          .ancestor(of: find.text('사입 요청'), matching: find.byType(TdsBadge))
          .first,
    );
    final progressBadge = tester.widget<TdsBadge>(
      find
          .ancestor(of: find.text('사입 중'), matching: find.byType(TdsBadge))
          .first,
    );
    expect(incomingBadge.color, TdsBadgeColor.yellow);
    expect(progressBadge.color, TdsBadgeColor.green);
    expect(find.text('사입 완료를 눌러 주세요'), findsOneWidget);
    expect(find.text('소매업자의 수령 완료를 기다려요'), findsOneWidget);

    Finder card(String id) => find.byKey(ValueKey('uncle-order-$id'));
    expect(
      tester.getTopLeft(card(partialA)).dy,
      lessThan(tester.getTopLeft(card(normalA)).dy),
    );

    await tester.ensureVisible(find.text('도매처별'));
    await tester.tap(find.text('도매처별'));
    await settle(tester);
    expect(
      tester.getTopLeft(card(partialA)).dy,
      lessThan(tester.getTopLeft(card(normalA)).dy),
    );
    expect(
      tester.getTopLeft(card(waitingC)).dy,
      lessThan(tester.getTopLeft(card(normalA)).dy),
    );

    final partialRow = find
        .descendant(of: card(partialA), matching: find.byType(TdsListRow))
        .first;
    await tester.ensureVisible(partialRow);
    await tester.tap(partialRow);
    await settle(tester);
    expect(find.byType(RequestDetailPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await drainClose(tester, fixture.store.close());
  });

  testWidgets('삼촌 목록은 양쪽 완료 뒤 기존 청구서 화면으로 이동한다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await fixture.wholesalerRequest(
        wholesalers: [
          {
            'wholesaler': '동대문 도매상',
            'location': 'A동 2층',
            'paymentMode': 'advance',
          },
        ],
      );
      await acceptRequest(fixture, requestId);
      await fixture.workspace.completeOrderPurchase(
        requestId,
        fixture.workspace.request(requestId)!.version,
      );
      await fixture.session.signIn(fixture.retailer);
      await fixture.workspace.completeOrderReceipt(
        requestId,
        fixture.workspace.request(requestId)!.version,
      );
      await fixture.session.signIn(fixture.uncle);
      await fixture.workspace.issueOrderInvoice({
        'requestId': requestId,
        'version': fixture.workspace.request(requestId)!.version,
        'goods': [
          {'wholesaler': '동대문 도매상', 'amount': 100000},
        ],
        'deliveryFeeAmount': 5000,
        'paymentIds': <String>[],
        'paymentVersions': <String, int>{},
      });
    });

    final services = AppServices(
      session: fixture.session,
      workspace: fixture.workspace,
      attachments: fixture.attachments,
    );
    await tester.pumpWidget(
      AppScope(
        services: services,
        child: branded(
          const PageFrame(
            title: '홈',
            back: false,
            children: [
              UncleOrdersSection(initialFilter: UncleOrderFilter.delivered),
            ],
          ),
        ),
      ),
    );
    await settle(tester);

    final card = find.byKey(ValueKey('uncle-order-$requestId'));
    final openOrder = find
        .descendant(of: card, matching: find.byType(TdsListRow))
        .first;
    await tester.ensureVisible(openOrder);
    await tester.tap(openOrder);
    await settle(tester);
    expect(find.byType(OrderInvoicePage), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await drainClose(tester, fixture.store.close());
  });

  testWidgets('업무 사입 내역에서 상태·검색·묶음과 상세 라우팅·전달 페이지를 사용할 수 있다', (tester) async {
    final fixture = Fixture();
    late String pending, delivery, receipt, completed;
    await tester.runAsync(() async {
      await fixture.start();
      pending = await createRetailerRequest(fixture, product: '새 셔츠');
      delivery = await createRetailerRequest(fixture, product: '전달 원피스');
      receipt = await createRetailerRequest(fixture, product: '전달 재킷');
      await acceptRequest(fixture, delivery);
      await shareResult(fixture, delivery, acquired: 2, backorder: 1);
      await acceptRequest(fixture, receipt);
      await shareResult(fixture, receipt, acquired: 3, backorder: 0);
      await deliverRequest(fixture, receipt, 2);
      completed = await createRetailerRequest(fixture, product: '완료 모자');
      await acceptRequest(fixture, completed);
      await shareResult(fixture, completed, acquired: 3, backorder: 0);
      final completedDelivery = await deliverRequest(fixture, completed, 3);
      await receiveDelivery(fixture, completedDelivery, 3);
      await fixture.session.signIn(fixture.uncle);
    });
    final services = AppServices(
      session: fixture.session,
      workspace: fixture.workspace,
      attachments: fixture.attachments,
    );
    await tester.pumpWidget(
      AppScope(
        services: services,
        child: branded(
          const PageFrame(
            title: '홈',
            back: false,
            children: [
              UncleOrdersSection(
                initialFilter: UncleOrderFilter.awaitingDelivery,
              ),
            ],
          ),
        ),
      ),
    );
    await settle(tester);
    Finder card(String id) => find.byKey(ValueKey('uncle-order-$id'));
    expect(card(pending), findsNothing);
    expect(card(delivery), findsOneWidget);
    expect(card(receipt), findsOneWidget);

    final search = find.descendant(
      of: find.byType(TdsSearchField),
      matching: find.byType(EditableText),
    );
    await tester.enterText(search, '전달 원피스');
    await settle(tester);
    expect(card(delivery), findsNothing, reason: '상품명은 내역 검색에서 제외한다.');
    expect(card(receipt), findsNothing);
    for (final query in ['A동 2층', '소매 닉네임']) {
      await tester.enterText(search, query);
      await settle(tester);
      expect(card(delivery), findsOneWidget);
      expect(card(receipt), findsOneWidget);
    }
    await tester.enterText(search, '없는 도매처');
    await settle(tester);
    expect(find.text('검색 결과가 없어요'), findsOneWidget);
    await tester.enterText(search, '');
    await settle(tester);
    await tester.ensureVisible(find.text('도매처별'));
    await tester.tap(find.text('도매처별'));
    await settle(tester);
    expect(
      find.byWidgetPredicate(
        (w) => w is Section && w.title == '동대문 도매상 · A동 2층' && w.count == '2',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.widgetWithText(TdsChipItem, '사입 요청'));
    await tester.tap(find.widgetWithText(TdsChipItem, '사입 요청'));
    await settle(tester);
    expect(card(pending), findsOneWidget);
    expect(card(delivery), findsNothing);
    expect(card(receipt), findsNothing);
    Future<void> openOrder(String id) async {
      final row = find
          .descendant(of: card(id), matching: find.byType(TdsListRow))
          .first;
      await tester.ensureVisible(row);
      await tester.tap(row);
    }

    await openOrder(pending);
    await settle(tester);
    expect(find.byType(RequestDetailPage), findsOneWidget);
    await tester.tap(find.byType(TdsTopNavigationBackButton));
    await settle(tester);

    await tester.ensureVisible(find.widgetWithText(TdsChipItem, '사입 중'));
    await tester.tap(find.widgetWithText(TdsChipItem, '사입 중'));
    await settle(tester);
    expect(card(delivery), findsNothing);
    expect(card(receipt), findsOneWidget);
    await tester.ensureVisible(find.widgetWithText(TdsChipItem, '재확인'));
    await tester.tap(find.widgetWithText(TdsChipItem, '재확인'));
    await settle(tester);
    expect(card(delivery), findsOneWidget);
    await openOrder(delivery);
    await settle(tester);
    expect(find.byType(RequestDetailPage), findsOneWidget);
    await tester.tap(find.byType(TdsTopNavigationBackButton));
    await settle(tester);

    await tester.ensureVisible(find.widgetWithText(TdsChipItem, '배송 완료'));
    await tester.tap(find.widgetWithText(TdsChipItem, '배송 완료'));
    await settle(tester);
    expect(card(completed), findsOneWidget);
    await openOrder(completed);
    await settle(tester);
    expect(
      find.byType(RequestDetailPage),
      findsOneWidget,
      reason: '청구서가 없는 기존 수량형 요청은 기존 상세 경로를 유지한다.',
    );
    await tester.tap(find.byType(TdsTopNavigationBackButton));
    await settle(tester);

    await tester.ensureVisible(find.text('전달 가능'));
    await tester.tap(find.text('전달 가능'));
    await settle(tester);
    expect(find.byType(DeliveryList), findsOneWidget);
    expect(find.text('상품 전달'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await drainClose(tester, fixture.store.close());
  });
}
