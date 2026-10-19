import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/presentation/bank_account.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
import 'package:agent_uncle/local/presentation/payment_management.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'billing_history_test.dart' show seedInvoice, servicesFor;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;

void main() {
  for (final role in AppRole.values) {
    testWidgets('${role.name} 내 정보에서 결제 관리와 청구 내역으로 이동한다', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final fixture = Fixture();
      await tester.runAsync(() async {
        await fixture.start();
        await seedInvoice(fixture, 'unpaid', total: 20000);
        await seedInvoice(fixture, 'pending', total: 10000, reported: 10000);
        await seedInvoice(
          fixture,
          'confirmed',
          status: 'collected',
          reported: 10000,
          confirmed: 10000,
        );
        await seedInvoice(fixture, 'draft', status: 'draft', total: 99999);
        await fixture.store.write(fixture.uncle, newId(), (state) {
          state.put('invoices', 'pending', {
            ...state.require('invoices', 'pending'),
            'pendingReceiptAmount': 10000,
            'pendingReceiptCount': 1,
          });
          return 'pending';
        });
        if (role == AppRole.uncle) await fixture.session.signIn(fixture.uncle);
      });
      final services = servicesFor(fixture);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        services.dispose();
        await tester.runAsync(fixture.store.close);
      });
      await tester.pumpWidget(
        AppScope(
          services: services,
          child: branded(
            const PageFrame(title: '내 정보', children: [MyPage()]),
            scale: 180,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('결제 관리'));
      await tester.tap(find.text('결제 관리'));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentManagementPage), findsOneWidget);
      expect(find.text(billingMoney(20000)), findsOneWidget);
      expect(find.text('입금 확인 대기'), findsOneWidget);
      expect(find.text(billingMoney(10000)), findsOneWidget);
      expect(services.payments.cardPaymentsAvailable, isFalse);
      if (role == AppRole.retailer) {
        final cardButton = find.widgetWithText(TdsButton, '카드 결제 준비 중');
        await tester.ensureVisible(cardButton);
        expect(tester.widget<TdsButton>(cardButton).disabled, isTrue);
        expect(find.byType(PlatformBankAccount), findsOneWidget);
      } else {
        expect(find.text('카드 결제'), findsNothing);
        expect(find.byType(PlatformBankAccount), findsNothing);
      }
      final tab = role == AppRole.retailer ? '송금 전 청구서' : '청구 전송';
      await tester.ensureVisible(find.text(tab));
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(find.byType(InvoiceListPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
