import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/profile_avatar.dart';
import 'package:agent_uncle/local/presentation/region_selection.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart'
    show PickableAttachment, drainClose, enter, settle, tapButton;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;
import '../support/service_region_picker.dart';

Future<AppServices> showHomeShell(
  WidgetTester tester,
  Fixture fixture, {
  required double width,
  required double scale,
  bool pickablePhoto = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 812);
  addTearDown(tester.view.reset);
  final services = AppServices(
    session: fixture.session,
    workspace: fixture.workspace,
    attachments: pickablePhoto
        ? PickableAttachment(fixture.attachments)
        : fixture.attachments,
  );
  await tester.pumpWidget(
    AppScope(
      services: services,
      child: branded(const HomeShell(), scale: scale),
    ),
  );
  await settle(tester);
  return services;
}

Future<void> openProfileTab(WidgetTester tester, String label) async {
  final tab = find.widgetWithText(TdsTextButton, label);
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await settle(tester);
}

Future<void> closeFixture(
  WidgetTester tester,
  Fixture fixture,
  AppServices services,
) async {
  await tester.pumpWidget(const SizedBox());
  services.dispose();
  await drainClose(tester, fixture.store.close());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = FontLoader('Paperlogy')
      ..addFont(rootBundle.load('assets/fonts/Paperlogy-5Medium.ttf'));
    await font.load();
  });

  testWidgets('소매 프로필은 업무 정보를 통합하고 수정 버튼을 하나만 제공한다', (tester) async {
    final fixture = Fixture();
    await tester.runAsync(() async {
      await fixture.start();
      await fixture.session.finishOnboarding();
      await fixture.session.saveProfile({
        'address': '서울특별시 중구 을지로 281 동대문디자인플라자',
        'addressDetail': '패션몰 5층 501호 긴 상세주소',
        'markets': ['동대문종합시장 A동 1층 액세서리', '남평화시장 B동 2층 원단'],
      });
    });
    final services = await showHomeShell(
      tester,
      fixture,
      width: 320,
      scale: 180,
    );

    await openProfileTab(tester, '내 정보');

    expect(find.text('내 업무 정보'), findsNothing);
    expect(find.widgetWithText(TdsButton, '프로필 수정'), findsOneWidget);
    expect(find.text('기본 배송지'), findsOneWidget);
    expect(find.text('사입 시장'), findsOneWidget);
    expect(find.textContaining('동대문디자인플라자'), findsOneWidget);
    expect(find.textContaining('패션몰 5층 501호 긴 상세주소'), findsOneWidget);
    expect(find.textContaining('동대문종합시장 A동 1층 액세서리'), findsOneWidget);
    expect(find.byType(ProfileForm), findsNothing);

    await tester.tap(find.textContaining('동대문디자인플라자'));
    await settle(tester);
    expect(find.byType(ProfileForm), findsNothing);

    await tapButton(tester, '프로필 수정');
    expect(find.byType(ProfileForm), findsOneWidget);
    expect(tester.takeException(), isNull);

    await closeFixture(tester, fixture, services);
  });

  testWidgets('삼촌 프로필 요약은 수정 후 활동 정보와 상태를 바로 갱신한다', (tester) async {
    final fixture = Fixture();
    await tester.runAsync(() async {
      await fixture.start();
      await fixture.session.finishOnboarding();
      await fixture.session.signIn(fixture.uncle);
      await fixture.session.saveProfile({
        'markets': ['동대문'],
        'activityDays': ['월', '화', '수', '목', '금'],
        'activityStart': '22:00',
        'activityEnd': '06:00',
      });
    });
    final services = await showHomeShell(
      tester,
      fixture,
      width: 320,
      scale: 100,
      pickablePhoto: true,
    );

    await openProfileTab(tester, '내 정보');

    expect(find.widgetWithText(TdsButton, '프로필 수정'), findsOneWidget);
    expect(find.text('도매 픽업 지역'), findsNothing);
    expect(find.text('사입 시장'), findsOneWidget);
    expect(find.text('동대문'), findsOneWidget);
    expect(find.textContaining('· 담당자'), findsNothing);
    expect(find.text('소매 배송 지역'), findsOneWidget);
    expect(find.text('업무 상태'), findsOneWidget);
    expect(find.text('요청 마감시간'), findsNothing);
    expect(find.text('서울'), findsOneWidget);
    expect(find.text('업무 중'), findsOneWidget);
    expect(
      tester.widget<TdsBadge>(find.widgetWithText(TdsBadge, '업무 중')).color,
      TdsBadgeColor.green,
    );

    await tapButton(tester, '프로필 수정');
    expect(find.byType(ProfileForm), findsOneWidget);
    expect(find.text('사입 시장 (선택)'), findsNothing);
    expect(find.text('활동 일정 (선택)'), findsNothing);
    expect(find.text('활동 일정'), findsNothing);
    expect(find.text('검색용 별명 (선택)'), findsNothing);
    expect(find.text('거래 수수료 (원/건, 선택)'), findsNothing);
    expect(find.text('요청 마감시간'), findsNothing);
    expect(find.text('휴무·안내사항'), findsNothing);
    expect(find.textContaining('정산·환불에 사용할'), findsNothing);
    expect(find.text('도매 픽업 지역'), findsNothing);
    expect(
      tester.getTopLeft(find.text('프로필 사진 (선택)')).dy,
      lessThan(tester.getTopLeft(find.text('담당자 정보')).dy),
    );
    await tapButton(tester, '프로필 사진 (선택) 첨부');
    final photo = tester
        .widget<ProfileAvatar>(find.byType(ProfileAvatar))
        .photoId;
    expect(photo, isNotEmpty);
    expect(fixture.session.current!.s('photoId'), isEmpty);

    await tapRegionChoice(tester, '남대문');
    final marketChips = find.ancestor(
      of: find.widgetWithText(TdsChipItem, '그 외'),
      matching: find.byType(TdsChip),
    );
    for (final market in ['동대문', '남대문', '그 외']) {
      expect(
        find.descendant(of: marketChips, matching: find.text(market)),
        findsOneWidget,
      );
    }
    expect(
      tester.getTopLeft(find.widgetWithText(TdsChipItem, '그 외')).dy,
      tester.getTopLeft(find.widgetWithText(TdsChipItem, '동대문')).dy,
    );
    await tapRegionChoice(tester, '그 외');
    expect(find.byType(RegionSelectionPage), findsNothing);
    expect(find.byKey(const ValueKey('marketOther-selector')), findsOneWidget);
    await openRegionPicker(tester, 'marketOther');
    expect(find.byType(RegionSelectionPage), findsOneWidget);
    await tapRegionChoice(tester, '서울');
    await tapRegionChoice(tester, '중구');
    await tapRegionChoice(tester, '대전');
    await tapRegionChoice(tester, '유성구');
    await completeRegionSelection(tester);
    expect(find.text('사입 시장 직접 입력'), findsNothing);
    await selectRegion(
      tester,
      'deliveryArea',
      '경기',
      city: '의정부시',
      replace: true,
    );
    await enter(tester, '소개', '동대문·남대문과 선택 지역에서 사입해요.');
    final working = find.byType(TdsSwitch);
    await tester.ensureVisible(working);
    await tester.tap(working);
    await settle(tester);
    await tapButton(tester, '저장하기');

    expect(find.byType(ProfileForm), findsNothing);
    expect(find.text('동대문 · 남대문 · 서울 중구 · 대전 유성구'), findsOneWidget);
    expect(find.text('경기 의정부시'), findsOneWidget);
    expect(find.text('휴무 중'), findsOneWidget);
    expect(
      tester.widget<TdsBadge>(find.widgetWithText(TdsBadge, '휴무 중')).color,
      TdsBadgeColor.yellow,
    );
    final saved = fixture.session.current!;
    expect(saved.list('markets'), ['동대문', '남대문', '서울 중구', '대전 유성구']);
    expect(saved.s('photoId'), photo);
    expect(saved.s('intro'), '동대문·남대문과 선택 지역에서 사입해요.');
    expect(saved.list('activityDays'), ['월', '화', '수', '목', '금']);
    expect(saved.s('activityStart'), '22:00');
    expect(saved.s('activityEnd'), '06:00');
    expect(saved.s('pickupArea'), '동대문 1층');
    expect(saved.s('deadline'), '22:00');
    expect(saved.fee, 1200);
    expect(saved.s('nickname'), '동대문 삼촌');
    expect(tester.takeException(), isNull);

    await closeFixture(tester, fixture, services);
  });

  testWidgets('그 외 지역은 뒤로가면 보존하고 다시 열어 해제할 수 있다', (tester) async {
    final fixture = Fixture();
    await tester.runAsync(() async {
      await fixture.start();
      await fixture.session.finishOnboarding();
      await fixture.session.signIn(fixture.uncle);
      await fixture.session.saveProfile({
        'markets': ['동대문', '서울 중구', '대전 유성구', '평화시장'],
      });
    });
    final services = await showHomeShell(
      tester,
      fixture,
      width: 320,
      scale: 180,
    );
    await openProfileTab(tester, '내 정보');
    await tapButton(tester, '프로필 수정');
    await tapRegionChoice(tester, '그 외');
    expect(find.byType(RegionSelectionPage), findsNothing);
    expect(find.byKey(const ValueKey('marketOther-selector')), findsNothing);
    await tapRegionChoice(tester, '그 외');
    expect(find.byType(RegionSelectionPage), findsNothing);
    expect(find.byKey(const ValueKey('marketOther-selector')), findsOneWidget);
    await openRegionPicker(tester, 'marketOther');
    for (final area in ['서울 중구', '대전 유성구', '평화시장']) {
      expect(find.byKey(ValueKey('selected-region-$area')), findsOneWidget);
    }
    await tapRegionChoice(tester, '서울');
    await tapRegionChoice(tester, '강남구');
    final picker = tester.element(find.byType(RegionSelectionPage));
    Navigator.of(picker).pop();
    await settle(tester);
    final selector = find.byKey(const ValueKey('marketOther-selector'));
    expect(
      tester.widget<TdsTextFieldButton>(selector).value,
      '서울 중구 · 대전 유성구 · 평화시장',
    );
    await openRegionPicker(tester, 'marketOther');
    expect(find.byKey(const ValueKey('selected-region-서울 강남구')), findsNothing);
    for (final area in ['서울 중구', '대전 유성구', '평화시장']) {
      final remove = find.descendant(
        of: find.byKey(ValueKey('selected-region-$area')),
        matching: find.byType(TdsTextButton),
      );
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
    }
    await completeRegionSelection(tester);
    expect(selector, findsNothing);
    await tapButton(tester, '저장하기');
    expect(fixture.session.current!.list('markets'), ['동대문']);
    expect(find.text('동대문'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await closeFixture(tester, fixture, services);
  });
}
