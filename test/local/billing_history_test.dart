import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/billing_summary.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;

Future<void> seedInvoice(
  Fixture fixture,
  String id, {
  String status = 'sent',
  int total = 10000,
  int reported = 0,
  int confirmed = 0,
  String? retailer,
  List<String>? managers,
}) => fixture.store.write(fixture.uncle, newId(), (state) {
  state.put('invoices', id, {
    'retailerId': retailer ?? fixture.retailer,
    'managerIds': managers ?? [fixture.uncle],
    'readers': [fixture.retailer, fixture.uncle],
    'status': status,
    'adjustedTotalAmount': total,
    'reportedReceiptAmount': reported,
    'confirmedReceiptAmount': confirmed,
    'remainingDueAmount': total - confirmed,
  });
  return id;
});

Set<String> entryIds(AppServices app, BillingHistoryTab tab) => {
  for (final group in billingHistoryGroups(app, tab))
    for (final entry in group.entries) entry.id,
};

AppServices servicesFor(Fixture fixture) => AppServices(
  session: fixture.session,
  workspace: fixture.workspace,
  attachments: fixture.attachments,
);

void main() {
  test('송금 신고와 실제 입금 확인은 역할별로 분류하고 반려 시 되돌린다', () async {
    final fixture = Fixture();
    await fixture.start();
    final app = servicesFor(fixture);
    addTearDown(() async {
      app.dispose();
      await fixture.store.close();
    });
    await seedInvoice(fixture, 'unpaid');
    await seedInvoice(fixture, 'partial', reported: 5000);
    await seedInvoice(fixture, 'reported', reported: 10000);
    await seedInvoice(
      fixture,
      'confirmed',
      status: 'collected',
      reported: 10000,
      confirmed: 10000,
    );
    await seedInvoice(fixture, 'zero', status: 'collected', total: 0);
    await seedInvoice(fixture, 'draft', status: 'draft');
    await seedInvoice(fixture, 'other', retailer: 'other', managers: ['other']);

    expect(
      billingHistoryTabsForRole(AppRole.retailer).map((tab) => tab.label),
      ['송금 전 청구서', '송금 완료'],
    );
    expect(billingHistoryTabsForRole(AppRole.uncle).map((tab) => tab.label), [
      '청구 전',
      '청구 전송',
      '입금 완료',
    ]);
    expect(entryIds(app, BillingHistoryTab.retailerPendingTransfer), {
      'unpaid',
      'partial',
    });
    expect(entryIds(app, BillingHistoryTab.retailerTransferCompleted), {
      'reported',
      'confirmed',
      'zero',
    });
    expect(entryIds(app, BillingHistoryTab.unclePendingInvoice), isEmpty);

    await fixture.session.signIn(fixture.uncle);
    expect(entryIds(app, BillingHistoryTab.unclePendingInvoice), {'draft'});
    expect(entryIds(app, BillingHistoryTab.uncleIssued), {
      'unpaid',
      'partial',
      'reported',
    });
    expect(entryIds(app, BillingHistoryTab.unclePaidIn), {'confirmed', 'zero'});
    expect(entryIds(app, BillingHistoryTab.retailerPendingTransfer), isEmpty);

    await seedInvoice(fixture, 'reported');
    await fixture.session.signIn(fixture.retailer);
    expect(entryIds(app, BillingHistoryTab.retailerPendingTransfer), {
      'unpaid',
      'partial',
      'reported',
    });
  });

  testWidgets('청구 목록의 선택한 탭은 실시간 데이터 갱신 후에도 유지된다', (tester) async {
    final fixture = Fixture();
    await tester.runAsync(() async {
      await fixture.start();
      await seedInvoice(fixture, 'invoice', reported: 10000);
    });
    final app = servicesFor(fixture);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      app.dispose();
      await tester.runAsync(fixture.store.close);
    });
    await tester.pumpWidget(
      AppScope(services: app, child: branded(const InvoiceListPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('송금 완료'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<BillingHistoryFilters>(find.byType(BillingHistoryFilters))
          .selectedIndex,
      1,
    );

    await tester.runAsync(() => seedInvoice(fixture, 'invoice'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<BillingHistoryFilters>(find.byType(BillingHistoryFilters))
          .selectedIndex,
      1,
    );
    expect(find.text('송금 완료한 청구서가 없어요'), findsOneWidget);
  });

  testWidgets('홈 청구 섹션은 계정 역할을 바꾸면 해당 역할의 기본 탭을 표시한다', (tester) async {
    final fixture = Fixture();
    await tester.runAsync(fixture.start);
    final app = servicesFor(fixture);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      app.dispose();
      await tester.runAsync(fixture.store.close);
    });
    await tester.pumpWidget(
      AppScope(services: app, child: branded(const BillingHistorySection())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('송금 완료'));
    await tester.runAsync(() => fixture.session.signIn(fixture.uncle));
    await tester.pumpAndSettle();
    expect(find.text('청구, 회수 현황'), findsOneWidget);
    expect(
      tester
          .widget<BillingHistoryFilters>(find.byType(BillingHistoryFilters))
          .selectedIndex,
      0,
    );
    expect(tester.takeException(), isNull);
  });
}
