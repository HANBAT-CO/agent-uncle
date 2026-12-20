import 'package:agent_uncle/features/order_summary/personal_term_editor.dart';
import 'package:agent_uncle/features/order_summary/personal_term_store.dart';
import 'package:agent_uncle/features/order_summary/personal_terms.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
import 'package:agent_uncle/remote/remote_attachments.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'local/app_flow_test.dart'
    show enter, tapButton, settle, drainClose, drainWork;
import 'local/brand_surfaces_test.dart' show branded;
import 'local/workspace_test.dart' show Fixture;
import 'remote/repositories_test.dart' show Harness, actor;

const market = PersonalTermKind.market;
const vendor = PersonalTermKind.vendor;
const ignore = PersonalTermKind.ignore;

AppServices _app(Fixture fixture) => AppServices(
  session: fixture.session,
  workspace: fixture.workspace,
  attachments: fixture.attachments,
);

PersonalTermStore _store(Database db, String id, {bool remote = false}) =>
    PersonalTermStore(db, owner: id, remote: remote, isCurrent: () => true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('별칭 종류별로 전체가 일치할 때 한 번만 변환한다', () {
    final terms = PersonalTerms.from([
      PersonalTerm(market, '디', '디오트'),
      PersonalTerm(market, 'AB 존', '뉴존'),
      PersonalTerm(vendor, '디', '디에스'),
      PersonalTerm(vendor, 'LO VE', '드루와'),
      PersonalTerm(vendor, '드루와', '드루와몰'),
      PersonalTerm(ignore, '감사합니다 사장님'),
    ]);
    expect(terms.marketAliases, ['디', 'AB 존']);
    expect(terms.market('디'), '디오트');
    expect(terms.market(' ａｂ존'), '누죤');
    expect(terms.market('디자이너'), isNull);
    expect(terms.vendor('디'), '디에스');
    expect(terms.vendor(' lo  Ve '), '드루와');
    expect(terms.vendor('LO VE 부탁해요'), isNull);
    expect(terms.vendor('LO\nVE'), isNull);
    expect(terms.ignores(' 감사합니다  사장님 '), isTrue);
    expect(terms.ignores('디오트 2층 감사합니다 사장님'), isFalse);
    expect(terms.ignores('감사합니다\n사장님'), isFalse);
    expect(terms.ignores('드루와'), isFalse);
    expect(terms.vendor('감사합니다 사장님'), isNull);
  });

  test('공용 상가와의 충돌, 숫자, 여러 줄과 빈값을 거부한다', () {
    expect(() => PersonalTerm(market, '뉴', '디오트'), throwsFormatException);
    expect(() => PersonalTerm(market, '디', '누죤'), throwsFormatException);
    expect(() => PersonalTerm(market, '디', '디'), throwsFormatException);
    expect(() => PersonalTerm(market, '디', '미등록'), throwsFormatException);
    expect(() => PersonalTerm(vendor, '11.', '도매'), throwsFormatException);
    expect(() => PersonalTerm(vendor, '별명', ' '), throwsFormatException);
    expect(() => PersonalTerm(ignore, '감사\n해요'), throwsFormatException);
  });

  test('동시 추가, 중복 방지와 기존 규칙 교체 및 삭제가 한 계정 안에서만 적용된다', () async {
    final db = await databaseFactoryMemory.openDatabase('personal-terms');
    addTearDown(db.close);
    final owner = _store(db, 'A');
    final initial = PersonalTerm(market, '나존', '누죤');
    final changed = PersonalTerm(market, '우리존', '누죤');
    final same = PersonalTerm(vendor, '드루와', '드루와');
    await Future.wait([owner.save(initial), owner.save(same)]);
    expect((await _store(db, 'A').load()).entries, hasLength(2));
    expect((await _store(db, 'B').load()).entries, isEmpty);
    expect((await _store(db, 'A', remote: true).load()).entries, isEmpty);
    await expectLater(
      owner.save(PersonalTerm(market, '나 존', '디오트')),
      throwsFormatException,
    );
    await expectLater(
      owner.save(initial, replacing: same),
      throwsFormatException,
    );
    expect((await owner.load()).vendor('드루와'), '드루와');
    await owner.save(changed, replacing: initial);
    await expectLater(owner.remove(initial), throwsFormatException);
    expect((await owner.load()).market('나존'), isNull);
    expect((await owner.load()).market('우리존'), '누죤');
    await owner.remove(changed);
    await owner.remove(same);
    expect((await owner.load()).entries, isEmpty);
  });

  test('실제 계정 교체 뒤 이전 화면 접근을 막고 로컬 탈퇴 시 해당 규칙만 정리한다', () async {
    final f = Fixture();
    await f.start();
    final app = _app(f);
    addTearDown(() async {
      app.dispose();
      await f.store.close();
    });
    final first = app.personalTerms!;
    final term = PersonalTerm(vendor, '드롸', '드루와');
    await first.save(term);
    await f.session.signOut();
    expect(app.personalTerms, isNull);
    await expectLater(first.load(), throwsStateError);
    await f.session.signIn(f.uncle);
    await expectLater(first.save(term), throwsStateError);
    expect((await app.personalTerms!.load()).entries, isEmpty);
    await app.personalTerms!.save(term);
    await f.session.signIn(f.retailer);
    await expectLater(first.load(), throwsStateError);
    expect((await app.personalTerms!.load()).vendor('드롸'), '드루와');
    await f.session.deleteAccount();
    expect(
      (await _store(f.store.database, f.retailer).load()).entries,
      isEmpty,
    );
    expect(
      (await _store(f.store.database, f.uncle).load()).entries,
      hasLength(1),
    );
  });

  test('로그인 계정 탈퇴 후 같은 ID의 로컬 사전은 유지된다', () async {
    final h = Harness();
    await h.open();
    addTearDown(h.close);
    final db = h.store.device;
    final remote = _store(db, actor, remote: true);
    final local = _store(db, actor);
    await remote.save(PersonalTerm(ignore, '고마워요'));
    await local.save(PersonalTerm(ignore, '잘 부탁합니다'));
    await h.session.deleteAccount();
    expect((await remote.load()).entries, isEmpty);
    expect((await local.load()).ignores('잘 부탁합니다'), isTrue);
  });

  test('서버 탈퇴 처리와 로그아웃 사이에 이전 화면으로 사전을 복원할 수 없다', () async {
    final h = Harness();
    await h.open();
    final app = AppServices(
      session: h.session,
      workspace: h.workspace,
      attachments: RemoteAttachmentRepository(h.store),
    );
    addTearDown(() async {
      app.dispose();
      await h.store.device.close();
      await h.client.dispose();
    });
    final old = app.personalTerms!;
    var requests = 0;
    h.onRequest = (_) async {
      requests++;
      return null;
    };
    final term = PersonalTerm(ignore, '고마워요');
    await old.save(term);
    expect((await old.load()).ignores('고마워요'), isTrue);
    expect(requests, 0);
    await h.store.clearDeletedAccount(actor);
    expect(app.personalTerms, isNull);
    await expectLater(old.save(term), throwsStateError);
    expect(
      (await _store(h.store.device, actor, remote: true).load()).entries,
      isEmpty,
    );
  });

  testWidgets('설정에서 상가 후보 선택, 저장, 수정, 삭제를 확인한다', (tester) async {
    final f = Fixture();
    await tester.runAsync(f.start);
    final app = _app(f);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        services: app,
        child: branded(const SingleChildScrollView(child: MyPage())),
      ),
    );
    await settle(tester);
    Future<void> tap(String text) async {
      final target = find.text(text).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await settle(tester);
    }

    await tap('내 주문서 사전');
    await tapButton(tester, '표현 추가');
    await enter(tester, '캡처에 나온 표현', '디');
    await tap('디오트');
    await tapButton(tester, '사전에 저장');
    await settle(tester);
    expect(find.text('상가 · 디오트'), findsOneWidget);
    await tap('디');
    await enter(tester, '상가 이름', '디자이너클럽');
    await tapButton(tester, '사전에 저장');
    await settle(tester);
    expect(find.text('상가 · 디자이너클럽'), findsOneWidget);
    await tap('디');
    await tapButton(tester, '표현 삭제');
    await tap('삭제');
    await settle(tester);
    await settle(tester);
    expect(find.text('내 주문서 사전'), findsOneWidget);
    expect(find.text('디'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    app.dispose();
    await drainClose(tester, f.store.close());
  });

  testWidgets('검토 중 편집 화면에서 돌아가기만 하면 사전에 남지 않는다', (tester) async {
    final db = (await tester.runAsync(
      () => databaseFactoryMemory.openDatabase('cancel-terms'),
    ))!;
    final store = _store(db, 'A');
    await tester.pumpWidget(branded(const SizedBox()));
    final result = editPersonalTerm(
      tester.element(find.byType(SizedBox).last),
      store,
      kind: vendor,
      alias: '드롸',
      value: '드루와',
    );
    await settle(tester);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await settle(tester);
    late bool saved;
    late PersonalTerms terms;
    await drainWork(tester, result.then((value) => saved = value));
    await drainWork(tester, store.load().then((value) => terms = value));
    expect(saved, isFalse);
    expect(terms.entries, isEmpty);
    await drainClose(tester, db.close());
  });

  testWidgets('검토 중 사용자가 저장한 도매처 및 인사말만 다음 캡처용 사전에 등록한다', (tester) async {
    final db = (await tester.runAsync(
      () => databaseFactoryMemory.openDatabase('save-terms'),
    ))!;
    final store = _store(db, 'A');
    await tester.pumpWidget(branded(const SizedBox()));
    final context = tester.element(find.byType(SizedBox).last);
    for (final kind in [vendor, ignore]) {
      final result = editPersonalTerm(
        context,
        store,
        kind: kind,
        alias: kind == vendor ? '드롸' : '감사해요',
        value: kind == vendor ? '드루와' : '',
      );
      await settle(tester);
      await tapButton(tester, '사전에 저장');
      await settle(tester);
      late bool saved;
      await drainWork(tester, result.then((value) => saved = value));
      expect(saved, isTrue);
    }
    late PersonalTerms terms;
    await drainWork(tester, store.load().then((value) => terms = value));
    expect(terms.vendor('드롸'), '드루와');
    expect(terms.ignores('감사해요'), isTrue);
    await drainClose(tester, db.close());
  });
}
