import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agent_uncle/features/order_summary/order_candidate.dart';
import 'package:agent_uncle/features/order_summary/summary_app.dart';
import 'package:agent_uncle/features/order_summary/summary_batch.dart';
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

class GroupService implements SummaryTransport {
  final sent = <List<OrderFile>>[];
  final responses = <Completer<Object?>>[];
  int cancellations = 0;
  @override
  Future<Object?> extract(List<OrderFile> files) {
    sent.add(files);
    final response = Completer<Object?>();
    responses.add(response);
    return response.future;
  }

  void complete({bool repeat = false, bool empty = false, bool many = false}) {
    final files = sent.last;
    int room(OrderFile file, int index) =>
        300 + (int.parse(file.id.split('-').last) - 1) * 10 + index;
    responses.last.complete({
      'version': contractVersion,
      'sources': [
        for (final file in files)
          {
            'id': file.id,
            'notes': [if (empty) '도매처 없음'],
          },
      ],
      'rows': [
        if (!empty)
          for (final file in files)
            for (var i = 0; i < (many ? (file == files.first ? 9 : 8) : 1); i++)
              {
                'source_id': file.id,
                'location': '${i + 1}행',
                'market': i < 4 ? '누존' : '디오트',
                'vendor': const [
                  '드루와',
                  '온유',
                  '하루',
                  '블루밍',
                  '초록별',
                  '한결',
                  '산들',
                  '해솔',
                  '로이',
                ][i],
                'address': repeat ? '지하 1층 306' : '지하 1층 ${room(file, i)}',
                'review': [],
              },
      ],
    });
  }

