import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:agent_uncle/features/order_summary/capture/screens.dart';
import 'package:agent_uncle/features/order_summary/capture/review_advisor.dart';
import 'package:agent_uncle/features/order_summary/personal_terms.dart';
import 'package:agent_uncle/features/order_summary/market_catalog.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/features/order_summary/summary_terms.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/presentation/capture_review.dart';
import 'package:agent_uncle/local/presentation/common.dart' show Choices, Field;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:agent_uncle/local/presentation/order_import.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_fields_test.dart' show box, table;
import 'local/brand_surfaces_test.dart' show branded;
import 'local/app_flow_test.dart' show settle, tapButton, enter, drainClose;
import 'local/workspace_test.dart' show Fixture;

Json page(String text, {bool single = true}) => {
  'bubble': true,
  'singleBubble': single,
  'scans': [
    [
      for (final (i, line) in text.split('\n').indexed)
        box(line, y: .1 + i * .035),
    ],
  ],
};

Json chat(
  String s, {
  PersonalTerms terms = const PersonalTerms(),
  bool single = true,
}) =>
    (parseScreen(page(s, single: single), 'test', terms: terms)['rows'] as List)
        .single;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('상가 사전 전체를 카톡과 표의 같은 주문으로 대조한다', () {
    for (final market in orderMarketAliases.entries) {
      for (final token in [market.key, ...market.value]) {
        for (final name in ['삼촌이네', '드루와', '감사상회', '에서온', '아침']) {
          for (final row in [
            chat('$token 2F K07 $name 감사합니다'),
            table(name, market: token),
          ]) {
            expect(
              [row['market'], row['vendor'], row['floor'], row['unit']],
              [market.key, name, '2층', 'K07'],
              reason: token,
            );
          }
        }
        expect(
          chat('$token 3층 D09에서 픽업 부탁드려요')['vendor'],
          isNull,
          reason: token,
        );
      }
    }
  });
  final terms = PersonalTerms.from([
    PersonalTerm(PersonalTermKind.market, '내별칭', '뉴존'),
    PersonalTerm(PersonalTermKind.market, '디', '디오트'),
    PersonalTerm(PersonalTermKind.vendor, '드롸', '드루와'),
    PersonalTerm(PersonalTermKind.vendor, '고마워요', '고마워요'),
    PersonalTerm(PersonalTermKind.ignore, '잘부탁해유'),
  ]);
  test('카톡에서 상호와 요청 어미를 구분하고 건물 뒤 번호를 분리한다', () {
    for (final (raw, name) in [
      ('드루와 미송 장끼', '드루와'),
      ('삼촌이네', '삼촌이네'),
      ('에서온', '에서온'),
      ('드루와 감사합니다', '드루와'),
      ('에서 픽업 부탁해요', null),
      ('오늘 이렇게 부탁드릴게요 감사합니다!', null),
    ]) {
      expect(chat('뉴 2층 K07 $raw')['vendor'], name);
    }
    expect(chat('디오트 3F D09 드루와')['unit'], 'D09');
    expect(chat('디오트 3층 F09 드루와')['unit'], 'F09');
    expect(chat('디오트 3F09 드루와')['unit'], 'F09');
    expect(chat('ＣＰＨ ２층 Ｋ０７ 드루와')['unit'], 'K07');
    expect(chat('뉴 2층 11. 드루와')['unit'], isNull);
    expect(chat('뉴 2층 11호 드루와')['unit'], '11');
    expect(chat('뉴 2층 K07 드루와 11.')['unit'], 'K07');
    expect(chat('뉴 2층 K07\n드루와')['vendor'], '드루와');
    expect(chat('뉴 2층 K07\n드루와', single: false)['vendor'], isNull);
    expect(chat('뉴 2층 K07\n고마워요')['vendor'], isNull);
  });
  test('약칭 후보가 있어도 혼자 확정하지 않는다. 다른 행의 제목은 사용하지 않는다', () {
    for (final key in ['디', '평', 'W', 'DDP']) {
      for (final r in [table('드루와', market: key), chat('$key 2층 K07 드루와')]) {
        expect(r['market'], isNull);
        expect(r['marketChoices'], isNotEmpty);
        expect(r['review'], isNotEmpty);
      }
    }
    const title = '건물 명시: 디자이너클럽\n디 2층 K07 드루와';
    expect(chat(title)['market'], '디자이너클럽');
    expect(chat(title, single: false)['market'], isNull);
    expect(chat(title, terms: terms)['market'], isNull);
    expect(chat('두타 3층 101 드루와')['review'], isNotEmpty);
  });
  test('사전이 맞는 칸에서만 작동하고, 없는 계정에서는 이름이 유지된다', () {
    for (final alias in ['내별칭', '디']) {
      final r = chat('$alias 2층 K07 드롸', terms: terms);
      expect(r['vendor'], '드루와');
      expect(r['market'], alias == '디' ? '디오트' : '누죤');
      expect(r['rawVendor'], '드롸');
      expect(r['review'], isNotEmpty);
    }
    expect(chat('뉴 2층 K07 드롸')['vendor'], '드롸');
    expect(chat('뉴 2층 K07 드롸상회', terms: terms)['vendor'], '드롸상회');
    expect(chat('뉴 2층 K07 잘부탁해유', terms: terms)['vendor'], isNull);
    expect(chat('뉴 2층 K07 고마워요', terms: terms)['vendor'], '고마워요');
    expect(chat('뉴 2층 K07 디', terms: terms)['vendor'], '디');
    expect(parseScreen(page('드롸'), 't', terms: terms)['rows'], isEmpty);
  });
  test('후보 순서에는 이진 신호만 전달하고 응답이 원본을 바꾸지 않는다', () async {
    final r = chat('뉴 2층 K07 드루와 감사합니다');
    final before = jsonEncode(r);
    var calls = 0;
    for (final index in [0, 1, -1, 2, null]) {
      final name = await suggestReviewName(r, terms, (bits) async {
        calls++;
        expect(bits.length, 2);
        expect(
          bits.every((v) => v.length == 12 && v.every((x) => x == 0 || x == 1)),
          isTrue,
        );
        return index;
      });
      expect(name, index == 0 ? '드루와' : null);
    }
    expect(calls, 5);
    expect(
      await suggestReviewName(r, terms, (_) async => throw StateError('skip')),
      isNull,
    );
    expect(jsonEncode(r), before);
    for (final raw in [
      '뉴 2층 K07 드루와',
      '평 2층 K07 드루와 감사합니다',
      '뉴 2층 11. 드루와 감사합니다',
    ]) {
      expect(
        await suggestReviewName(chat(raw), terms, (_) async {
          calls++;
          return 0;
        }),
        isNull,
      );
    }
    expect(calls, 5);
  });
  test('서버 출력에도 사진과 주소 근거가 맞을 때만 개인 규칙을 적용한다', () async {
    for (final (filename, address, apply) in [
      ('t.JPG', '지하1층 K07', true),
      ('t.xlsx', '지하1층 K07', false),
      ('s.png', '확인 필요', false),
    ]) {
      final doc =
          jsonDecode(
                File(
                  'test/fixtures/order_summary_response.json',
                ).readAsStringSync(),
              )
              as Json;
      final summary = await OrderSummary.parse(doc, ['b1-1']);
      summary.filenames['b1-1'] = filename;
      final row = summary.rows.first;
      row.addAll({'market': '디', 'vendor': '드롸', 'address': address});
      final reviews = (row['review'] as List).length;
      applySummaryTerms(summary, terms);
      expect(row['market'], apply ? '디오트' : '디');
      expect(row['vendor'], apply ? '드루와' : '드롸');
      expect(row['review'], hasLength(reviews + (apply ? 2 : 0)));
    }
  });
  testWidgets('iOS에서 서버 설정 없이 주문 화면에서 캡처 검토를 연다', (t) async {
    final data = Fixture();
    await t.runAsync(() => data.start());
    final app = AppServices(
      session: data.session,
      workspace: data.workspace,
      attachments: data.attachments,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await t.pumpWidget(
        AppScope(
          services: app,
          child: branded(const SingleChildScrollView(child: OrderImport())),
        ),
      );
      await settle(t);
      expect(find.byKey(const ValueKey('order-ai-workspace')), findsNothing);
      await t.tap(find.byKey(const ValueKey('order-local-screen')));
      await settle(t);
      expect(find.byType(CaptureReview), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      await t.pumpWidget(const SizedBox.shrink());
      app.dispose();
      await drainClose(t, data.store.close());
    }
  });

  for (final (scenario, expected) in [
    ('기존 호수 유지', '1-10'),
    ('후보 선택 후 취소하고 다시 선택', 'i-10'),
    ('기존 값 복원 후 직접 수정', 'B-12'),
  ]) {
    testWidgets('호수 재판독 · $scenario · 확인한 값만 복사한다', (t) async {
      final data = Fixture();
      await t.runAsync(() => data.start());
      final app = AppServices(
        session: data.session,
        workspace: data.workspace,
        attachments: data.attachments,
      );
      final bytes = File('test/fixtures/synthetic-order.png').readAsBytesSync();
      const channel = MethodChannel('agent_uncle/order_photo_ocr');
      const alternative = ['디오트 3층 i-10 드루와'];
      final messenger = t.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (method) async {
        calls.add(method.method);
        if (method.method == 'screenText') {
          return jsonEncode(page('디오트 3층 1-10 드루와'));
        }
        return jsonEncode([
          [alternative, alternative],
        ]);
      });
      String? clipboard;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      Future<void> tap(Finder finder) async {
        await t.ensureVisible(finder);
        await t.tap(finder);
        await settle(t);
      }

      String unit() => t
          .widget<Field>(
            find.byWidgetPredicate((w) => w is Field && w.label == '호수'),
          )
          .controller
          .text;

      try {
        await t.pumpWidget(
          AppScope(
            services: app,
            child: branded(
              CaptureReview(
                session: app.summaryHistory,
                store: app.personalTerms,
                picker: (_, count, remaining) async => [
                  XFile.fromData(bytes, name: 'order.png', path: 'order.png'),
                ],
              ),
            ),
          ),
        );
        await t.tap(find.byKey(const ValueKey('import-photos')));
        await settle(t);
        expect(calls, ['screenText', 'rereadUnits']);
        expect(find.textContaining('1-10 · 수정 후보 i-10'), findsOneWidget);
        final row = find.byKey(const ValueKey('capture-row-0'));
        final candidate = find.text('수정 후보 i-10 (소문자 아이)');
        final original = find.text('기존 호수 1-10 (숫자 1)');
        await tap(row);
        expect(unit(), '1-10');
        expect(candidate, findsOneWidget);
        expect(original, findsOneWidget);
        if (expected != '1-10') {
          await tap(candidate);
          expect(unit(), 'i-10');
          if (expected == 'i-10') {
            expect(await t.binding.handlePopRoute(), isTrue);
            await settle(t);
            expect(find.text('확인한 1건 복사'), findsNothing);
            await tap(row);
            expect(unit(), '1-10');
            await tap(candidate);
          } else {
            await tap(original);
            expect(unit(), '1-10');
            await enter(t, '호수', expected);
            expect(t.widget<Choices>(find.byType(Choices)).value, isEmpty);
          }
        }
        await tapButton(t, '이번 주문만 확인');
        expect(find.textContaining('드루와 · 확인함'), findsOneWidget);
        expect(find.textContaining('수정 후보'), findsNothing);
        expect(clipboard, isNull);
        await tapButton(t, '확인한 1건 복사');
        expect(clipboard, '디오트 3층 $expected 드루와');
        await tap(row);
        expect(unit(), expected);
        expect(candidate, findsNothing);
        expect(original, findsNothing);
        expect(
          await t.runAsync(
            () async => (await app.personalTerms!.load()).entries.isEmpty,
          ),
          isTrue,
        );
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        app.dispose();
        await drainClose(t, data.store.close());
      }
    });
  }

  testWidgets('서버 없이 첫 사진부터 수정하고 후속 결과가 오더라도 보존한다', (t) async {
    final data = Fixture();
    await t.runAsync(() => data.start());
    final bytes = File('test/fixtures/synthetic-order.png').readAsBytesSync();
    final app = AppServices(
      session: data.session,
      workspace: data.workspace,
      attachments: data.attachments,
    );
    final second = Completer<String>();
    var calls = 0;
    const channel = MethodChannel('agent_uncle/order_photo_ocr');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      method,
    ) async {
      expect(method.method, 'screenText');
      if (++calls == 1) return jsonEncode(page('뉴 2층 K07 드롸'));
      return second.future;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await t.pumpWidget(
      AppScope(
        services: app,
        child: branded(
          CaptureReview(
            session: app.summaryHistory,
            store: app.personalTerms,
            picker: (_, count, remaining) async => [
              for (final i in [1, 2])
                XFile.fromData(bytes, name: '$i.png', path: '$i.png'),
            ],
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey('import-photos')));
    await settle(t);
    await settle(t);
    expect(find.textContaining('사진 1/2장'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('capture-row-0')));
    await settle(t);
    await enter(t, '도매처명', '드루와');
    await tapButton(t, '이번 주문만 확인');
    second.complete(jsonEncode(page('디오트 3층 F09 삼촌이네')));
    await settle(t);
    expect(find.textContaining('사진 2/2장'), findsOneWidget);
    expect(find.textContaining('드루와 · 확인함'), findsOneWidget);
    expect(find.textContaining('삼촌이네 · 검토 전'), findsOneWidget);
    expect(
      await t.runAsync(
        () async => (await app.personalTerms!.load()).entries.isEmpty,
      ),
      isTrue,
    );
    await t.pumpWidget(const SizedBox.shrink());
    app.dispose();
    await drainClose(t, data.store.close());
  });
}
