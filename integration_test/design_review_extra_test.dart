import 'dart:async';

import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/core/legal/legal_documents.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/chat_message_actions.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/request_partner_picker.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:agent_uncle/local/presentation/team_work.dart';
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
    await captureAllPageContent(
      tester,
      binding,
      'design-$platform-extra-$name',
    );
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

  Future<void> tapButton(WidgetTester tester, String label) async {
    final button = find.widgetWithText(TdsButton, label).last;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  Finder fieldInput(String label) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is Field && widget.label == label,
    ),
    matching: find.byType(EditableText),
  );

  Future<void> enterField(
    WidgetTester tester,
    String label,
    String value,
  ) async {
    final input = fieldInput(label).first;
    await tester.ensureVisible(input);
    await tester.tap(input);
    await settle(tester);
    await tester.enterText(input, value);
    await settle(tester);
  }

  Future<void> openFromHome(WidgetTester tester, Widget page) async {
    unawaited(openPage(tester.element(find.byType(HomeTabPage).first), page));
    await settle(tester);
  }

  AppServices servicesFor(Fixture fixture) => AppServices(
    session: fixture.session,
    workspace: fixture.workspace,
    attachments: fixture.attachments,
  );

  Future<AppServices> pumpFixtureApp(
    WidgetTester tester,
    Fixture fixture, {
    Future<void> Function(Fixture fixture)? prepare,
  }) async {
    late AppServices services;
    await tester.runAsync(() async {
      await fixture.start();
      await fixture.session.finishOnboarding();
      if (prepare != null) await prepare(fixture);
      services = servicesFor(fixture);
    });
    expect(tester.takeException(), isNull, reason: '부가 화면 검수 데이터 준비');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      services.dispose();
      await fixture.store.close();
    });
    await tester.pumpWidget(AgentUncleApp(services: services));
    await settle(tester);
    return services;
  }

  Future<void> seedRetailerNotices(Fixture fixture) async {
    final requestId = await fixture.request();
    await fixture.accept(requestId);
    await fixture.result(requestId, 2, 1);
    final deliveryId = await fixture.deliver(requestId, 1);
    await fixture.receive(deliveryId, 1);
    await fixture.session.signIn(fixture.retailer);
  }

  Future<String> seedReceivedWholesalerOrder(Fixture fixture) async {
    await fixture.session.signIn(fixture.retailer);
    final requestId = newId();
    await fixture.workspace.saveDraft(requestId, {
      'requestType': 'wholesaler',
      'uncleId': fixture.uncle,
      'wholesalers': [
        {'wholesaler': '첫 도매처', 'location': 'A동 1층', 'paymentMode': 'review'},
        {
          'wholesaler': '두 번째 도매처',
          'location': 'B동 2층',
          'paymentMode': 'review',
        },
      ],
      'address': '서울시 중구',
      'addressDetail': '101호',
    });
    await fixture.workspace.sendDraft(requestId, 'send-$requestId');
    await fixture.accept(requestId);
    await fixture.workspace.workflow('wf.billing.completeOrderPurchase', {
      'requestId': requestId,
      'version': fixture.workspace.request(requestId)!.version,
    }, 'purchase-$requestId');
    await fixture.session.signIn(fixture.retailer);
    await fixture.workspace.workflow('wf.billing.completeOrderReceipt', {
      'requestId': requestId,
      'version': fixture.workspace.request(requestId)!.version,
    }, 'receive-$requestId');
    await fixture.session.signIn(fixture.uncle);
    return requestId;
  }

  testWidgets('알림 목록, 안 읽음 필터, 빈 상태를 캡처한다', (tester) async {
    final fixture = Fixture();
    await pumpFixtureApp(tester, fixture, prepare: seedRetailerNotices);

    await openFromHome(tester, const NoticesPage());
    await capture(tester, 'notices-list');

    final unreadCount = fixture.workspace
        .records('notices')
        .where((notice) => !notice.b('read'))
        .length;
    expect(unreadCount, greaterThan(0));
    await tester.tap(find.text('안 읽음 $unreadCount'));
    await settle(tester);
    await capture(tester, 'notices-unread');

    await tester.runAsync(() async {
      for (final notice
          in fixture.workspace
              .records('notices')
              .where((notice) => !notice.b('read'))) {
        await fixture.workspace.readNotice(notice.id);
      }
    });
    await settle(tester);
    await capture(tester, 'notices-empty');

    final showAll = find.text('전체 알림 보기');
    expect(showAll, findsOneWidget);
    await tester.tap(showAll);
    await settle(tester);
    await capture(tester, 'notices-read-list');
  });

  testWidgets('운영/개인정보 PolicyPage를 캡처한다', (tester) async {
    final fixture = Fixture();
    await pumpFixtureApp(tester, fixture);

    await openFromHome(
      tester,
      const PolicyPage(
        '계정 연결 정보',
        '현재 이 기기에 저장되는 로컬 계정으로 이용 중이에요. 가입 후 역할 변경은 제공하지 않아요.',
      ),
    );
    await capture(tester, 'policy-account');
    await back(tester);

    await openFromHome(
      tester,
      PolicyPage(
        LegalDocument.privacy.title,
        '브라우저를 열지 못했어요. 다시 시도하거나 아래 주소를 브라우저에서 열어 주세요.\n${LegalDocument.privacy.url}',
      ),
    );
    await capture(tester, 'policy-privacy');
  });

  testWidgets('도매처 주문 청구서 작성과 미리보기를 캡처한다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    await pumpFixtureApp(
      tester,
      fixture,
      prepare: (fixture) async {
        requestId = await seedReceivedWholesalerOrder(fixture);
      },
    );

    await openFromHome(tester, OrderInvoicePage(requestId: requestId));
    await capture(tester, 'invoice-entry');

    await enterField(tester, '첫 도매처 상품값', '100000');
    await enterField(tester, '두 번째 도매처 상품값', '200000');
    await enterField(tester, '배송비', '5000');
    await capture(tester, 'invoice-filled');

    await tapButton(tester, '청구서 확인');
    expect(find.text('청구 상세'), findsOneWidget);
    await capture(tester, 'invoice-preview');
  });

  testWidgets('사입삼촌 선택과 메시지 수정을 캡처한다', (tester) async {
    final fixture = Fixture();
    late Record message;
    await pumpFixtureApp(
      tester,
      fixture,
      prepare: (fixture) async {
        await fixture.workspace.sendMessage(
          fixture.uncle,
          newId(),
          '새벽 2시까지 매장으로 전달 부탁드려요.',
          [],
        );
        message = fixture.workspace.records('messages').single;
      },
    );

    await openFromHome(tester, RequestPartnerPicker(selectedId: fixture.uncle));
    await capture(tester, 'request-partner-picker');
    await back(tester);

    await openFromHome(tester, ChatMessageEditor(message));
    expect(find.text('새벽 2시까지 매장으로 전달 부탁드려요.'), findsOneWidget);
    await capture(tester, 'chat-message-editor');
    await back(tester);
  });

  testWidgets('사입 동료 추가와 검색 결과를 캡처한다', (tester) async {
    final fixture = Fixture();
    await pumpFixtureApp(
      tester,
      fixture,
      prepare: (fixture) async {
        await fixture.account('청계 삼촌', AppRole.uncle);
        await fixture.session.saveProfile({'nickname': '청계 삼촌'});
        await fixture.session.signIn(fixture.uncle);
      },
    );
    await openFromHome(
      tester,
      const PageFrame(title: '팀 연결', children: [UncleTeamConnections()]),
    );
    await tapButton(tester, '사입 동료 추가');
    await capture(tester, 'colleague-search');
    await tester.enterText(find.byType(EditableText).first, '청계');
    await settle(tester);
    await tapButton(tester, '동료 찾기');
    expect(find.text('청계 삼촌'), findsOneWidget);
    await capture(tester, 'colleague-search-result');
  });
}