  @override
  void cancel() => cancellations++;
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
    await OrderSummary.parse(fixture(), ['b1-1']);
  });
  Future<void> start(
    WidgetTester t,
    SummaryTransport service,
    Future<List<XFile>> Function() pick, {
    SummaryHistory? history,
    ValueChanged<List<OrderSummary>>? review,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: OrderSummaryApp(
          transport: service,
          picker: (_, _, _) => pick(),
          history: history,
          onReview: review,
        ),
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
    await t.pumpAndSettle();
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
      {'address': null},
      {'vendor': 1},
      {'source_id': 'foreign'},
      {'location': ''},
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
              'notes': ['판독 가능한 도매처 없음'],
            },
          ],
        ['b1-1'],
      ),
      isA<OrderSummary>(),
    );
  });
  test('결과가 뒤섞여도 선택한 파일 순서로 복원하고 같은 파일의 내부 순서는 유지한다', () async {
    final doc = fixture();
    (doc['sources'] as List).add({'id': 'b1-2', 'notes': []});
    doc['rows'][0]['source_id'] = 'b1-2';
    final parsed = await OrderSummary.parse(doc, ['b1-1', 'b1-2']);
    expect(parsed.rows.map((row) => row['location']), [
      '가상 시트!A3:J3',
      '가상 시트!A4:J4',
      '가상 시트!A2:J2',
    ]);
  });

  testWidgets('빈 상태, 단일 파일, 분석 중, 도매처와 원본 근거를 실제 앱에서 확인한다', (t) async {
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
    await t.pumpAndSettle();
    expect(find.text('잠시만 기다려주세요'), findsOneWidget);
    expect(service.submitted!.single.bytes, png);
    expect(service.submitted!.single.id, 'b1-1');
    await capture(t, '05-loading');
    service.response.complete(fixture());
    // AssetBundle resolves the bundled schema using the engine's I/O thread.
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pumpAndSettle();
    expect(
      find.text('합성 도매처 · 가상 위치 가 (3)'),
      findsOneWidget,
      reason: t
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data)
          .join(' / '),
    );
    await capture(t, '06-results');
    await t.tap(find.text('합성 도매처 · 가상 위치 가 (3)'));
    await t.pumpAndSettle();
    expect(find.textContaining('합성 주문.png · 가상 시트!A2:J2'), findsOneWidget);
    expect(find.textContaining('주소의 마지막 글자 확인 필요'), findsOneWidget);
    for (final label in ['품명', '상품명', '색상', '사이즈', '수량', '단가', '금액', '구분']) {
      expect(find.textContaining(label), findsNothing);
    }
    await capture(t, '07-review');
    expect(t.takeException(), isNull);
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
    await t.pumpAndSettle();
    await t.tap(find.text('취소'));
    await t.pumpAndSettle();
    service.response.complete(fixture());
    await t.pumpAndSettle();
    expect(find.text('합성 도매처 · 가상 위치 가 (3)'), findsNothing);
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
    expect(find.text('합성 도매처 · 가상 위치 가 (3)'), findsNothing);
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
    expect(find.text('합성 도매처 · 가상 위치 가 (3)'), findsNothing);
  });

  Future<void> selectAndSubmit(WidgetTester t, {bool together = false}) async {
    await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
    await t.pumpAndSettle();
    await t.tap(find.text('사진 보관함'));
    await t.pumpAndSettle();
    if (together) {
      await t.tap(find.text('이어지는 자료라 한 번에 분석'));
      await t.pumpAndSettle();
    }
    await t.tap(find.text('추가 완료'));
    await t.pumpAndSettle();
  }

  test('20개까지 순서와 첨부 개수를 지키고 최대 4개 묶음으로 제한한다', () async {
    for (var n = 1; n <= maxFiles; n++) {
      final service = GroupService();
      final files = [
        for (var i = 0; i < n; i++)
          OrderFile('b1-${i + 1}', '$i.png', 'image/png', png),
      ];
      final batch = SummaryBatch(service, files, together: false);
      while (batch.pending) {
        final work = batch.next();
        service.complete();
        await work;
        expect(batch.error, isNull);
      }
      expect(batch.completed, n);
      expect(service.sent.length, lessThanOrEqualTo(4));
      expect(service.sent.expand((files) => files), orderedEquals(files));
    }
  });

  testWidgets('사진 12장과 도매처 100건 중 25건부터 먼저 열고 편집 중인 목록에 순서대로 붙인다', (t) async {
    final service = GroupService();
    final history = SummaryHistory();
    final opened = <List<OrderSummary>>[];
    await start(
      t,
      service,
      () async => [for (var i = 1; i <= 12; i++) sample('캡처$i.png')],
      history: history,
      review: opened.add,
    );
    await selectAndSubmit(t);
    expect(service.sent.single.map((f) => f.id), ['b1-1', 'b1-2', 'b1-3']);
    service.complete(many: true);
    await t.pumpAndSettle();
    expect(service.sent.length, 2);
    expect(find.textContaining('사진 3/12장 완료 · 도매처 25건'), findsOneWidget);
    expect(find.text('드루와 · 지하 1층 300 (1)'), findsOneWidget);
    expect(opened, isEmpty);
    await capture(t, '08-early-review');
    await t.tap(find.text('완료된 주문 먼저 검토'));
    await t.pumpAndSettle();
    final early = history.candidates(opened.single);
    expect(early.length, 25);
    early.first.pickup['wholesaler'] = '고친 이름';
    for (var i = 2; i <= 4; i++) {
      service.complete(many: true);
      await t.pumpAndSettle();
      expect(history.candidates(opened.single).length, i * 25);
    }
    final all = history.candidates(opened.single);
    expect(all.first, same(early.first));
    expect(all.first.pickup['wholesaler'], '고친 이름');
    expect(all.last.source, '캡처12.png');
    expect(history.results.values.single, opened.single);
    expect(history.progressLabel, isNull);
    expect(service.sent.length, 4);
    expect(find.textContaining('사진 12/12장 완료 · 도매처 100건'), findsOneWidget);
    expect(find.text('남은 분석 중단'), findsNothing);
    expect(find.text('완료된 주문 먼저 검토'), findsNothing);
    await capture(t, '09-all-ready');
    expect(t.takeException(), isNull);
  });

  testWidgets('이어지는 대화는 한 요청으로만 보내고 정상 완료 후 검토를 연다', (t) async {
    final service = GroupService();
    final opened = <List<OrderSummary>>[];
    await start(
      t,
      service,
      () async => [sample('1.png'), sample('2.png')],
      review: opened.add,
    );
    await selectAndSubmit(t, together: true);
    expect(service.sent.single.length, 2);
    service.complete();
    await t.pumpAndSettle();
    expect(opened.single.single.rows.length, 2);
    expect(service.sent.length, 1);
  });

  testWidgets('실패한 묶음부터 다시 보내고 중복 도매처를 지우거나 조용히 합치지 않는다', (t) async {
    final service = GroupService();
    final history = SummaryHistory();
    await start(
      t,
      service,
      () async => [sample('1.png'), sample('2.png')],
      history: history,
    );
    await selectAndSubmit(t);
    service.complete(repeat: true);
    await t.pumpAndSettle();
    service.responses.last.completeError(
      const SummaryFailure('연결 실패', source: 'b1-2'),
    );
    await t.pumpAndSettle();
    expect(service.sent.length, 2);
    expect(find.text('연결 실패'), findsOneWidget);
    expect(find.text('2.png'), findsOneWidget);
    expect(history.results.values.single.single.rows.length, 1);
    await capture(t, '10-retry');
    await t.tap(find.text('다시 시도'));
    await t.tap(find.text('다시 시도'));
    await t.pumpAndSettle();
    expect(service.sent.map((files) => files.single.id), [
      'b1-1',
      'b1-2',
      'b1-2',
    ]);
    service.complete(repeat: true);
    await t.pumpAndSettle();
    final rows = history.results.values.single.expand((s) => s.rows).toList();
    expect(rows, hasLength(2));
    for (final row in rows) {
      expect((row['review'] as List).single['field'], 'overlap');
    }
    expect(find.text('드루와 · 지하 1층 306 (2)'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('빈 원본은 진행률에만 반영하고 남은 분석 중단 후 늦은 응답을 무시한다', (t) async {
    final service = GroupService();
    final history = SummaryHistory();
    await start(
      t,
      service,
      () async => [sample('1.png'), sample('2.png')],
      history: history,
      review: (_) => fail('열지 않음'),
    );
    await selectAndSubmit(t);
    service.complete(empty: true);
    await t.pumpAndSettle();
    expect(find.textContaining('사진 1/2장 완료 · 도매처 0건'), findsOneWidget);
    expect(find.text('완료된 주문 먼저 검토'), findsNothing);
    await t.tap(find.text('남은 분석 중단'));
    await t.pumpAndSettle();
    expect(service.cancellations, 1);
    service.complete();
    await t.pumpAndSettle();
    expect(history.results.values.single.single.rows, isEmpty);
    expect(find.textContaining('1.png · 도매처 없음'), findsOneWidget);
    expect(history.progressLabel, isNull);
    expect(find.text('추가하기'), findsOneWidget);
  });
}
