import 'dart:convert';
import 'dart:io';
import 'package:agent_uncle/features/order_summary/order_candidate.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/features/order_summary/summary_statement.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

void main() {
  final day = DateTime(2026, 10, 31);
  testWidgets('명시 입력만 집계하고, 0과 미입력을 구별하고, 날짜·검색·복사가 동작한다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    Future<OrderSummary> parse() async => OrderSummary.parse(
      jsonDecode(
        File('test/fixtures/order_summary_response.json').readAsStringSync(),
      ),
      ['b1-1'],
    );
    final pair = await t.runAsync(() async => (await parse(), await parse()));
    final (today, tomorrow) = pair!;
    final a = today.rows[0]..['vendor'] = '가상 도매 1';
    today.rows[1]['vendor'] = '가상 도매 2';
    final other = tomorrow.rows[0]..['vendor'] = '다른 날짜';
    final history = SummaryHistory();
    history.record(day, today, day.add(const Duration(hours: 1)));
    history.record(DateTime(2026, 11, 1), tomorrow, DateTime(2026, 11, 1));
    history.setSettlementAmount(a, 1200000);
    history.setSettlementAmount(other, 0);
    String? clipboard;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await t.pumpWidget(
      MaterialApp(
        home: SummaryStatement(
          history: history,
          initialDay: day,
          retailer: '가상 소매',
        ),
      ),
    );
    expect(find.text('총 금액: 1,200,000원'), findsOneWidget);
    expect(find.text('가상 도매 2'), findsNothing);
    await t.tap(find.text('정산 내역서 복사'));
    await t.pumpAndSettle();
    expect(clipboard, contains('가상 소매 · 가상 도매 1: 1,200,000원'));
    expect(clipboard, isNot(contains('가상 도매 2')));
    await t.tap(find.byKey(const ValueKey('day_next')));
    await t.pumpAndSettle();
    expect(find.text('총 금액: 0원'), findsOneWidget);
    expect(find.text('다른 날짜'), findsOneWidget);
    await t.tap(find.text('정산 내역 상세 확인하기'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('검색'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '가상 소매');
    await t.pumpAndSettle();
    expect(find.text('가상 도매 1'), findsOneWidget);
    expect(find.text('다른 날짜'), findsOneWidget);
    await t.tap(find.byTooltip('검색어 지우기'));
    await t.pumpAndSettle();
    expect(find.text('가상 도매 1'), findsNothing);
  });

  testWidgets('키보드 바로 위 빠른 금액 버튼은 정확한 금액을 더한다', (t) async {
    var entered = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SummaryAmountSteps(onAdd: (amount) => entered += amount),
        ),
      ),
    );
    await t.tap(find.text('+100만'));
    await t.tap(find.text('+10만'));
    expect(entered, 1100000);
  });
}
