import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/entry.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/main.dart' as app;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:agent_uncle/core/ui/app_ui.dart';

import 'app_flow_test.dart' show drainClose, enter, settle, tapButton;
import 'workspace_test.dart' show Fixture;

class Launch {
  Launch({this.secondFile});
  final Completer<void>? secondFile;
  final data = Fixture();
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
        return [
          XFile.fromData(bytes, name: 'sample.png', path: 'sample.png'),
          if (secondFile != null)
            XFile.fromData(bytes, name: 'second.png', path: 'second.png'),
        ];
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
          final sourceId = 'b1-$calls';
          expect(file, {
            'id': sourceId,
            'mime': 'image/png',
            'data': base64Encode(bytes),
          });
          final result =
              jsonDecode(
                    File(
                      'test/fixtures/order_summary_response.json',
                    ).readAsStringSync(),
                  )
                  as Json;
          if (calls == 2) await secondFile!.future;
          final rows = (result['rows'] as List).cast<Json>();
          result['sources'][0]['id'] = sourceId;
          for (final row in rows) {
            row['source_id'] = sourceId;
          }
          rows.first.addAll({
            'address': null,
            'review': [
              {'field': 'address', 'reason': '원본에 위치가 없음'},
            ],
          });
          return http.Response.bytes(utf8.encode(jsonEncode(result)), 200);
        }),
      ),
    );
    await t.pumpWidget(app.LocalBootstrap(initialize: () async => services));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(find.text('AI 주문서'), newAccount ? findsNothing : findsOneWidget);
  }

  Future<void> capture(WidgetTester t) async {
    await t.tap(find.text('AI 주문서'));
    await settle(t);
    await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
    await settle(t);
    await t.tap(find.text('사진 보관함'));
    await settle(t);
    expect(picks, 1);
    await t.tap(find.text('추가 완료'));
    await settle(t);
    expect(calls, 0);
    await t.tap(find.text('분석 요청'));
    final next = secondFile != null
        ? find.text('완료된 주문 먼저 검토')
        : data.session.current!.role == AppRole.retailer
        ? find.text('주문서 검토')
        : find.text('추가하기');
    for (var i = 0; i < 12 && next.evaluate().isEmpty; i++) {
      await settle(t);
    }
    expect(calls, secondFile == null ? 1 : 2);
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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // 각 위젯 테스트의 가상 시계 밖에서 공유 스키마를 미리 읽는다.
    await rootBundle.loadString(
      'supabase/functions/order-summary/contract/v2/result.schema.json',
    );
  });
  testWidgets('AI 결과는 시장·도매처·위치만 보완하고 최종 확인한 한 행만 요청한다', (t) async {
    final launch = Launch();
    await launch.start(t);
    await launch.capture(t);
    final first = find.byKey(const ValueKey('order-row-1'));
    expect(t.widget<Item>(first).title, '1. 합성 도매처');
    await t.tap(first);
    await settle(t);
    expect(find.text('주소 확인 필요 · 원본에 위치가 없음'), findsOneWidget);
    expect(
      t.widgetList<Field>(find.byType(Field)).map((field) => field.label),
      ['시장', '도매처 이름', '위치'],
    );
    expect(find.text('거래 구분 확인'), findsNothing);
    await tapButton(t, '요청 내용 확인');
    expect(find.text('도매처 위치를 입력해 주세요.'), findsOneWidget);
    launch.noWrites();
    await enter(t, '시장', '누존');
    await enter(t, '도매처 이름', '드루와');
    await enter(t, '위치', '지하1층 306');
    await payment(t);
    await tapButton(t, '요청 내용 확인');
    expect(find.textContaining('드루와 · 누존 지하1층 306'), findsOneWidget);
    launch.noWrites();
    await t.tap(find.text('취소').last);
    await settle(t);
    launch.noWrites();
    await confirmRequest(t);
    final record = launch.data.workspace.records('requests').single;
    expect(isWholesalerOnlyRequest(record.data), isTrue);
    expect(record.s('wholesaler'), '드루와');
    expect(record.s('location'), '누존 지하1층 306');
    expect(record.s('address'), launch.data.session.current!.s('address'));
    expect(record.s('note'), launch.data.session.current!.s('deliveryNote'));
    expect(record.s('status'), 'pending');
    expect(record.list('photos'), isEmpty);
    expect(launch.data.workspace.records('drafts'), isEmpty);
    await t.tap(find.byType(TdsTopNavigationBackButton).first);
    await settle(t);
    expect(t.widget<Item>(first).title, '1. 드루와 · 요청 완료');
    await t.tap(first);
    await settle(t);
    expect(find.byType(RequestDetailPage), findsOneWidget);
    expect(launch.data.workspace.records('requests'), hasLength(1));
    await launch.close(t);
  });

  testWidgets('먼저 검토하는 도중 겹치는 행이 오면 수정은 유지하고 재확인 후 전송한다', (t) async {
    final secondFile = Completer<void>();
    final launch = Launch(secondFile: secondFile);
    await launch.start(t);
    await launch.capture(t);
    final history = launch.services.summaryHistory;
    final batch = history.results.values.single;
    final row = history.candidates(batch)[1];
    await t.tap(find.text('완료된 주문 먼저 검토'));
    await settle(t);
    expect(find.textContaining('사진 1/2장 완료'), findsOneWidget);
    final second = find.byKey(const ValueKey('order-row-2'));
    await t.tap(second);
    await settle(t);
    await enter(t, '도매처 이름', '드루와');
    await enter(t, '위치', '지하1층 306');
    await payment(t);
    await tapButton(t, '요청 내용 확인');
    expect(find.text('요청을 보낼까요?'), findsOneWidget);
    secondFile.complete();
    await settle(t);
    expect(history.candidates(batch)[1], same(row));
    expect(row.row['vendor'], '합성 도매처');
    expect(history.candidates(batch)[4].id, isNot(row.id));
    await t.tap(find.text('확인').last);
    await settle(t);
    expect(find.textContaining('확인 중에 겹치는 도매처'), findsOneWidget);
    expect(find.text('드루와'), findsOneWidget);
    await tapButton(t, '닫기');
    expect(find.textContaining('사진 1/2장 완료'), findsNothing);
    expect(t.widget<Item>(second).title, '2. 드루와');
    final fifth = t.widget<Item>(find.byKey(const ValueKey('order-row-5')));
    expect(fifth.title, '5. 합성 도매처');
    expect(fifth.subtitle, contains('중복 확인 필요'));
    launch.noWrites();
    await t.tap(second);
    await settle(t);
    expect(find.text('드루와'), findsOneWidget);
    await confirmRequest(t);
    final record = launch.data.workspace.records('requests').single;
    expect(record.s('location'), '합성 상가 지하1층 306');
    expect(record.id, row.id);
    await launch.close(t);
  });

  testWidgets('기존 업무 탭 사입하기는 도매처 요청을 보내고 AI를 호출하지 않는다', (t) async {
    final launch = Launch();
    await launch.start(t);
    await t.tap(find.widgetWithText(TdsTextButton, '업무'));
    await settle(t);
    await t.tap(find.widgetWithText(TdsButton, '사입하기'));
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
    expect(find.text('돌아가기'), findsOneWidget);
    expect(find.text('사입 요청 검토'), findsNothing);
    expect(find.byType(RequestEditor), findsNothing);
    await launch.close(t);
  });

  testWidgets('가입 전에는 역할 선택을 유지하고 AI 화면에서 원래 내 정보 탭으로 돌아간다', (t) async {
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
    await t.tap(find.widgetWithText(TdsTextButton, '내 정보').first);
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
