import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:agent_uncle/features/order_summary/order_candidate.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/main.dart' as app;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../support/request_workflow.dart' show shareResult;
import 'app_flow_test.dart' show drainClose, enter, settle, tapButton;
import 'workspace_test.dart' show Fixture;

class Launch {
  Launch({this.operation, this.expectedText});
  final String? expectedText;
  final String? operation;
  final data = Fixture();
  final _capture = GlobalKey();
  late final AppServices services;
  int calls = 0;
  int picks = 0;

  Future<void> start(
    WidgetTester t, {
    bool uncle = false,
    bool newAccount = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(375, 812);
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      await data.start();
      if (uncle) await data.session.signIn(data.uncle);
      if (newAccount) await data.session.createAccount('합성 신규 계정');
    });
    final bytes = File('test/fixtures/synthetic-order.png').readAsBytesSync();
    services = AppServices(
      session: data.session,
      workspace: data.workspace,
      attachments: data.attachments,
      orderPicker: (source, count, remaining) async {
        expect(source, OrderInputSource.photos);
        expect(count, maxFiles);
        expect(remaining, maxBatchBytes);
        picks++;
        return [XFile.fromData(bytes, name: 'sample.png', path: 'sample.png')];
      },
      summaryFor: (owner) => ProjectSummaryTransport(
        project: Uri.https('project.invalid'),
        publishableKey: 'test-public',
        accessToken: () async => 'test-session',
        clientFactory: () => MockClient((request) async {
          calls++;
          expect(owner, data.session.current!.id);
          expect(
            request.url,
            Uri.https('project.invalid', '/functions/v1/order-summary'),
          );
          final body = jsonDecode(request.body);
          expect(body['version'], contractVersion);
          final file = body['files'].single;
          expect(file, {
            'id': 'b1-1',
            'mime': expectedText == null ? 'image/png' : 'text/plain',
            'data': base64Encode(
              expectedText == null ? bytes : utf8.encode(expectedText!),
            ),
          });
          final result =
              jsonDecode(
                    File(
                      'test/fixtures/order_summary_response.json',
                    ).readAsStringSync(),
                  )
                  as Json;
          final rows = (result['rows'] as List).cast<Json>();
          rows.first.addAll({
            'address': null,
            'unit_price': 3000,
            'amount': 6000,
            'review': [
              {'field': 'address', 'reason': '원본에 위치가 없음'},
            ],
          });
          rows[1]['kind'] = 'cancel';
          rows[2]['kind'] = null;
          (rows[2]['review'] as List).add({'field': 'kind', 'reason': '미확인'});
          if (operation case final label?) {
            rows[1].addAll({
              'kind': label == '추가 요청' ? 'change' : null,
              'address': '지하1층 가09호',
              'review': [
                ...(rows[1]['review'] as List),
                {'field': 'kind', 'reason': label},
              ],
            });
          }
          return http.Response.bytes(utf8.encode(jsonEncode(result)), 200);
        }),
      ),
    );
    await t.pumpWidget(
      RepaintBoundary(
        key: _capture,
        child: app.LocalBootstrap(initialize: () async => services),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(find.text('AI 주문서'), newAccount ? findsNothing : findsOneWidget);
  }

  Future<void> captureScreen(WidgetTester tester, String name) async {
    const output = String.fromEnvironment('SUMMARY_CAPTURE_DIR');
    if (output.isEmpty) return;
    await tester.runAsync(() async {
      final boundary =
          _capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final sheet = await boundary.toImage(pixelRatio: 1);
      final bytes = await sheet.toByteData(format: ui.ImageByteFormat.png);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      sheet.dispose();
    });
  }

  Future<void> capture(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('order-ai-workspace')));
    await settle(t);
    expect(picks, 0);
    expect(find.byKey(const ValueKey('import-text')), findsOneWidget);
    expect(find.byKey(const ValueKey('import-workbook')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('import-photos')));
    await settle(t);
    expect(picks, 1);
    expect(find.text('sample.png'), findsOneWidget);
    await t.tap(find.text('추가 완료'));
    await settle(t);
    expect(calls, 0);
    await t.tap(find.text('분석 요청'));
    final next = data.session.current!.role == AppRole.retailer
        ? find.text('주문서 검토')
        : find.text('추가하기');
    for (var i = 0; i < 12 && next.evaluate().isEmpty; i++) {
      await settle(t);
    }
    expect(calls, 1);
    expect(next, findsOneWidget);
    await settle(t);
    noWrites();
  }

  void noWrites() {
    expect(data.workspace.records('drafts'), isEmpty);
    expect(data.workspace.records('requests'), isEmpty);
  }

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    services.dispose();
    await drainClose(t, data.store.close());
  }
}

