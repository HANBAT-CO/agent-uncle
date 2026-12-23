import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agent_uncle/features/order_summary/order_candidate.dart';
import 'package:agent_uncle/features/order_summary/summary_app.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class ControlledService implements SummaryTransport {
  final response = Completer<Object?>();
  List<OrderFile>? submitted;
  int cancellations = 0;
  @override
  Future<Object?> extract(List<OrderFile> files) {
    submitted = files;
    return response.future;
  }

  @override
  void cancel() {
    cancellations++;
  }
}

final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j5xkAAAAASUVORK5CYII=',
);
XFile sample(String name) => XFile.fromData(png, name: name, path: name);
Json fixture() =>
    jsonDecode(
          File('test/fixtures/order_summary_response.json').readAsStringSync(),
        )
        as Json;
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final captureKey = GlobalKey();
  setUpAll(() async {
    final fonts = FontLoader('Paperlogy');
    for (final weight in ['4Regular', '6SemiBold']) {
      fonts.addFont(rootBundle.load('assets/fonts/Paperlogy-$weight.ttf'));
    }
    await fonts.load();
    await rootBundle.loadString(
      'supabase/functions/order-summary/contract/v1/result.schema.json',
    );
  });
  Future<void> start(
    WidgetTester t,
    SummaryTransport service,
    Future<List<XFile>> Function() pick,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: OrderSummaryApp(transport: service, picker: (_, _, _) => pick()),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> capture(WidgetTester t, String name) async {
    const output = String.fromEnvironment('SUMMARY_CAPTURE_DIR');
    if (output.isEmpty) return;
    final context = t.element(find.byType(Scaffold).first);
    await t.runAsync(() async {
      for (final path in [
        'assets/images/summary_loading.png',
        'assets/images/summary_brand.png',
      ]) {
        await precacheImage(AssetImage(path), context);
      }
    });
    await t.pump(const Duration(milliseconds: 320));
    await t.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final frame = await boundary.toImage(pixelRatio: 1);
      final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      frame.dispose();
    });
  }

  test('스키마와 업무 규칙은 행을 보존하고 잘못된 결과를 거부한다', () async {
    final good = await OrderSummary.parse(fixture(), ['b1-1']);
    expect(good.rows.length, 3);
    for (final change in [
      {'extra': true},
      {'quantity': '2'},
      {'quantity': -1},
      {'source_id': 'foreign'},
      {'product': null},
    ]) {
      final doc = fixture();
      (doc['rows'][0] as Map).addAll(change);
      await expectLater(
        OrderSummary.parse(doc, ['b1-1']),
        throwsA(isA<SummaryFailure>()),
      );
    }
    final empty = fixture()..['rows'] = [];
    await expectLater(
      OrderSummary.parse(empty, ['b1-1']),
      throwsA(isA<SummaryFailure>()),
    );
    expect(
      await OrderSummary.parse(
        empty
          ..['sources'] = [
            {
              'id': 'b1-1',
              'notes': ['판독 가능한 품목 없음'],
            },
          ],
        ['b1-1'],
      ),
      isA<OrderSummary>(),
    );
  });
  testWidgets('빈 상태, 단일 파일, 분석 중, 도매처와 품목 상세를 실제 앱에서 확인한다', (t) async {
    final service = ControlledService();
    await start(t, service, () async => [sample('합성 주문.png')]);
    final choose = find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부');
    expect(choose, findsOneWidget);
    expect(
      t.getSize(find.byKey(const ValueKey('order-upload-outline'))),
      const Size(200, 200),
    );
    await capture(t, '01-empty');
    await t.tap(choose);
    await t.pumpAndSettle();
    await t.tap(find.text('사진 보관함'));
    await t.pumpAndSettle();
    expect(find.text('합성 주문.png'), findsOneWidget);
    await capture(t, '02-single');
    await t.tap(find.text('추가 완료'));
    await t.pump();
    expect(find.text('잠시만 기다려주세요'), findsOneWidget);
    final spinner = find.byKey(const ValueKey('order-analysis-spinner'));
    expect(t.widget<CircularProgressIndicator>(spinner).value, isNull);
    final title = t.getRect(find.text('잠시만 기다려주세요'));
    final subtitle = t.getRect(find.textContaining('최대 2분 10초 소요'));
    expect(subtitle.top - title.bottom, greaterThanOrEqualTo(14));
    expect(service.submitted!.single.bytes, png);
    expect(service.submitted!.single.id, 'b1-1');
    await capture(t, '05-loading');
    final response = fixture();
    final rows = (response['rows'] as List).cast<Map>();
    rows[1]['vendor'] = '동일 호실의 다른 표기';
    rows[0]['review'] = [
      ...rows[0]['review'] as List,
      {'field': 'source', 'reason': '소매처: 가상갤러리'},
      {'field': 'source', 'reason': '합성 테스트용 송금 화면이 잘린 긴 진단 문구'},
      {'field': 'overlap', 'reason': '합성 테스트용 서로 겹치는 대화 진단 문구'},
    ];
    service.response.complete(response);
    // AssetBundle resolves the bundled schema using the engine's I/O thread.
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pumpAndSettle();
    expect(
      find.text('가상 위치 가 (3)'),
      findsOneWidget,
      reason: t
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data)
          .join(' / '),
    );
    await capture(t, '06-results');
    await t.tap(find.text('가상 위치 가 (3)'));
    await t.pumpAndSettle();
    expect(find.text('미입력'), findsNWidgets(3));
    expect(find.text('0원'), findsNothing);
    await capture(t, '07-expanded');
    await t.tap(find.byKey(const ValueKey('summary-evidence-1')).first);
    await t.pumpAndSettle();
    expect(find.text('합성 상가 · 가상 위치 가 · 합성 도매처'), findsOneWidget);
    expect(find.textContaining('시험용 물품'), findsNothing);
    expect(find.textContaining('가상 시트'), findsOneWidget);
    expect(find.text('겹치는 캡처 확인'), findsOneWidget);
    expect(find.textContaining('소매처: 가상갤러리'), findsOneWidget);
    expect(find.textContaining('긴 진단 문구'), findsNothing);
    expect(find.textContaining('대화 진단 문구'), findsNothing);
    await capture(t, '07-review');
    await t.tapAt(const Offset(10, 110));
    await t.pumpAndSettle();
    await t.tap(find.byType(TextField).first);
    await t.pumpAndSettle();
    await t.tap(find.text('+100만'));
    await t.pumpAndSettle();
    await capture(t, '08-price-focused');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('1,000,000원'), findsOneWidget);
    await t.ensureVisible(find.text('정산 내역서 발급'));
    await t.tap(find.text('정산 내역서 발급'));
    await t.pumpAndSettle();
    expect(find.text('총 금액: 1,000,000원'), findsOneWidget);
    await capture(t, '09-statement');
    await t.tap(find.text('정산 내역 상세 확인하기'));
    await t.pumpAndSettle();
    await capture(t, '10-statement-detail');
    expect(t.takeException(), isNull);
  });
  testWidgets('실제 발급 진입에서 같은 소매처 8건을 묶고 다른 업체와 미확인을 섞지 않는다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 1350);
    addTearDown(t.view.reset);
    final now = DateTime.now();
    final day = DateUtils.dateOnly(now);
    final history = SummaryHistory();
    final response = fixture();
    final template = (response['rows'] as List).first as Json;
    response['rows'] = <Json>[
      for (var i = 0; i < 10; i++)
        {
          ...template,
          'vendor': '합성 도매 $i',
          'review': [
            ...template['review'] as List,
            if (i < 9)
              {
                'field': 'source',
                'reason': i < 8 ? '소매처: 모래별_코튼' : '소매처: 은빛실 A&B',
              }
            else
              {'field': 'source', 'reason': '소매처 원본 근거 확인 필요'},
          ],
        },
    ];
    final parsed = (await t.runAsync(
      () => OrderSummary.parse(response, ['b1-1']),
    ))!;
    history.record(day, parsed, now);
    for (final (i, row) in parsed.rows.indexed) {
      history.setSettlementAmount(row, i < 8 ? 1000 : (i == 8 ? 2300 : 4700));
    }
    await t.pumpWidget(
      OrderSummaryApp(
        history: history,
        transport: ControlledService(),
        autoOpen: false,
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('정산 내역서 발급'));
    await t.tap(find.text('정산 내역서 발급'));
    await t.pumpAndSettle();
    expect(find.text('모래별_코튼'), findsOneWidget);
    expect(find.text('은빛실 A&B'), findsOneWidget);
    expect(find.text('소매처 미확인'), findsOneWidget);
    expect(find.text('8,000원'), findsOneWidget);
    expect(find.text('총 금액: 15,000원'), findsOneWidget);
    await t.tap(find.text('정산 내역 상세 확인하기'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('검색'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '은빛실');
    await t.pumpAndSettle();
    expect(find.text('합성 도매 8'), findsOneWidget);
    expect(find.text('합성 도매 9'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('첨부 11개와 누적 9+2는 전송 없이 거절하고 9+1은 모두 유지한다', (t) async {
    final service = ControlledService();
    final sizes = [11, 9, 2, 1];
    await start(t, service, () async {
      final n = sizes.removeAt(0);
      return [for (var i = 0; i < n; i++) sample('합성-$n-$i.png')];
    });
    await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
    await t.pumpAndSettle();
    for (final n in [11, 9, 2, 1]) {
      if (n != 11) {
        await t.tap(
          n == 9
              ? find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부')
              : find.text('파일 더 추가하기'),
        );
        await t.pumpAndSettle();
      }
      await t.tap(find.text('사진 보관함'));
      await t.pumpAndSettle();
      expect(
        find.textContaining('한 번에 10개까지'),
        n == 11 || n == 2 ? findsOneWidget : findsNothing,
      );
      expect(service.submitted, isNull);
    }
    await t.tap(find.text('추가 완료'));
    await t.pump();
    expect(service.submitted!.map((f) => f.name), [
      for (var i = 0; i < 9; i++) '합성-9-$i.png',
      '합성-1-0.png',
    ]);
    await t.tap(find.widgetWithText(TextButton, '취소'));
    await t.pumpAndSettle();
    service.response.complete(fixture());
    await t.pumpAndSettle();
  });

  testWidgets('혼합 첨부 오류와 삭제, 다중 첨부 스크롤을 처리한다', (t) async {
    var count = 0;
    await start(
      t,
      ControlledService(),
      () async => count++ == 0
          ? [sample('합성 손상.xlsx'), sample('합성 정상.png')]
          : [for (var i = 0; i < 5; i++) sample('합성 추가$i.png')],
    );
    await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
    await t.pumpAndSettle();
    await t.tap(find.text('사진 보관함'));
    await t.pumpAndSettle();
    expect(find.textContaining('(업로드 실패)'), findsOneWidget);
    await capture(t, '03-error');
    await t.tap(find.byKey(const ValueKey('remove-b1-1')));
    await t.pumpAndSettle();
    await t.tap(find.text('파일 더 추가하기'));
    await t.pumpAndSettle();
    await t.tap(find.text('사진 보관함'));
    await t.pumpAndSettle();
    await capture(t, '04-multiple');
    await t.drag(find.text('합성 정상.png'), const Offset(0, -225));
    await t.pumpAndSettle();
    expect(find.text('파일 더 추가하기').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('취소한 작업이 늦게 완료되어도 결과를 노출하지 않는다', (t) async {
    final service = ControlledService();
    await start(t, service, () async => [sample('합성.png')]);
    await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
    await t.pumpAndSettle();
    await t.tap(find.text('사진 보관함'));
    await t.pumpAndSettle();
    await t.tap(find.text('추가 완료'));
    await t.pump();
    final cancel = find.widgetWithText(TextButton, '취소');
    expect(
      t.widget<TextButton>(cancel).style?.side?.resolve({}),
      isA<BorderSide>(),
    );
    await t.tap(cancel);
    await t.pumpAndSettle();
    service.response.complete(fixture());
    await t.pumpAndSettle();
    expect(find.text('가상 위치 가 (3)'), findsNothing);
    expect(service.cancellations, greaterThan(0));
  });
  testWidgets('미연결 앱은 입력을 보존하고 실제 오류를 표시한다', (t) async {
    await start(
      t,
      ProjectSummaryTransport(
        project: Uri.https('project.invalid'),
        publishableKey: 'test',
        accessToken: () async => null,
      ),
      () async => [sample('합성.png')],
    );
    await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
    await t.pumpAndSettle();
    await t.tap(find.text('사진 보관함'));
    await t.pumpAndSettle();
    await t.tap(find.text('추가 완료'));
    await t.pumpAndSettle();
    await t.tap(find.text('분석 요청'));
    await t.pumpAndSettle();
    expect(find.textContaining('파일은 전송되지 않았어요'), findsOneWidget);
    expect(find.text('합성.png'), findsOneWidget);
    expect(find.text('가상 위치 가 (3)'), findsNothing);
  });
  testWidgets('서버 제한 시간(120초)까지 기다린 뒤 요청을 닫고 첨부를 보존하며 늦은 결과를 무시한다', (t) async {
    final service = ControlledService();
    await start(t, service, () async => [sample('합성.png')]);
    await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
    await t.pumpAndSettle();
    await t.tap(find.text('사진 보관함'));
    await t.pumpAndSettle();
    await t.tap(find.text('추가 완료'));
    await t.pump(const Duration(seconds: 121));
    expect(find.textContaining('응답하지 않았어요'), findsNothing);
    expect(service.cancellations, 0);
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    expect(find.textContaining('2분 넘게 응답하지 않았어요'), findsOneWidget);
    expect(find.text('합성.png'), findsOneWidget);
    expect(service.cancellations, greaterThan(0));
    service.response.complete(fixture());
    await t.pumpAndSettle();
    expect(find.text('가상 위치 가 (3)'), findsNothing);
  });
}
