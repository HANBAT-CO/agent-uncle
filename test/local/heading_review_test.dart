import 'dart:convert';
import 'dart:io';

import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/presentation/capture_review.dart';
import 'package:agent_uncle/local/presentation/common.dart' show Field;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../capture_fields_test.dart' show box;
import 'app_flow_test.dart' show drainClose, settle, tapButton;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;

const _first = '디오트 3층 A01 봄상점';
const _second = '테크노 2층 112 여름상점';
const _retailer = '가을마켓';
Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester t, String key) async {
  final target = _key(key);
  await t.ensureVisible(target);
  await t.tap(target);
  await settle(t);
}

String _field(WidgetTester t) => t
    .widget<Field>(
      find.byWidgetPredicate((w) => w is Field && w.label == '소매처명 (선택)'),
    )
    .controller
    .text;

Future<void> _photoReview(
  WidgetTester t,
  Future<void> Function() review, {
  required int count,
  required String expected,
}) async {
  final data = Fixture();
  await t.runAsync(data.start);
  final app = AppServices(
    session: data.session,
    workspace: data.workspace,
    attachments: data.attachments,
  );
  const channel = MethodChannel('agent_uncle/order_photo_ocr');
  final bytes = File('test/fixtures/synthetic-order.png').readAsBytesSync();
  final messenger = t.binding.defaultBinaryMessenger;
  final calls = <String>[];
  final copies = <String>[];
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call.method);
    return jsonEncode({
      'bubble': true,
      'scans': [
        [
          for (final (index, text) in [_retailer, _first, _second].indexed)
            {...box(text, y: .1 + index * .05), 'messageId': 7},
        ],
      ],
    });
  });
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copies.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  try {
    await t.pumpWidget(
      AppScope(
        services: app,
        child: branded(
          CaptureReview(
            session: app.summaryHistory,
            store: app.personalTerms,
            picker: (_, _, _) async => [
              XFile.fromData(bytes, name: 'example.png', path: 'example.png'),
            ],
          ),
        ),
      ),
    );
    await _tap(t, 'import-photos');
    expect(find.text('일반 주문 2건 검토'), findsOneWidget);
    await review();
    expect(copies, isEmpty);
    await tapButton(t, '확인한 $count건 복사');
    expect(copies, [expected]);
    expect(calls, ['screenText']);
    expect(data.workspace.records('requests'), isEmpty);
  } finally {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    await t.pumpWidget(const SizedBox.shrink());
    app.dispose();
    await drainClose(t, data.store.close());
  }
}

void main() {
  testWidgets('말풍선 소매처는 선택한 주문에만 입력되고 확인한 한 건에만 복사된다', (t) async {
    await _photoReview(
      t,
      () async {
        await _tap(t, 'capture-row-0');
        expect(_field(t), isEmpty);
        await _tap(t, 'accept-retailer');
        expect(_field(t), _retailer);
        await tapButton(t, '이번 주문만 확인');
        await _tap(t, 'capture-row-1');
        expect(_field(t), isEmpty);
        expect(await t.binding.handlePopRoute(), isTrue);
        await settle(t);
      },
      count: 1,
      expected: '$_first 소매처 $_retailer',
    );
  });

  for (final accept in [false, true]) {
    final scenario = accept ? '직접 선택하면 두 건 모두 반영한다' : '선택하지 않으면 빈 채로 복사한다';
    testWidgets('일괄 확인에서 소매처 후보를 $scenario', (t) async {
      final suffix = accept ? ' 소매처 $_retailer' : '';
      await _photoReview(
        t,
        () async {
          await tapButton(t, '일반 주문 2건 검토');
          const toggle = 'batch-retailers';
          expect(t.widget<TdsCheckbox>(_key(toggle)).checked, isFalse);
          if (accept) {
            await _tap(t, toggle);
            expect(t.widget<TdsCheckbox>(_key(toggle)).checked, isTrue);
          }
          await tapButton(t, '2건 일괄 확인');
        },
        count: 2,
        expected: '$_first$suffix\n$_second$suffix',
      );
    });
  }
}
