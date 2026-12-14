import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/data/local_attachments.dart';
import 'package:agent_uncle/local/data/local_session.dart';
import 'package:agent_uncle/local/data/local_store.dart';
import 'package:agent_uncle/local/data/local_workspace.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
import 'package:agent_uncle/local/presentation/profile_avatar.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart' show databaseFactoryMemory;
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart'
    show PickableAttachment, drainClose, enter, settle, tapButton;
import 'brand_surfaces_test.dart' show branded;
import '../support/profile_time_picker.dart';
import '../support/service_region_picker.dart';

class _Signup {
  late LocalStore store;
  late LocalSessionRepository session;
  late AppServices services;

  Future<void> open(
    WidgetTester tester,
    AppRole role, {
    double scale = 100,
  }) async {
    await tester.runAsync(() async {
      store = LocalStore(await databaseFactoryMemory.openDatabase(newId()));
      await store.initialize();
      session = LocalSessionRepository(store);
      final workspace = LocalWorkspaceRepository(store, session);
      services = AppServices(
        session: session,
        workspace: workspace,
        attachments: PickableAttachment(
          LocalAttachmentRepository(store, session, workspace),
        ),
      );
      await session.finishOnboarding();
      await session.createAccount('가입 테스트');
      await session.chooseRole(role);
    });
    await tester.pumpWidget(
      scale == 100
          ? AgentUncleApp(services: services)
          : AppScope(
              services: services,
              child: branded(const AccountLanding(), scale: scale),
            ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await drainClose(tester, store.close());
  }
}

Finder input(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is Field && w.label == label),
  matching: find.byType(TdsTextField),
);

Future<void> channel(WidgetTester tester, String label) async {
  final day = find.byKey(ValueKey('activity-day-$label'));
  final item = day.evaluate().isNotEmpty
      ? day
      : find.widgetWithText(TdsChipItem, label);
  await tester.ensureVisible(item);
  await tester.tap(item);
  await settle(tester);
}

void main() {
  testWidgets('소매 가입의 하이픈·복수 채널·사진·항목별 오류를 유지한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final f = _Signup();
    await f.open(tester, AppRole.retailer);
    expect(find.text('저장하고 로그아웃'), findsNothing);
    expect(find.byType(TdsTopNavigationBackButton), findsNothing);
    expect(find.text('입력한 정보는 자동으로 저장돼요.'), findsNothing);
    expect(
      tester.getTopLeft(find.text('이전')).dy,
      greaterThan(tester.getBottomLeft(find.text('다음')).dy),
    );
    expect(
      TdsTheme.of(tester.element(input('매장명'))).color('greyOpacity50'),
      TdsPalette.white,
    );

    await enter(tester, '매장명', '한밭 매장');
    await enter(tester, '담당자명', '홍담당');
    await enter(tester, '연락처', '01012');
    await channel(tester, '온라인');
    await channel(tester, '오프라인');
    expect(f.session.current!.s('salesChannel'), '온라인·오프라인 병행');
    expect(find.widgetWithText(TdsChipItem, '온라인·오프라인 병행'), findsNothing);

    await tapButton(tester, '다음');
    final phone = tester.widget<TdsTextField>(input('연락처'));
    expect(phone.hasError, isTrue);
    expect(phone.focusNode!.hasFocus, isTrue);
    expect(
      tester.getRect(input('연락처')).top,
      greaterThanOrEqualTo(
        tester.getRect(find.byKey(const ValueKey('page-header'))).bottom,
      ),
    );
    expect(
      tester.getRect(input('연락처')).bottom,
      lessThan(tester.getRect(find.text('다음')).top),
    );
    await enter(tester, '연락처', '0101234567');
    await tapButton(tester, '다음');
    expect(tester.widget<TdsTextField>(input('연락처')).hasError, isTrue);
    await enter(tester, '연락처', '010123456789');
    await tapButton(tester, '다음');
    expect(tester.widget<TdsTextField>(input('연락처')).hasError, isTrue);
    expect(
      tester.widget<TdsTextField>(input('연락처')).controller!.text,
      '010-1234-56789',
    );
    await enter(tester, '연락처', '+82 10 1234 5678');
    expect(
      tester.widget<TdsTextField>(input('연락처')).controller!.text,
      '010-1234-5678',
    );
    expect(tester.widget<TdsTextField>(input('연락처')).hasError, isFalse);

    await tapButton(tester, '다음');
    expect(find.text('사업자 정보를 확인해 주세요'), findsOneWidget);
    expect(find.text('JPG, JPEG, PNG, PDF 파일 · 최대 10MB'), findsOneWidget);
    await enter(tester, '사업자명', '한밭 상사');
    await enter(tester, '사업자등록번호', '12345');
    await tapButton(tester, '다음');
    expect(tester.widget<TdsTextField>(input('사업자등록번호')).hasError, isTrue);
    expect(find.text('사업자등록증을 첨부해 주세요.'), findsOneWidget);
    await enter(tester, '사업자등록번호', '1234567890');
    expect(
      tester.widget<TdsTextField>(input('사업자등록번호')).controller!.text,
      '123-45-67890',
    );
    await tapButton(tester, '사업자등록증 (필수) 첨부');
    await tapButton(tester, '다음');
    await tapButton(tester, '다음');
    expect(
      tester
          .widget<TdsTextFieldButton>(
            find.byKey(const ValueKey('address-selector')),
          )
          .hasError,
      isTrue,
    );
    expect(tester.widget<TdsTextField>(input('상세주소')).hasError, isTrue);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('사입삼촌은 지역·시장·일정을 선택하고 확인 화면에서 수정해 가입한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final f = _Signup();
    await f.open(tester, AppRole.uncle);
    expect(find.text('1 / 6'), findsOneWidget);
    expect(input('매장명'), findsNothing);
    expect(input('활동명·업체명'), findsNothing);
    expect(input('담당자명'), findsNothing);
    expect(
      tester.getSize(find.widgetWithText(TdsTextButton, '이전')).height,
      greaterThanOrEqualTo(44),
    );
    await enter(tester, '이름(실명)', '김한밭');
    await enter(tester, '연락처', '01098765432');
    await tapButton(tester, '다음');
    expect(find.text('2 / 6'), findsOneWidget);
    await enter(tester, '은행명', '우리은행');
    await enter(tester, '계좌번호', '123-456-789012');
    await enter(tester, '예금주명', '테스트 담당자');
    await tapButton(tester, '다음');
    expect(find.text('3 / 6'), findsOneWidget);
    expect(find.byKey(const ValueKey('pickupArea-selector')), findsOneWidget);
    expect(input('도매 픽업 지역'), findsNothing);
    expect(input('사업자명'), findsNothing);
    await tester.tap(find.text('이전'));
    await settle(tester);
    expect(find.text('정산받을 계좌를 알려주세요'), findsOneWidget);
    await tapButton(tester, '이전');
    expect(input('이름(실명)'), findsOneWidget);
    expect(
      tester.widget<TdsTextField>(input('이름(실명)')).controller!.text,
      '김한밭',
    );
    await tapButton(tester, '다음');
    await tapButton(tester, '다음');
    await selectRegion(tester, 'pickupArea', '서울', district: '중구');
    await selectRegion(tester, 'deliveryArea', '대전', district: '유성구');
    await tapButton(tester, '다음');
    expect(input('요청 마감시간'), findsNothing);
    expect(
      tester.widget<TdsTextFieldButton>(timeInput('요청 마감시간')).hasError,
      isTrue,
    );
    expect(
      tester.getRect(timeInput('요청 마감시간')).bottom,
      lessThan(tester.getRect(find.text('다음')).top),
    );
    await selectTime(tester, '요청 마감시간', '23:00');
    await tapButton(tester, '다음');
    expect(find.text('이동수단'), findsNothing);
    expect(find.text('도보'), findsNothing);
    await channel(tester, '동대문');
    expect(
      tester.getTopLeft(find.text('그 외')).dy,
      equals(tester.getTopLeft(find.text('남대문')).dy),
    );
    await channel(tester, '그 외');
    await enter(tester, '사입 시장 직접 입력', '평화시장');
    Future<void> chooseSchedule(String label) async {
      final selection = find.text(label);
      await tester.ensureVisible(selection);
      await tester.tap(selection);
      await settle(tester);
    }

    expect(find.byKey(const ValueKey('activity-day-월')), findsNothing);
    await chooseSchedule('주간 / 남대문 사입');
    expect(f.session.current!.s('activityStart'), '09:00');
    expect(f.session.current!.s('activityEnd'), '18:00');
    expect(f.session.current!.list('activityDays'), ['월', '화', '수', '목', '금']);
    await chooseSchedule('동대문 야간 사입');
    expect(f.session.current!.s('activityStart'), '22:00');
    await chooseSchedule('요일 / 시간 직접 지정하기');
    await channel(tester, '평일');
    expect(f.session.current!.list('activityDays'), isEmpty);
    await channel(tester, '평일');
    final weekdayRects = [
      for (final day in ['월', '화', '수', '목', '금', '토', '일'])
        tester.getRect(find.byKey(ValueKey('activity-day-$day'))),
    ];
    expect(weekdayRects.map((rect) => rect.top).toSet(), hasLength(1));
    expect(weekdayRects.first.left, greaterThanOrEqualTo(0));
    expect(weekdayRects.last.right, lessThanOrEqualTo(390));
    await channel(tester, '토');
    expect(f.session.current!.s('activityEnd'), '06:00');
    await settle(tester);
    expect(f.session.current!.data['markets'], ['동대문', '평화시장']);
    expect(f.session.current!.data['activityDays'], [
      '월',
      '화',
      '수',
      '목',
      '금',
      '토',
    ]);
    expect(f.session.current!.s('activityStart'), '22:00');
    expect(f.session.current!.s('activityEnd'), '06:00');
    await tapButton(tester, '다음');
    expect(find.text('가입 정보를 확인해 주세요'), findsOneWidget);
    expect(find.text('서울 중구'), findsOneWidget);
    expect(find.text('대전 유성구'), findsOneWidget);
    expect(find.textContaining('다음 날 06:00'), findsOneWidget);
    expect(find.text('사업자 서류'), findsNothing);

    final editRegions = find.byKey(const ValueKey('review-edit-2'));
    await tester.ensureVisible(editRegions);
    await tester.tap(editRegions);
    await settle(tester);
    expect(find.text('수정 완료'), findsOneWidget);
    await selectRegion(
      tester,
      'deliveryArea',
      '경기',
      city: '의정부시',
      replace: true,
    );
    await tapButton(tester, '수정 완료');
    expect(find.text('가입 정보를 확인해 주세요'), findsOneWidget);
    expect(find.text('경기 의정부시'), findsOneWidget);

    final editSchedule = find.byKey(const ValueKey('review-edit-3'));
    await tester.ensureVisible(editSchedule);
    await tester.tap(editSchedule);
    await settle(tester);
    await channel(tester, '일정에 따라 달라요');
    expect(f.session.current!.s('activityStart'), isEmpty);
    expect(f.session.current!.s('activityEnd'), isEmpty);
    await selectTime(tester, '활동 시작 (선택)', '21:30');
    await selectTime(tester, '활동 종료 (선택)', '05:30');
    await settle(tester);
    expect(f.session.current!.s('activityHours'), '직접 설정');
    await tester.tap(find.text('이전'));
    await settle(tester);
    expect(find.text('가입 정보를 확인해 주세요'), findsOneWidget);
    expect(find.textContaining('21:30 – 다음 날 05:30'), findsOneWidget);

    await tapButton(tester, '다음');
    expect(find.text('이용에 필요한 동의를 확인해요'), findsOneWidget);
    expect(find.text('입력한 정보는 자동으로 저장돼요.'), findsNothing);
    expect(find.textContaining('개발용 동의 화면'), findsNothing);
    await tapButton(tester, '다음');
    expect(f.session.current!.complete, isFalse);
    for (final label in ['[필수] 서비스 이용 동의 확인', '[필수] 개인정보 처리 동의 확인']) {
      final choice = find.text(label);
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await settle(tester);
    }
    await tapButton(tester, '다음');
    await tester.ensureVisible(find.byType(ProfileAvatar));
    expect(
      tester.getCenter(find.text('프로필 사진 (선택)')).dy,
      lessThan(tester.getCenter(find.byType(ProfileAvatar)).dy),
    );
    expect(
      tester.getBottomLeft(find.byType(ProfileAvatar)).dy,
      lessThan(tester.getTopLeft(find.text('프로필 사진 등록하기')).dy),
    );
    await tapButton(tester, '프로필 사진 등록하기');
    expect(f.session.current!.s('photoId'), isNotEmpty);
    expect(
      find.descendant(
        of: find.byType(ProfileAvatar),
        matching: find.byWidgetPredicate(
          (w) => w is TdsAssetImage && w.bytes != null,
        ),
      ),
      findsOneWidget,
    );
    expect(f.session.current!.complete, isFalse);
    await tapButton(tester, '사입삼춘 시작하기');
    expect(f.session.current!.complete, isTrue);
    expect(f.session.current!.name, '김한밭');
    expect(find.text('받을 대금과 지급 현황을\n놓치지 않아요'), findsOneWidget);
    await tapButton(tester, '건너뛰기');
    expect(find.text('김한밭 삼촌'), findsOneWidget);
    expect(f.session.current!.s('documentId'), isEmpty);
    expect(f.session.current!.s('businessNumber'), isEmpty);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('소매 사업자 정보를 입력하다 역할을 바꿔도 삼촌 가입을 마친다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final f = _Signup();
    await f.open(tester, AppRole.retailer);
    await enter(tester, '매장명', '이전 매장');
    await enter(tester, '담당자명', '김삼촌');
    await enter(tester, '연락처', '01012345678');
    await channel(tester, '온라인');
    await tapButton(tester, '다음');
    await enter(tester, '사업자등록번호', '12345');
    await tester.tap(find.text('이전'));
    await settle(tester);
    await tester.tap(find.text('이전'));
    await settle(tester);
    await tester.tap(find.text('사입삼촌'));
    await settle(tester);
    await tapButton(tester, '선택한 역할로 계속');
    expect(find.text('1 / 6'), findsOneWidget);
    await tapButton(tester, '다음');
    await enter(tester, '은행명', '우리은행');
    await enter(tester, '계좌번호', '123-456-789012');
    await enter(tester, '예금주명', '테스트 담당자');
    await tapButton(tester, '다음');
    expect(input('사업자등록번호'), findsNothing);
    await selectRegion(tester, 'pickupArea', '서울', district: '중구');
    await selectRegion(tester, 'deliveryArea', '서울');
    await selectTime(tester, '요청 마감시간', '23:00');
    await tapButton(tester, '다음');
    await tapButton(tester, '다음');
    await tapButton(tester, '다음');
    final allConsent = find.byKey(const ValueKey('uncle-consent-all'));
    await tester.ensureVisible(allConsent);
    await tester.tap(
      find.descendant(of: allConsent, matching: find.byType(TdsCheckbox)),
    );
    await settle(tester);
    expect(f.session.current!.b('terms'), isTrue);
    expect(f.session.current!.b('privacy'), isTrue);
    await tapButton(tester, '다음');
    expect(find.text('사입삼춘에 오신 것을 환영해요!'), findsOneWidget);
    expect(f.session.current!.complete, isFalse);
    await tapButton(tester, '사입삼춘 시작하기');
    expect(f.session.current!.complete, isTrue);
    expect(f.session.current!.role, AppRole.uncle);
    expect(f.session.current!.name, '김삼촌');
    expect(f.session.current!.s('businessNumber'), '123-45');
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  for (final width in [320.0, 360.0, 390.0, 430.0]) {
    testWidgets('사입삼촌 지역·일정 선택이 너비 $width에 맞는다', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.reset);
      final f = _Signup();
      await f.open(tester, AppRole.uncle, scale: width == 360 ? 100 : 180);
      await enter(tester, '이름(실명)', '김한밭');
      await enter(tester, '연락처', '01012345678');
      await tapButton(tester, '다음');
      await enter(tester, '은행명', '우리은행');
      await enter(tester, '계좌번호', '123-456-789012');
      await enter(tester, '예금주명', '테스트 담당자');
      await tapButton(tester, '다음');
      await selectRegion(tester, 'pickupArea', '서울', district: '중구');
      await selectRegion(tester, 'deliveryArea', '서울');
      await selectTime(tester, '요청 마감시간', '00:00');
      await tapButton(tester, '다음');
      await tester.ensureVisible(find.text('요일 / 시간 직접 지정하기'));
      await tester.tap(find.text('요일 / 시간 직접 지정하기'));
      await settle(tester);
      await channel(tester, '주말');
      await channel(tester, '그 외');
      await enter(tester, '사입 시장 직접 입력', '부산 진시장');
      expect(find.text('이동수단'), findsNothing);
      await selectTime(tester, '활동 시작 (선택)', '23:59');
      await selectTime(tester, '활동 종료 (선택)', '00:00');
      await tapButton(tester, '다음');
      expect(find.text('가입 정보를 확인해 주세요'), findsOneWidget);
      expect(f.session.current!.s('deadline'), '00:00');
      expect(f.session.current!.s('activityStart'), '23:59');
      expect(f.session.current!.s('activityEnd'), '00:00');
      expect(tester.takeException(), isNull);
      await f.close(tester);
    });

    testWidgets('가입 폼과 오류 안내가 너비 $width·큰 글자에 맞는다', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.reset);
      final f = _Signup();
      await f.open(tester, AppRole.retailer, scale: 180);
      await tapButton(tester, '다음');
      expect(tester.widget<TdsTextField>(input('매장명')).hasError, isTrue);
      await channel(tester, '온라인');
      await channel(tester, '오프라인');
      expect(find.widgetWithText(TdsChipItem, '온라인'), findsOneWidget);
      expect(find.widgetWithText(TdsChipItem, '오프라인'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await f.close(tester);
    });
  }
}