Future<void> payment(WidgetTester t) async {
  final choice = find.widgetWithText(TdsChipItem, '직접 결제');
  await t.ensureVisible(choice);
  await t.tap(choice);
  await settle(t);
}

Future<void> confirmRequest(WidgetTester t) async {
  await tapButton(t, '요청 내용 확인');
  expect(find.text('요청을 보낼까요?'), findsOneWidget);
  await t.tap(find.text('확인').last);
  for (
    var i = 0;
    i < 10 && find.byType(RequestDetailPage).evaluate().isEmpty;
    i++
  ) {
    await settle(t);
  }
  expect(find.byType(RequestDetailPage), findsOneWidget);
}

void main() {
  setUpAll(() async {
    const output = String.fromEnvironment('SUMMARY_CAPTURE_DIR');
    if (output.isEmpty) return;
    final font = FontLoader('Paperlogy');
    for (final weight in ['4Regular', '5Medium', '6SemiBold', '7Bold']) {
      font.addFont(rootBundle.load('assets/fonts/Paperlogy-$weight.ttf'));
    }
    await font.load();
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // 각 위젯 테스트의 가상 시계 밖에서 공유 스키마를 미리 읽는다.
    await rootBundle.loadString(
      'supabase/functions/order-summary/contract/v1/result.schema.json',
    );
  });
  test('단가·금액은 0과 미확인을 구분하고 잘못된 숫자는 저장하지 않는다', () {
    expect(orderNote('기존 메모', '', ''), '기존 메모');
    expect(orderNote('', '0', ''), '주문서 참고 금액 · 단가 0원');
    expect(orderNote('', '', '3500'), '주문서 참고 금액 · 금액 3500원');
    for (final number in ['-1', '1.5', '1e3', '0xff', '1000000000001']) {
      expect(() => orderNote('', number, ''), throwsA(isA<AppFailure>()));
    }
    for (final number in ['', '0', '2.5', '2147483648']) {
      expect(
        () => orderInteger(number, '수량', quantity: true),
        throwsA(isA<AppFailure>()),
      );
    }
  });

  testWidgets('AI 텍스트는 전송 확인 이후에만 보내고 시장·도매처·소매처 수정을 같은 결과에 반영한다', (t) async {
    const text = '소매처 봄날\n디오트 3층 D09 드루와';
    final launch = Launch(expectedText: text);
    await launch.start(t);
    await t.tap(find.byKey(const ValueKey('order-ai-workspace')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('import-text')));
    await settle(t);
    await tapButton(t, '주문서에 첨부');
    expect(find.text('주문 내용을 입력해 주세요.'), findsWidgets);
    await enter(t, '주문 내용', text);
    await tapButton(t, '주문서에 첨부');
    expect(launch.picks, 0);
    expect(find.textContaining('붙여넣은 주문'), findsOneWidget);
    await t.tap(find.text('추가 완료'));
    await settle(t);
    expect(launch.calls, 0);
    expect(find.textContaining('OpenAI'), findsOneWidget);
    await t.tap(find.text('분석 요청'));
    for (int i = 0; i < 12 && find.text('주문서 검토').evaluate().isEmpty; i++) {
      await settle(t);
    }
    expect(launch.calls, 1);
    expect(find.text('주문서 검토'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('order-names-1')));
    await settle(t);
    await enter(t, '시장명', '청평화');
    await enter(t, '도매처명', '수정가게');
    await enter(t, '소매처명', '겨울상점');
    await enter(t, '주소 (층수·호수)', '3층 나15');
    await tapButton(t, '이 주문 확인');
    expect(find.textContaining('청평화 · 수정가게 · 겨울상점'), findsOneWidget);
    final history = launch.services.summaryHistory;
    final rows = history.results.values.first.first.rows;
    expect(rows.first['market'], '청평화');
    expect(rows.first['vendor'], '수정가게');
    expect(history.retailerFor(rows.first), '겨울상점');
    expect(rows[1]['vendor'], '합성 도매처');
    launch.noWrites();
    await launch.close(t);
  });

  testWidgets('앱 시작 → 캡처 → 주소 보완·옵션/수량/금액 수정 → 취소 후 확인한 한 행만 요청', (t) async {
    final launch = Launch();
    await launch.start(t);
    await launch.capture(t);
    expect(find.text('주문서 검토'), findsOneWidget);
    final first = find.byKey(const ValueKey('order-row-1'));
    expect(
      t.widget<Item>(find.byKey(const ValueKey('order-row-2'))).onTap,
      isNull,
    );
    await t.tap(first);
    await settle(t);
    expect(find.text('주소 확인 필요'), findsOneWidget);
    expect(find.text('파랑 / 작음'), findsOneWidget);
    await tapButton(t, '요청 내용 확인');
    expect(find.text('도매처 위치를 입력해 주세요.'), findsOneWidget);
    launch.noWrites();
    await enter(t, '상품명', '검토한 합성 상품');
    await enter(t, '옵션', '초록 / 중간');
    await enter(t, '요청 수량', '4');
    await enter(t, '금액 (원)', '12000');
    await enter(t, '위치', '가상 2층');
    await payment(t);
    await tapButton(t, '요청 내용 확인');
    expect(find.textContaining('검토한 합성 상품 · 초록 / 중간 · 4개'), findsOneWidget);
    launch.noWrites();
    await t.tap(find.text('취소').last);
    await settle(t);
    launch.noWrites();
    await confirmRequest(t);
    final record = launch.data.workspace.records('requests').single;
    expect(record.s('requestType'), 'product');
    expect(record.s('product'), '검토한 합성 상품');
    expect(record.s('option'), '초록 / 중간');
    expect(record.n('quantity'), 4);
    expect(record.s('wholesaler'), '합성 도매처');
    expect(record.s('location'), '합성 상가 가상 2층');
    expect(record.s('address'), launch.data.session.current!.s('address'));
    expect(record.s('note'), contains('단가 3000원 · 금액 12000원'));
    expect(record.s('note'), isNot(contains('sample.png')));
    expect(record.s('status'), 'pending');
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == '검토한 합성 상품'),
      findsOneWidget,
    );
    expect(find.text('초록 / 중간 · 4개'), findsOneWidget);
    expect(record.list('photos'), isEmpty);
    expect(launch.data.workspace.records('drafts'), isEmpty);
    await t.tap(find.byType(TdsTopNavigationBackButton).first);
    await settle(t);
    await t.tap(first);
    await settle(t);
    expect(find.byType(RequestDetailPage), findsOneWidget);
    expect(launch.data.workspace.records('requests'), hasLength(1));
    await t.pumpWidget(const SizedBox());
    final f = launch.data;
    await t.runAsync(() async {
      await f.accept(record.id);
      await shareResult(f, record.id, acquired: 4, backorder: 0);
      final delivery = await f.deliver(record.id, 4);
      await f.receive(delivery, 4);
    });
    final received = f.workspace.request(record.id)!;
    expect(received.received, 4);
    expect(received.s('option'), '초록 / 중간');
    expect(received.s('note'), contains('금액 12000원'));
    await launch.close(t);
  });

  testWidgets('구분·수량이 없는 행은 추정하지 않고 검토 화면을 닫아도 저장하지 않는다', (t) async {
    final launch = Launch();
    await launch.start(t);
    await launch.capture(t);
    await t.tap(find.byKey(const ValueKey('order-row-3')));
    await settle(t);
    final quantity = t.widget<Field>(
      find.byWidgetPredicate((w) => w is Field && w.label == '요청 수량'),
    );
    expect(quantity.controller.text, isEmpty);
    await tapButton(t, '요청 내용 확인');
    expect(find.text('원본에서 새 주문인지 확인해 주세요.'), findsOneWidget);
    await enter(t, '상품명', '취소할 합성 상품');
    await tapButton(t, '닫기');
    expect(find.text('주문서 검토'), findsOneWidget);
    launch.noWrites();
    await launch.close(t);
  });

  for (final label in [
    '대납 및 픽업',
    '픽업 및 반품',
    '입고 일정 변경',
    '추가 요청',
    '기존 요청 변경',
    '후속 요청 확인 필요',
    '재주문 확인 필요',
  ]) {
    testWidgets('$label 행은 새 주문을 열거나 저장하지 않는다', (t) async {
      final launch = Launch(operation: label);
      await launch.start(t);
      await launch.capture(t);
      final line = find.byKey(const ValueKey('order-row-2'));
      expect(find.textContaining(label), findsWidgets);
      expect(t.widget<Item>(line).onTap, isNull);
      launch.noWrites();
      await launch.close(t);
    });
  }

  testWidgets('기존 업무 탭 사입하기는 도매처 요청을 보내고 AI를 호출하지 않는다', (t) async {
    final launch = Launch();
    await launch.start(t);
    await t.tap(find.widgetWithText(TdsTextButton, '업무'));
    await settle(t);
    await t.tap(find.text('직접 사입 입력'));
    await settle(t);
    expect(find.byType(RequestEditor), findsOneWidget);
    await enter(t, '도매처 이름', '합성 수기 도매처');
    await enter(t, '위치', '가상 1층');
    await payment(t);
    await confirmRequest(t);
    final record = launch.data.workspace.records('requests').single;
    expect(record.s('requestType'), 'wholesaler');
    expect(record.s('wholesaler'), '합성 수기 도매처');
    expect(launch.calls, 0);
    expect(launch.picks, 0);
    await launch.close(t);
  });

  testWidgets('사입삼촌 홈에서 분석은 가능하고 소매업자 요청 기능은 노출하지 않는다', (t) async {
    final launch = Launch();
    await launch.start(t, uncle: true);
    expect(find.text('직접 입력'), findsNothing);
    await launch.capture(t);
    expect(find.byTooltip('돌아가기'), findsOneWidget);
    expect(find.text('사입 요청 검토'), findsNothing);
    expect(find.byType(RequestEditor), findsNothing);
    await launch.close(t);
  });

  testWidgets('홈에 주문서 영역이 바로 보이고 작업실은 사진 선택 없이 열린다', (t) async {
    final launch = Launch();
    await launch.start(t);
    expect(find.text('사진 · 텍스트 · 엑셀'), findsOneWidget);
    expect(find.text('주문서 사진 선택'), findsNothing);
    expect(find.text('주문서 가져오기'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('내 사입 현황')).dy,
      lessThan(t.getTopLeft(find.text('AI 주문서')).dy),
    );
    await launch.captureScreen(t, '11-home');
    await t.tap(find.byKey(const ValueKey('order-ai-workspace')));
    await settle(t);
    expect(find.text('주문서 가져오기'), findsOneWidget);
    expect(find.text('AI 분석 기록'), findsOneWidget);
    await launch.captureScreen(t, '12-workspace');
    expect(find.byKey(const ValueKey('summary-profile')), findsNothing);
    expect(launch.picks, 0);
    expect(launch.calls, 0);
    await launch.close(t);
  });

  testWidgets('업무 검색 아래 AI 주문서에서 요약을 거쳐 사진을 골라 검토한다', (t) async {
    final launch = Launch();
    await launch.start(t);
    await t.tap(find.widgetWithText(TdsTextButton, '업무'));
    await settle(t);
    expect(find.text('AI 주문서'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('도매처·사입삼촌 검색')).dy,
      lessThan(t.getTopLeft(find.text('AI 주문서')).dy),
    );
    expect(
      t.getTopLeft(find.text('AI 주문서')).dy,
      lessThan(t.getTopLeft(find.text('직접 사입 입력')).dy),
    );
    await launch.captureScreen(t, '13-work');
    await launch.capture(t);
    expect(find.text('주문서 검토'), findsOneWidget);
    await launch.close(t);
  });

  testWidgets('가입 전 역할 선택을 유지하고 내 정보는 기존 앱 탭만 사용한다', (t) async {
    final launch = Launch();
    await launch.start(t, newAccount: true);
    expect(find.text('역할 선택'), findsOneWidget);
    expect(find.text('AI 주문서'), findsNothing);
    await t.runAsync(() => launch.data.session.signIn(launch.data.retailer));
    await settle(t);
    await launch.capture(t);
    await t.tap(find.byType(TdsTopNavigationBackButton).first);
    await settle(t);
    expect(launch.services.summaryHistory.results, isNotEmpty);
    expect(find.byKey(const ValueKey('summary-profile')), findsNothing);
    await t.tap(find.byTooltip('돌아가기'));
    await settle(t);
    await t.tap(find.byType(TdsTopNavigationBackButton).first);
    await settle(t);
    await t.tap(find.widgetWithText(TdsTextButton, '내 정보').last);
    await settle(t);
    expect(find.byType(MyPage), findsOneWidget);
    expect(find.text('알림 설정'), findsOneWidget);
    expect(find.text('계정 연결 정보'), findsOneWidget);
    expect(find.text('회원 탈퇴'), findsOneWidget);
    await t.runAsync(() => launch.data.session.signIn(launch.data.uncle));
    await settle(t);
    expect(launch.services.summaryHistory.results, isEmpty);
    expect(find.text('AI 주문서'), findsOneWidget);
    await launch.close(t);
  });

  testWidgets('저장된 상품 요청 초안을 다시 열어도 상품·수량·수령지와 메모를 유지한다', (t) async {
    final launch = Launch();
    await launch.start(t);
    final f = launch.data;
    await t.runAsync(
      () => f.workspace.saveDraft('retry-item', {
        'requestType': 'product',
        'product': '합성 보관 상품',
        'option': '파랑 / 큼',
        'quantity': 8,
        'uncleId': f.uncle,
        'wholesalers': [
          {
            'wholesaler': '합성 도매처',
            'location': '가상 2층',
            'paymentMode': 'direct',
          },
        ],
        'address': '가상 수령지',
        'addressDetail': '상세 위치',
        'note': '주문서 참고 금액 · 금액 56000원',
      }),
    );
    await settle(t);
    final home = t.element(find.text('AI 주문서'));
    openPage<void>(home, const RequestEditor(draftId: 'retry-item'));
    await settle(t);
    expect(find.text('합성 보관 상품'), findsOneWidget);
    await confirmRequest(t);
    final request = f.workspace.request('retry-item')!;
    expect(request.quantity, 8);
    expect(request.s('option'), '파랑 / 큼');
    expect(request.s('address'), '가상 수령지');
    expect(request.s('note'), '주문서 참고 금액 · 금액 56000원');
    expect(f.workspace.records('drafts'), isEmpty);
    await launch.close(t);
  });
}
