import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agent_uncle/core/theme/app_theme.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;

import 'package:agent_uncle/features/order_summary/order_candidate.dart';
import 'package:agent_uncle/features/order_summary/summary_app.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/local/presentation/common.dart' show Field;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

const _output = String.fromEnvironment('SUMMARY_CAPTURE_DIR');
const _capture = ValueKey('server-review-capture');

Future<void> _shot(WidgetTester tester, String name) async {
  if (_output.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_capture),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '$_output/server-$name.png',
      ).writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

class _NeverSend implements SummaryTransport {
  @override
  Future<Object?> extract(List<OrderFile> files) async =>
      fail('검토나 수정 중에는 추가 분석을 요청하지 않는다.');
  @override
  void cancel() {}
}

Future<(SummaryHistory, List<OrderCandidate>)> _fixture(WidgetTester t) async {
  final input =
      jsonDecode(
            File(
              'test/fixtures/order_summary_response.json',
            ).readAsStringSync(),
          )
          as Json;
  final rows = (input['rows'] as List).cast<Json>();
  for (final (index, row) in rows.indexed) {
    row['market'] = '디오트';
    row['address'] = ['3층 A01', '지하1층 H07', '3층 1-10'][index];
    row['vendor'] = ['드루와', '모리', '봄날'][index];
    (row['review'] as List).add({'field': 'source', 'reason': '소매처: 별빛'});
  }
  final summary = (await t.runAsync(
    () => OrderSummary.parse(input, ['b1-1']),
  ))!;
  final now = DateTime.now();
  final history = SummaryHistory()
    ..record(DateTime(now.year, now.month, now.day), summary, now);
  final items = history.candidates([summary]);
  history.setSettlementAmount(items[2].row, 10000);
  return (history, items);
}

