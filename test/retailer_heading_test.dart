import 'package:agent_uncle/features/order_summary/capture/retailer_heading.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Row = Map<String, dynamic>;

_Row _line(String text, int? id, int line, {double x = .12}) => {
  'text': text,
  'x': x,
  'y': .02 + .04 * line,
  'h': .019,
  'confidence': 1,
  'messageId': ?id,
};

List<_Row> _rows(List<int> indexes) => [
  for (final i in indexes) {'index': i, 'vendor': '겨울상점', 'review': <String>[]},
];

void main() {
  test('같은 말풍선의 제목만 제안하며 인사·계정 이름·다른 말풍선을 넘지 않는다', () {
    final lines = [
      _line('대표님', null, 0),
      _line('가을마켓', 1, 1),
      _line('디오트 1층 A02 겨울상점', 1, 2),
      _line('제평 3층 105 겨울상점', 1, 3),
      _line('테크노 2층 101 겨울상점', 4, 4),
      _line('여름마켓 12/21 (월)', 5, 5),
      _line('디오트 3층 A03 겨울상점', 5, 6),
    ];
    final rows = _rows([2, 3, 4, 6]);
    suggestRetailerHeadings(lines, rows);
    expect(rows.map((r) => r['suggestedRetailer']), [
      '가을마켓',
      '가을마켓',
      null,
      '여름마켓',
    ]);
    expect(
      rows.every(
        (r) =>
            r['retailer'] == null &&
            r['vendor'] == '겨울상점' &&
            (r['review'] as List).isEmpty,
      ),
      isTrue,
    );
  });

  test('흰 목록은 처음의 중복된 제목만 공백을 무시해 묶고 다음 소매처 전에 끊는다', () {
    final lines = [
      _line('봄하늘', -1, 0),
      _line('봄 하늘', -1, 1),
      _line('디오트 3층 A01 겨울상점', -1, 2),
      _line('디오트 3층 A02 겨울상점', -1, 3),
      _line('여름하늘', -1, 4),
      _line('디오트 3층 A03 겨울상점', -1, 5),
    ];
    final rows = _rows([2, 3, 5]);
    suggestRetailerHeadings(lines, rows);
    expect(rows.map((r) => r['suggestedRetailer']), ['봄하늘', '봄하늘', null]);
    final one = _rows([2]);
    suggestRetailerHeadings(lines, one);
    expect(one.single['suggestedRetailer'], isNull);
  });

  test('주소·대화 문구·날짜·시간·불명확한 경계는 소매처가 아니다', () {
    for (final text in [
      '사장님',
      '안녕하세요',
      '수고하세요',
      '주문 목록',
      '디오트',
      '알겠어요',
      '네네',
      '12/21 (월)',
      '월요일',
      '오전 2:00',
      'View All',
      '확인 부탁드립니다',
      '계좌번호',
    ]) {
      final rows = _rows([1]);
      suggestRetailerHeadings([
        _line(text, 0, 0),
        _line('디오트 3층 A01 겨울상점', 0, 1),
      ], rows);
      expect(rows.single['suggestedRetailer'], isNull, reason: text);
    }
    for (final id in [null, 1]) {
      final rows = _rows([1]);
      suggestRetailerHeadings([
        _line('봄하늘', id, 0),
        _line('디오트 3층 A01 겨울상점', id == null ? null : 2, 1),
      ], rows);
      expect(rows.single['suggestedRetailer'], isNull);
    }
  });

  test('이미 소매처가 있는 주문, 여백이 다르거나 바로 붙은 제목에는 적용하지 않는다', () {
    final title = _line('봄하늘', 1, 0);
    final line = _line('디오트 1층 A01 겨울상점', 1, 1);
    final rows = _rows([1]);
    rows.single['retailer'] = '내가 입력한 곳';
    suggestRetailerHeadings([title, line], rows);
    expect(rows.single['suggestedRetailer'], isNull);
    expect(rows.single['retailer'], '내가 입력한 곳');
    for (final change in [
      {'x': .25},
      {'y': .04},
    ]) {
      final other = _rows([1]);
      suggestRetailerHeadings([
        title,
        {...line, ...change},
      ], other);
      expect(other.single['suggestedRetailer'], isNull);
    }
  });
}
