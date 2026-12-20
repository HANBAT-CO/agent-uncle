import 'package:flutter_test/flutter_test.dart';
import 'package:agent_uncle/features/order_summary/capture/address.dart'
    show Json;
import 'package:agent_uncle/features/order_summary/capture/screens.dart';

Json box(
  String text, {
  double x = .1,
  double y = .2,
  double w = .25,
  double confidence = .99,
}) => {
  'text': text,
  'x': x,
  'y': y,
  'w': w,
  'h': .025,
  'confidence': confidence,
};
List<Json> rows(List<Json> boxes, {bool bubble = true}) {
  final result = parseScreen({
    'bubble': bubble,
    'scans': [boxes],
  }, 'test');
  return (result['rows'] as List).cast<Json>();
}

Json chat(String text) => rows([box(text)]).single;
Json table(
  String vendor, {
  String market = '뉴',
  String memo = '11. 감사합니다',
  String unit = 'K07',
}) {
  final cells = [
    ['상가', '도매처명', '층수', '호수', '메모'],
    [market, vendor, '2층', unit, memo],
  ];
  return rows([
    for (final (i, line) in cells.indexed)
      for (final (j, cell) in line.indexed)
        if (cell.isNotEmpty)
          box(cell, x: .03 + j * .19, y: .15 + i * .05, w: .14),
  ], bubble: false).single;
}

int count = 0;
void check(bool ok, String label) {
  if (!ok) throw StateError(label);
  count++;
}

void vendor(Json row, String? name, {bool review = false}) {
  check(
    row['vendor'] == name && (row['review'] as List).isNotEmpty == review,
    'Expected vendor=$name, review=$review, got $row',
  );
}

void main() {
  test('캡처의 네 항목과 경고, 같은 상가의 다른 동 구별', () {
    for (final text in ['뉴 2층 11. 드루와', '뉴 2층 11만 원', '뉴 2층 11. 감사합니다']) {
      final row = chat(text);
      check(row['unit'] == null && row['floor'] == '2층', '표기가 모호한 호수');
      check((row['review'] as List).isNotEmpty, '호수 확인');
    }
    check(chat('뉴 2층 11호 드루와')['unit'] == '11', '실제 11호 유지');
    check(chat('뉴 2층 K07 11. 드루와')['vendor'] == '드루와', '호수 뒤 숫자와 상호 구분');
    check(table('드루와', unit: '11.')['unit'] == null, '엑셀 호수 보류');

    const address = '뉴 2층 K07';
    final standard = chat('$address 드루와 11. 감사합니다');
    vendor(standard, '드루와');
    check(
      screenDuplicateKey(standard) == ('누죤', '드루와', '2층 K07'),
      'alias, room and floor',
    );
    check(rows([box('감사합니다')]).isEmpty, 'greeting alone');
    for (final f in <Json Function(String)>[
      (s) => chat('$address $s'),
      (s) => table(s),
    ]) {
      for (final tail in ['고마워요', '감사합니다!', '감사드립니다', '고맙습니다', '고마워요 감사합니다']) {
        vendor(f('드루와 $tail'), '드루와');
        vendor(f(tail), null, review: true);
      }
      vendor(f('감사'), '감사', review: true);
      vendor(f('감사상회'), '감사상회');
      vendor(f('드루와11'), '드루와11');
      final attached = f('드루와11. 감사합니다');
      check(
        (attached['vendor'] as String).startsWith('드루와11') &&
            (attached['review'] as List).any((v) => v['field'] == 'vendor'),
        'ambiguous attached period',
      );
    }
    vendor(table('', memo: '드루와'), null, review: true);
    vendor(chat('드루와 $address'), '드루와', review: true);
    vendor(chat('사장님 $address'), null, review: true);
    vendor(chat('오늘 $address'), null, review: true);
    final place = box(address);
    final near = box('드루와', x: .38, w: .11);
    for (final pair in [
      [place, near],
      [near, place],
    ]) {
      vendor(rows(pair).single, '드루와', review: true);
    }
    for (final extra in [
      [box('드루와', x: .38, w: .11, confidence: .2)],
      [box('드루와', x: .65, w: .11)],
      [box('드루와', x: .28, w: .11)],
      [box('드루와', y: .237)],
      [box('드루와', y: .163)],
      [box('고마워요', x: .38, w: .11)],
      [box('감사합니다', x: .38, w: .11)],
      [near, box('별빛', x: .52, w: .10)],
    ]) {
      vendor(rows([place, ...extra]).single, null, review: true);
    }
    final a = chat('신발상가 A동 2층 103 드루와');
    final b = chat('신발상가 B동 2층 103 드루와');
    final copy = table('드루와', market: '신발상가 A동', unit: '103호');
    check(
      screenAddress(a) == 'A동 2층 103' && screenAddress(b) == 'B동 2층 103',
      'building retained',
    );
    check(screenDuplicateKey(a) != screenDuplicateKey(b), 'separate buildings');
    check(
      screenDuplicateKey(a) == screenDuplicateKey(copy),
      'same building across formats',
    );
    check(screenDuplicateKey(chat(address)) == null, 'incomplete entry');
    expect(count, greaterThanOrEqualTo(58));
  });
}