Future<void> _start(
  WidgetTester t,
  SummaryHistory history, {
  double width = 360,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 780);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    RepaintBoundary(
      key: _capture,
      child: TdsTheme(
        data: const AppThemeData(),
        child: OrderSummaryApp(
          transport: _NeverSend(),
          history: history,
          autoOpen: false,
          onClose: () {},
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _enter(WidgetTester t, String name, String value) async {
  final field = find.byKey(ValueKey('summary-$name'));
  await t.ensureVisible(field);
  await t.pumpAndSettle();
  await t.enterText(
    find.descendant(of: field, matching: find.byType(EditableText)),
    value,
  );
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_output.isNotEmpty) {
      for (final family
          in jsonDecode(await rootBundle.loadString('FontManifest.json'))
              as List) {
        final loader = FontLoader(family['family']);
        for (final file in family['fonts']) {
          loader.addFont(rootBundle.load(file['asset']));
        }
        await loader.load();
      }
    }
    await rootBundle.loadString(
      'supabase/functions/order-summary/contract/v1/result.schema.json',
    );
  });

  testWidgets('주소별 목록이 상단에 보이고, 일괄 확인에서 호수 후보와 선택 해제한 행은 제외', (t) async {
    final (history, items) = await _fixture(t);
    await _start(t, history);
    expect(t.getTopLeft(find.text('3층 A01 (1)')).dy, lessThan(300));
    await _shot(t, '01-results');
    expect(find.text('확인 필요 1건'), findsOneWidget);
    await _tap(t, find.text('일괄 확인 2건'));
    await _shot(t, '02-bulk');
    expect(find.byType(TdsCheckbox), findsNWidgets(2));
    expect(find.textContaining('봄날'), findsNothing);
    expect(items.any((x) => x.confirmed), isFalse);
    await _tap(t, find.byType(TdsCheckbox).last);
    await _tap(t, find.text('선택한 1건 확인'));
    expect(items.map((x) => x.confirmed), [true, false, false]);
    expect(items.first.sent, isFalse);
    expect(find.text('확인한 1건 복사'), findsOneWidget);
    expect(find.text('일괄 확인 1건'), findsOneWidget);
    expect(find.text('확인 필요 1건'), findsOneWidget);
  });

  testWidgets('직접 지운 소매처명에 로그인 이름이 다시 붙지 않는다', (t) async {
    final (history, items) = await _fixture(t);
    final item = items.first;
    expect(item.displayRetailer('내 계정'), '별빛');
    item.saveNames(
      market: '디오트',
      vendor: '드루와',
      address: '3층 A01',
      retailer: '',
      confirm: true,
    );
    expect(item.displayRetailer('내 계정'), isNull);
    expect(history.retailerFor(item.row, fallback: '내 계정'), isNull);
    expect(item.confirmedLine('내 계정'), '디오트 3층 A01 드루와');
    expect(items.last.displayRetailer('내 계정'), '별빛');
  });

  testWidgets('세 이름과 주소 수정은 해당 주문의 목록·복사·정산에만 적용한다', (t) async {
    final (history, items) = await _fixture(t);
    await _start(t, history, width: 320);
    String? clipboard;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _tap(t, find.text('확인 필요 1건'));
    await _tap(t, find.textContaining('봄날'));
    expect(find.byType(Field), findsNWidgets(4));
    await _shot(t, '03-edit');
    await _enter(t, '시장명', '청평화');
    await _enter(t, '도매처명', '수정 상점');
    await _enter(t, '소매처명', '달빛');
    await _enter(t, '주소 (층수·호수)', '11.');
    await _tap(t, find.text('이 주문 확인'));
    expect(find.textContaining('층수와 호수'), findsOneWidget);
    await _enter(t, '주소 (층수·호수)', '2층 나21');
    await _tap(t, find.text('이 주문 확인'));
    await _tap(t, find.byType(TdsTopNavigationBackButton));
    await _shot(t, '04-reviewed');
    expect(items.last.confirmed, isTrue);
    expect(items.last.sent, isFalse);
    expect(items.first.retailerName, '별빛');
    expect(find.text('청평화'), findsOneWidget);
    expect(find.text('2층 나21 (1)'), findsOneWidget);
    await _tap(t, find.text('확인한 1건 복사'));
    expect(clipboard, '청평화 2층 나21 수정 상점 소매처 달빛');
    await _tap(t, find.text('정산 내역서 발급'));
    expect(find.text('달빛'), findsOneWidget);
    expect(find.text('수정 상점'), findsOneWidget);
    expect(find.text('총 금액: 10,000원'), findsOneWidget);
  });

  testWidgets('이름 수정 후 뒤로 가면 원본 유지, 저장만 하면 기존 확인이 풀린다', (t) async {
    final (history, items) = await _fixture(t);
    final first = items.first..confirmOrdinary();
    await _start(t, history);
    await _tap(t, find.text('3층 A01 (1)'));
    await _shot(t, '05-expanded');
    final button = find.byKey(ValueKey('summary-edit-${first.id}'));
    await _tap(t, button);
    await _enter(t, '도매처명', '변경 취소');
    await _tap(t, find.byType(TdsTopNavigationBackButton));
    expect(first.row['vendor'], '드루와');
    expect(first.confirmed, isTrue);
    await _tap(t, button);
    await _enter(t, '도매처명', '가게');
    await _tap(t, find.text('확인하지 않고 수정만 저장'));
    expect(first.row['vendor'], '가게');
    expect(first.confirmed, isFalse);
    expect(first.batchEligible, isFalse);
    expect(first.confirmedLine(null), isNull);
    expect(find.text('확인한 1건 복사'), findsNothing);
  });

  testWidgets('중복·출처 경고와 방문 외 항목은 일괄 확인하지 않는다', (t) async {
    final (_, items) = await _fixture(t);
    final first = items.first;
    final review = first.row['review'] as List;
    for (final field in [
      'source',
      'market',
      'address',
      'vendor',
      'kind',
      'overlap',
    ]) {
      review.add({'field': field, 'reason': '확인 필요'});
      expect(first.batchEligible, isFalse);
      review.removeLast();
    }
    for (final kind in [
      'return',
      'cancel',
      'sample',
      'pending',
      'change',
      null,
    ]) {
      first.row['kind'] = kind;
      first.confirmOrdinary();
      expect(first.confirmed, isFalse);
      expect(first.confirmedLine(null), isNull);
    }
  });
}
