import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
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
      'design-$platform-signup-$name',
    );
  }

  Finder fieldInput(String label) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is Field && widget.label == label,
    ),
    matching: find.byType(EditableText),
  );

  Future<void> tapButton(WidgetTester tester, String label) async {
    final button = find.widgetWithText(TdsButton, label).last;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  Future<void> tapChoice(WidgetTester tester, String label) async {
    final target = find.widgetWithText(TdsChipItem, label).last;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await settle(tester);
  }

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

  Future<void> scrollDown(WidgetTester tester, {double dy = 720}) async {
    await tester.drag(find.byType(Scrollable).first, Offset(0, -dy));
    await settle(tester);
  }

  AppServices servicesFor(Fixture fixture) => AppServices(
    session: fixture.session,
    workspace: fixture.workspace,
    attachments: fixture.attachments,
  );

  Future<void> seedRetailerSignupDraft(Fixture fixture) async {
    await fixture.start();
    await fixture.session.finishOnboarding();
    await fixture.session.createAccount('소매 가입 검수');
    await fixture.session.chooseRole(AppRole.retailer);
    final documentId = await fixture.attachments.save(
      '사업자등록증.pdf',
      Uint8List.fromList([37, 80, 68, 70]),
      'application/pdf',
    );
    await fixture.session.saveProfile({
      'name': '한밭 매장',
      'contact': '김한밭',
      'phone': '01012345678',
      'bankName': '우리은행',
      'bankAccount': '123-456-789012',
      'bankHolder': '김한밭',
      'salesChannel': '온라인·오프라인 병행',
      'businessName': '한밭 상사',
      'businessNumber': '1234567890',
      'documentId': documentId,
      'address': '서울 중구',
      'postcode': '04564',
      'addressSource': 'kakao_postcode',
      'addressRoad': '서울 중구',
      'addressJibun': '',
      'addressDetail': '1층 한밭 매장',
      'terms': false,
      'privacy': false,
    }, complete: false);
  }

  Future<AppServices> pumpSignupApp(
    WidgetTester tester,
    Fixture fixture,
  ) async {
    late AppServices services;
    await tester.runAsync(() async {
      await seedRetailerSignupDraft(fixture);
      services = servicesFor(fixture);
    });
    expect(tester.takeException(), isNull, reason: '가입 검수 데이터 준비');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      services.dispose();
      await fixture.store.close();
    });
    await tester.pumpWidget(AgentUncleApp(services: services));
    await settle(tester);
    return services;
  }

  testWidgets('소매 가입 후반 단계 누락 경로를 캡처한다', (tester) async {
    final fixture = Fixture();
    await pumpSignupApp(tester, fixture);

    expect(find.byType(ProfileForm), findsOneWidget);
    expect(find.text('1 / 7'), findsOneWidget);

    await tapButton(tester, '다음');
    expect(find.text('2 / 7'), findsOneWidget);
    expect(find.text('사업자 정보를 확인해 주세요'), findsOneWidget);
    await capture(tester, 'business-attached');

    await tapButton(tester, '다음');
    expect(find.text('3 / 7'), findsOneWidget);
    expect(find.text('우편번호 04564'), findsOneWidget);
    await capture(tester, 'delivery-address');

    await tapButton(tester, '다음');
    expect(find.text('4 / 7'), findsOneWidget);
    await capture(tester, 'bank');
    await tapButton(tester, '다음');
    expect(find.text('5 / 7'), findsOneWidget);
    expect(find.text('어디에서 사입하시나요?'), findsOneWidget);
    await capture(tester, 'market');

    await tapChoice(tester, '그 외');
    await enterField(tester, '사입 시장 직접 입력', '평화시장');
    await capture(tester, 'market-other');

    await tapButton(tester, '다음');
    expect(find.text('6 / 7'), findsOneWidget);
    expect(find.text('입력한 정보를 확인해 주세요'), findsOneWidget);
    expect(find.byKey(const ValueKey('review-edit-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('review-edit-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('review-edit-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('review-edit-3')), findsOneWidget);
    await capture(tester, 'review-top');

    await scrollDown(tester);
    await capture(tester, 'review-bottom');

    await tapButton(tester, '다음');
    expect(find.text('7 / 7'), findsOneWidget);
    expect(find.text('이용에 필요한 동의를 확인해요'), findsOneWidget);
    await capture(tester, 'retailer-agreement');

    await tapButton(tester, '다음');
    expect(find.text('이용약관 동의가 필요해요.'), findsOneWidget);
    expect(find.text('개인정보 처리방침 동의가 필요해요.'), findsOneWidget);
    await capture(tester, 'agreement-error');
  });
}
