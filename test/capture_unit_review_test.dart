import 'dart:async';
import 'dart:convert';

import 'package:agent_uncle/features/order_summary/capture/address.dart'
    show Json;
import 'package:agent_uncle/features/order_summary/capture/screens.dart';
import 'package:agent_uncle/features/order_summary/capture/unit_review.dart';
import 'package:agent_uncle/features/order_summary/personal_terms.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_fields_test.dart' show box;

Json _chat(List<Json> lines) => {
  'bubble': true,
  'scans': [lines],
};
List<List<String>> _twice(String text) => [
  [text],
  [text],
];
List<Json> _rows(Json doc) => (doc['rows'] as List).cast<Json>();

void main() {
  test('정렬과 중복 호수에 무관하게 해당 줄만 재판독하고 후보 외에 아무것도 바꾸지 않는다', () async {
    final page = _chat([
      box('뉴 1층 1-10 별빛', y: .4),
      box('디오트 3층 1-10 드루와', y: .1),
      box('디오트 3층 H01 파도', y: .3),
    ]);
    final result = parseScreen(page, '사진');
    final before = jsonEncode([page, result]);
    final batches = <List<Map<String, double>>>[];
    await suggestUnits(page, result, (regions) async {
      batches.add(regions);
      return [
        [
          ['디오트 3층 i-10 드루와'],
          ['디오트 3층 i-10 드루'],
        ],
        _twice('1-10'),
      ];
    });
    expect(batches.single.map((box) => box['y']), [.1, .4]);
    expect(batches.single.first.keys.toSet(), {'x', 'y', 'w', 'h'});
    final rows = _rows(result);
    expect(rows.map((r) => r['suggestedUnit']), ['i-10', null, null]);
    expect(rows.first['unit'], '1-10');
    expect(rows.first['review'], isNotEmpty);
    rows.first.remove('suggestedUnit');
    expect(jsonEncode([page, result]), before);
  });

  test('엑셀은 메모의 같은 번호를 무시하고 호수 열 좌표만 사용한다', () async {
    final sheet = [
      ['상가', '층수', '호수', '도매처명', '메모'],
      ['뉴', '2층', '1-07호', '드루와', '1-07'],
    ];
    final page = _chat([
      for (final (i, row) in sheet.indexed)
        for (final (j, cell) in row.indexed)
          box(cell, x: .03 + j * .19, y: .1 + i * .06, w: .12),
    ]);
    final result = parseScreen(page, '표');
    expect(result['kind'], 'excel');
    List<Map<String, double>>? requested;
    await suggestUnits(page, result, (regions) async {
      requested = regions;
      return [_twice('I-07호')];
    });
    expect(requested!.single['x'], closeTo(.41, .001));
    final row = _rows(result).single;
    expect(row['unit'], '1-07');
    expect(row['suggestedUnit'], 'I-07');
    expect(row['vendor'], '드루와');
  });

  test('정상 호수·미완성·공유 영역·잘못된 좌표·이미 확인된 주문은 건너뛴다', () async {
    final page = _chat([
      box('뉴 2층 K07 드루와', y: .1),
      box('뉴 2층 11. 드루와', y: .2),
      box('뉴 2층 1-20', y: .3),
      box('뉴 2층 1-09 봄 디오트 3층 A10 여름', y: .4),
      box('뉴 2층 I-33 삼촌이네', y: .5, w: 0),
      box('뉴 2층 1-34 드루와', y: .6, x: .99),
      box('뉴 2층 1-35 드루와', y: .7),
    ]);
    final result = parseScreen(page, '사진');
    final rows = _rows(result);
    expect(rows.length, 8);
    rows.last['confirmed'] = true;
    var calls = 0;
    await suggestUnits(page, result, (_) async {
      calls++;
      return [];
    });
    expect(calls, 0);
    expect(rows.every((r) => !r.containsKey('suggestedUnit')), isTrue);
  });

  test('두 판독 불일치, 중복, 숫자 손실, 다른 번호·상호 일부, 잘못된 응답은 보류한다', () async {
    final page = _chat([box('뉴 1층 1-010 드루와')]);
    final result = parseScreen(page, '사진');
    final original = jsonEncode(result);
    for (final malformed in [
      null,
      1,
      [
        ['i-010'],
      ],
      [
        ['i-010'],
        ['1-010'],
      ],
      [
        ['i-010'],
        ['I-010'],
      ],
      [
        ['i-010', 'i-011'],
        ['i-010'],
      ],
      [
        ['i-010'],
        [42],
      ],
      _twice('i-10'),
      _twice('i-011'),
      _twice('Xi-010'),
      _twice('i-010-1'),
      _twice('i-010원'),
      _twice('i-010,000'),
      _twice('1-010'),
    ]) {
      await suggestUnits(page, result, (_) async => [malformed]);
      expect(jsonEncode(result), original, reason: '$malformed');
    }
    await suggestUnits(page, result, (_) async => [_twice('i-010')]);
    expect(_rows(result).single['suggestedUnit'], 'i-010');
  });

  test('개인 사전과 동 정보를 유지하고 숫자 1도 후보로만 제시한다', () async {
    final terms = PersonalTerms.from([
      PersonalTerm(PersonalTermKind.market, '내별칭', '뉴존'),
      PersonalTerm(PersonalTermKind.vendor, '드롸', '드루와'),
    ]);
    final page = _chat([box('내별칭 A동 3층 I-10 드롸')]);
    final result = parseScreen(page, '사진', terms: terms);
    await suggestUnits(
      page,
      result,
      (_) async => [_twice('1-10')],
      terms: terms,
    );
    final row = _rows(result).single;
    expect(
      [
        row['market'],
        row['vendor'],
        row['building'],
        row['floor'],
        row['unit'],
        row['suggestedUnit'],
      ],
      ['누죤', '드루와', 'A동', '3층', 'I-10', '1-10'],
    );
  });

  test('확대 판독 다수결이 원래 호수를 유지하면 제안하지 않는다', () async {
    final line = box('뉴 1층 1-10 드루와');
    final page = {
      'bubble': true,
      'small': true,
      'scans': [
        [line],
        [line],
        [line],
      ],
    };
    final result = parseScreen(page, '사진');
    await suggestUnits(page, result, (_) async => [_twice('i-10')]);
    expect(_rows(result).single['suggestedUnit'], isNull);
  });

  test('응답 수가 어긋나면 폐기하고 하나만 실패하면 같은 순서의 다른 결과를 유지한다', () async {
    final page = _chat([box('뉴 1층 1-10 봄'), box('뉴 2층 1-10 가을', y: .4)]);
    final result = parseScreen(page, '사진');
    final before = jsonEncode(result);
    await suggestUnits(page, result, (_) async => [_twice('i-10')]);
    expect(jsonEncode(result), before);
    await suggestUnits(page, result, (_) async => throw StateError('판독 실패'));
    expect(jsonEncode(result), before);
    await suggestUnits(
      page,
      result,
      (_) async => [
        [[], []],
        _twice('i-10'),
      ],
    );
    expect(_rows(result).map((r) => r['suggestedUnit']), [null, 'i-10']);
  });

  test('재판독은 한 장에 한 번 최대 12곳이며 나머지 행도 보존한다', () async {
    final page = _chat([
      for (var i = 0; i < 15; i++) box('뉴 2층 1-10 봄', y: .01 + i * .05),
    ]);
    final result = parseScreen(page, '사진');
    final batches = <int>[];
    await suggestUnits(page, result, (regions) async {
      batches.add(regions.length);
      return [for (final _ in regions) _twice('1-10')];
    });
    expect(batches, [12]);
    expect(_rows(result), hasLength(15));
    expect(
      _rows(
        result,
      ).every((r) => r['unit'] == '1-10' && (r['review'] as List).isNotEmpty),
      isTrue,
    );
  });

  testWidgets('시간이 초과된 뒤 늦게 도착한 후보가 원래 값을 바꾸지 않는다', (tester) async {
    final page = _chat([box('뉴 1층 1-10 봄')]);
    final result = parseScreen(page, '사진');
    final before = jsonEncode(result);
    final lateRead = Completer<List<dynamic>>();
    final done = suggestUnits(page, result, (_) => lateRead.future);
    await tester.pump(const Duration(seconds: 6));
    await done;
    lateRead.complete([_twice('i-10')]);
    await tester.pump();
    expect(jsonEncode(result), before);
  });
}
