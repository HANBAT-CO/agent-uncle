import 'dart:async';

import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/billing_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../test/local/workspace_test.dart' show Fixture;
import '../test/support/service_region_picker.dart';
import 'all_pages_capture.dart';

// 실제 네이티브 렌더링을 검수하되 운영 서버에는 연결하지 않는다.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  final platform = ios ? 'ios' : 'android';
  var converted = false;

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (!ios && !converted) {
      await binding.convertFlutterSurfaceToImage();
      converted = true;
      await settle(tester);
    }
    expect(tester.takeException(), isNull, reason: name);
    await captureAllPageContent(tester, binding, 'design-$platform-$name');
  }

  Future<void> tab(WidgetTester tester, String label) async {
    final bar = tester.widget<TdsLiquidTabBar>(find.byType(TdsLiquidTabBar));
    final index = bar.items.indexWhere((item) => item.label == label);
    expect(index, greaterThanOrEqualTo(0));
    // UIKit 탭의 합성 포인터 제한 때문에 동일한 선택 콜백을 호출한다.
    expect(await bar.onSelected(index), isTrue);
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.byType(TdsTopNavigationBackButton).hitTestable());
    await settle(tester);
  }

  testWidgets('양쪽 역할의 주요 화면과 선택 상태를 작은 네이티브 화면에서 검수한다', (tester) async {
    final f = Fixture();
    await f.start();
    await f.session.saveProfile({'name': '한밭만물상', 'businessName': '한밭만물상'});
    await f.session.signIn(f.uncle);
    await f.session.saveProfile({
      'name': '동대문 삼촌',
      'businessName': '동대문 사입',
      'markets': ['동대문', '남대문'],
      'intro': '도매처 픽업부터 매장 전달까지 꼼꼼하게 함께해요.',
    });
    final orders = <String>[];
    final stores = ['모노룸', '데일리웨어', '오브제', '라온', '무드서울'];
    for (var i = 0; i < stores.length; i++) {
      final id = await f.wholesalerRequest(
        wholesalers: [
          {
            'wholesaler': stores[i],
            'location': '디오트 2층 ${21 + i}호',
            'paymentMode': 'direct',
          },
        ],
      );
      orders.add(id);
      if (i == 0) continue;
      await f.accept(id);
      if (i >= 2) {
        await f.workspace.completeOrderPurchase(
          id,
          f.workspace.request(id)!.version,
        );
      }
      if (i >= 3) {
        await f.session.signIn(f.retailer);
        await f.workspace.completeOrderReceipt(
          id,
          f.workspace.request(id)!.version,
        );
        await f.session.signIn(f.uncle);
        await f.workspace.issueOrderInvoice({
          'requestId': id,
          'version': f.workspace.request(id)!.version,
          'goods': [
            {'wholesaler': stores[i], 'amount': i == 3 ? 125000 : 85000},
          ],
          'deliveryFeeAmount': 5000,
          'paymentIds': <String>[],
          'paymentVersions': <String, int>{},
        });
      }
    }
    await f.workspace.sendMessage(
      f.retailer,
      newId(),
      '라온 도매처 픽업 완료했어요. 매장으로 전달할게요.',
      [],
    );
    await f.session.signIn(f.retailer);
    await f.workspace.sendMessage(
      f.uncle,
      newId(),
      '감사합니다. 도착하시면 연락 부탁드려요!',
      [],
    );
    await f.session.finishOnboarding();
    final services = AppServices(
      session: f.session,
      workspace: f.workspace,
      attachments: f.attachments,
    );
    await tester.pumpWidget(AgentUncleApp(services: services));
    await settle(tester);

    for (final role in ['retailer', 'uncle']) {
      if (role == 'uncle') {
        await f.session.signIn(f.uncle);
        await settle(tester);
      }
      await tab(tester, '홈');
      await capture(tester, '$role-home');
      final filter = find.widgetWithText(
        TdsChipItem,
        role == 'retailer' ? '송금 완료' : '청구 전송',
      );
      await tester.ensureVisible(filter);
      await settle(tester);
      await capture(tester, '$role-billing');
      await tester.tap(filter);
      await settle(tester);
      await capture(tester, '$role-billing-selected');
      final allBills = find.text('청구 내역 모두 보기');
      await tester.ensureVisible(allBills);
      await tester.tap(allBills);
      await settle(tester);
      await tester.tap(
        find.widgetWithText(
          TdsChipItem,
          role == 'retailer' ? '송금 전 청구서' : '청구 전송',
        ),
      );
      await settle(tester);
      await capture(tester, '$role-invoices');
      final card = find.byType(BillingInvoiceCard).first;
      await tester.tap(card);
      await settle(tester);
      await capture(tester, '$role-invoice-detail');
      await back(tester);
      await back(tester);
      await tab(tester, '업무');
      await capture(tester, '$role-work');
      unawaited(
        openPage(
          tester.element(find.byType(HomeTabPage).first),
          RequestDetailPage(orders[1]),
        ),
      );
      await settle(tester);
      await capture(tester, '$role-order');
      await back(tester);
      if (role == 'retailer') {
        final orderButton = find.widgetWithText(TdsButton, '사입하기');
        final gesture = await tester.startGesture(
          tester.getCenter(orderButton),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await capture(tester, '$role-work-pressed');
        await gesture.up();
        await settle(tester);
        await capture(tester, '$role-order-editor');
        await back(tester);
      }
      await tab(tester, '대화하기');
      await capture(tester, '$role-chats');
      unawaited(
        openPage(
          tester.element(find.byType(HomeTabPage).first),
          ChatPage(role == 'retailer' ? f.uncle : f.retailer),
        ),
      );
      await settle(tester);
      await capture(tester, '$role-conversation');
      await back(tester);
      await tab(tester, role == 'retailer' ? '사입삼촌' : '연결');
      await capture(tester, '$role-connections');
      await tab(tester, '내 정보');
      await capture(tester, '$role-profile');
      await tester.tap(find.text('프로필 수정'));
      await settle(tester);
      await capture(tester, '$role-profile-edit');
      if (role == 'uncle') {
        await tester.ensureVisible(find.text('활동·운영 정보'));
        await settle(tester);
        await capture(tester, '$role-profile-operation');
        await tapRegionChoice(tester, '그 외');
        await tester.ensureVisible(
          find.byKey(const ValueKey('marketOther-selector')),
        );
        await capture(tester, '$role-markets-selected');
        await openRegionPicker(tester, 'marketOther');
        await tapRegionChoice(tester, '서울');
        await tapRegionChoice(tester, '중구');
        await capture(tester, '$role-market-region');
        await completeRegionSelection(tester);
      }
      await back(tester);
    }
    await tester.pumpWidget(const SizedBox());
    await f.session.createAccount('가입 검수');
    await f.session.chooseRole(AppRole.uncle);
    await f.session.saveProfile({
      'contact': '김한밭',
      'phone': '01098765432',
      'bankName': '우리은행',
      'bankAccount': '123456789012',
      'bankHolder': '김한밭',
      'pickupArea': '서울 중구',
      'deliveryArea': '대전 유성구',
      'deadline': '23:00',
    });
    await tester.pumpWidget(AgentUncleApp(services: services));
    await settle(tester);
    await capture(tester, 'signup-contact');
    for (var step = 0; step < 3; step++) {
      await tester.tap(find.widgetWithText(TdsButton, '다음'));
      await settle(tester);
      expect(find.text('${step + 2} / 6'), findsOneWidget);
    }
    await tapRegionChoice(tester, '동대문');
    for (final title in ['동대문 야간 사입', '요일 / 시간 직접 지정하기']) {
      await tester.ensureVisible(find.text(title));
      await tester.tap(find.text(title));
      await settle(tester);
    }
    await tester.ensureVisible(find.text('활동 일정 (선택)'));
    await settle(tester);
    await capture(tester, 'signup-schedule-selected');
    await tester.tap(find.widgetWithText(TdsButton, '다음'));
    await settle(tester);
    await capture(tester, 'signup-review');
    await tester.tap(find.widgetWithText(TdsButton, '다음'));
    await settle(tester);
    await capture(tester, 'signup-agreement');
    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await f.store.close();
  });
}
