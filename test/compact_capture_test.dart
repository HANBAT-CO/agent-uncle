import 'package:agent_uncle/features/order_summary/capture/address.dart'
    show Json;
import 'package:agent_uncle/features/order_summary/capture/document_reader.dart';
import 'package:agent_uncle/features/order_summary/capture/screens.dart';
import 'package:agent_uncle/features/order_summary/personal_terms.dart';
import 'package:flutter_test/flutter_test.dart';

List<Json> _read(String text, {String source = '테스트'}) {
  return (parseOrderText(text, source, const PersonalTerms())['rows'] as List)
      .cast<Json>();
}

List<String?> _values(Json row) => [
  for (final k in ['market', 'floor', 'unit', 'vendor']) row[k] as String?,
];

void main() {
  test('번호가 붙은 슬래시 목록과 줄바꿈된 영문 별칭을 보존한다', () {
    final rows = _read(
      '7테크노 / 3층 특8 / 별무리 / 대납\n'
      '8디오트 / 2층 K22 / 흰구름(white\ncloud) / 픽업\n'
      '9. 신발상가 A동 / 지하2층 18 / 봄 / 대납',
    );
    expect(rows, hasLength(3));
    expect(_values(rows[0]), ['테크노', '3층', '특8', '별무리']);
    expect(rows[1]['vendor'], '흰구름(white cloud)');
    expect(rows[1]['review'], isNotEmpty);
    expect(rows[2]['building'], 'A동');
    expect(_values(rows[2]), ['동대문신발상가', '지하2층', '18', '봄']);
  });

  test('외곽과 지하를 임의 층으로 바꾸지 않는다', () {
    final rows = _read('8테크노 / 외곽 특6 / 새봄 / 대납\n청평 지하 나55 봄');
    expect(rows.map((r) => r['floorHint']), ['외곽', '지하']);
    expect(
      rows.every((r) => r['floor'] == null && r['review'].isNotEmpty),
      isTrue,
    );
  });

  test('건물 뒤 도로명 번지와 호수는 다른 숫자다', () {
    final row = _read('신발상가 C동 뒷건물 가상20길 21 8호 새벽').single;
    expect(_values(row), ['동대문신발상가', null, '8', '새벽']);
    expect(row['building'], 'C동');
    expect(row['review'], isNotEmpty);
  });

  test('호로 시작한 상호를 보존하고 별도 업무 표시는 떼어 낸다', () {
    final rows = _read(
      '디오트 2층 12 호호상회 (픽업)\n'
      '디오트 3층 15호 호랑이 (대납\n24,000)\n'
      '디오트 3층 16호 봄날 교환\n'
      '디오트 3층 17호 교환\n'
      '디오트 3층 18호 교환상사',
    );
    expect(rows.map((r) => r['vendor']), ['호호상회', '호랑이', '봄날', null, '교환상사']);
    expect(rows[3]['review'], isNotEmpty);
  });

  test('상가와 층·호수에만 슬래시와 하이픈 해석을 적용한다', () {
    final rows = _read(
      '제평 지하 2/305 (오후가게)\n'
      '청평화 2/나08 (바람)\n'
      '뉴존 3/220 (햇살)\n'
      'APM-2-54\n청-2-나-18\n디오트 지하2k13 여름 샘플\n청평화 3층라 07 교환',
    );
    expect(rows.map(_values), [
      ['제일평화', '지하2층', '305', '오후가게'],
      ['청평화', '2층', '나08', '바람'],
      ['누죤', '3층', '220', '햇살'],
      ['APM', '2층', '54', null],
      ['청평화', '2층', '나-18', null],
      ['디오트', '지하2층', 'k13', '여름'],
      ['청평화', '3층', '라07', null],
    ]);
    expect(_read('디오트 12/21 (월)\n청평화 1/8 (금)\nAPM 11.\n오늘 이렇게 부탁드려요'), isEmpty);
  });

  test('약칭 후보와 잘린 괄호는 검토에 남긴다', () {
    final rows = _read('퀸즈 2/145 (겨울)\n디자이너 2/56 (밤)\n청 3층 신관7(겨울');
    expect(rows.map((r) => r['market']), ['광희', '디자이너클럽', '청평화']);
    expect(rows.map((r) => r['vendor']), ['겨울', '밤', '겨울']);
    expect(rows.every((r) => r['review'].isNotEmpty), isTrue);
  });

  test('상가와 단독 숫자만 있는 연속 두 줄은 근거만 남긴다', () {
    expect(_read('APM 112'), isEmpty);
    final rows = _read('APM 112\nAPM 351');
    expect(rows, hasLength(2));
    for (final row in rows) {
      expect(_values(row), ['APM', null, null, null]);
      expect(row['review'], isNotEmpty);
    }
  });

  test('인접 주문의 중복은 뒤 사진에만 표시하고 한 줄이나 다른 소매처는 유지한다', () {
    const text = '디오트 2층 A20 아침\n디오트 2층 A21 저녁';
    final a = _read(text, source: '사진 1');
    final b = _read(text, source: '사진 2');
    flagOverlappingScreens(a, [b.first]);
    expect(b.first['overlap'], isNull);
    a.first['retailer'] = '봄';
    b.first['retailer'] = '여름';
    flagOverlappingScreens(a, b);
    expect(b.last['overlap'], isNull);
    b.first['retailer'] = '봄';
    flagOverlappingScreens(a, b);
    expect(b, hasLength(2));
    expect(
      b.every((r) => r['overlap'] == true && r['review'].isNotEmpty),
      isTrue,
    );
    expect(a.every((r) => r['overlap'] == null), isTrue);
  });
}
