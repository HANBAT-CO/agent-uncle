import 'dart:io';
import 'dart:typed_data';

import 'package:agent_uncle/features/order_summary/capture/address.dart'
    show Json;
import 'package:agent_uncle/features/order_summary/capture/document_reader.dart';
import 'package:agent_uncle/features/order_summary/capture/screens.dart';
import 'package:agent_uncle/features/order_summary/personal_terms.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

const _terms = PersonalTerms();
List<Json> _rows(Json result) => (result['rows'] as List).cast<Json>();
List<Json> _text(String text, [PersonalTerms terms = _terms]) =>
    _rows(parseOrderText(text, '본문 1', terms));
List<Json> _xlsx(Uint8List bytes) =>
    _rows(parseOrderWorkbook(bytes, '원본.xlsx', _terms));

List _visit(Json row) => [
  for (final field in ['market', 'vendor', 'floor', 'unit', 'retailer'])
    row[field],
];

const _header = '''
<row r="1">
  <c r="A1" t="s"><v>0</v></c>
  <c r="B1" t="s"><v>1</v></c>
  <c r="C1" t="s"><v>2</v></c>
  <c r="D1" t="s"><v>3</v></c>
  <c r="E1" t="s"><v>4</v></c>
  <c r="F1" t="s"><v>5</v></c>
</row>
''';
const _data = '''
<row r="3">
  <c r="A3" t="inlineStr"><is><t>뉴</t></is></c>
  <c r="B3" t="s"><v>6</v></c>
  <c r="C3"><v>2.0</v></c>
  <c r="D3" s="1"><v>7</v></c>
  <c r="E3" t="inlineStr"><is><t>가을마켓</t></is></c>
  <c r="F3"><v>110000</v></c>
</row>
''';
Uint8List syntheticOrderBook({
  String first = '$_header$_data',
  String cols = '',
  bool second = false,
}) {
  final zip = Archive();
  void add(String name, String contents) =>
      zip.addFile(ArchiveFile.string('xl/$name', contents));
  add('workbook.xml', '''<workbook xmlns:r="rel"><sheets>
    <sheet name="첫표" r:id="r1"/>
    <sheet name="두번째" r:id="r2" state="${second ? 'visible' : 'hidden'}"/>
  </sheets></workbook>''');
  add('_rels/workbook.xml.rels', '''<Relationships>
    <Relationship Id="r1" Type="http://example.invalid/worksheet" Target="worksheets/sheet1.xml"/>
    <Relationship Id="r2" Type="http://example.invalid/worksheet" Target="/xl/worksheets/sheet2.xml"/>
  </Relationships>''');
  add('sharedStrings.xml', '''<sst>
    <si><t>시장</t></si><si><t>도매처명</t></si><si><t>층수</t></si><si><t>호수</t></si>
    <si><t>소매처명</t></si><si><t>금액</t></si>
    <si><r><t>드루</t></r><r><t>와</t></r><rPh><t>제외</t></rPh></si>
  </sst>''');
  add(
    'styles.xml',
    '''<styleSheet><numFmts><numFmt numFmtId="164" formatCode="000"/></numFmts>
    <cellXfs><xf numFmtId="0"/><xf numFmtId="164"/></cellXfs></styleSheet>''',
  );
  add(
    'worksheets/sheet1.xml',
    '<worksheet>$cols<sheetData>$first</sheetData></worksheet>',
  );
  add(
    'worksheets/sheet2.xml',
    '<worksheet><sheetData>$_header$_data</sheetData></worksheet>',
  );
  return ZipEncoder().encodeBytes(zip);
}

void main() {
  test('엑셀 캡처는 명시적인 소매처 열만 읽고, 빈 열에 비고를 붙이지 않는다', () {
    Json image(List<String> header, List<String> values) {
      final lines = <Json>[
        for (final (i, row) in [header, values].indexed)
          for (final (j, text) in row.indexed)
            if (text.isNotEmpty)
              {
                'text': text,
                'x': .04 + j * .14,
                'w': .08,
                'h': .02,
                'y': .1 + .05 * i,
              },
      ];
      return _rows(
        parseScreen({
          'scans': [lines],
        }, '주문 캡처'),
      ).single;
    }

    for (final at in [0, 3, 4]) {
      final header = ['상가', '도매처명', '층', '호수', '비고']..insert(at, '소매처명');
      final row = ['뉴', '드루와', '2층', 'K07', '은하점']..insert(at, '가을점');
      expect(_visit(image(header, row)), ['누죤', '드루와', '2층', 'K07', '가을점']);
      for (final invalid in ['', '안녕하세요', '110000원', '010-1234-5678']) {
        row[at] = invalid;
        final parsed = image(header, row);
        expect(parsed['retailer'], isNull);
        expect(parsed['review'], isNotEmpty);
      }
    }
    final ambiguous = image(
      ['상가', '도매처명', '층', '호수', '소매처', '소매처'],
      ['뉴', '드루와', '2층', 'K07', '가을점', '여름점'],
    );
    expect(ambiguous['retailer'], isNull);
    expect(ambiguous['review'], isNotEmpty);
  });
  test('카톡 붙여넣기, 지하층과 호수 앞자리 및 소매처 범위', () {
    final rows = _text(
      '안녕하세요!\n소매처명: 은하점\n뉴 2층 K07 드루와 11. 감사합니다\n'
      '디오트 지하1층 D09 니고 소매처: 겨울\n디오트 3층 D09 디핑\n오늘 이렇게 부탁드릴게요 감사합니다!',
    );
    expect(rows, hasLength(3));
    expect(_visit(rows[0]), ['누죤', '드루와', '2층', 'K07', '은하점']);
    expect(_visit(rows[1]), ['디오트', '니고', '지하1층', 'D09', '겨울']);
    expect(_visit(rows[2]), ['디오트', '디핑', '3층', 'D09', '은하점']);
    expect(rows[0]['review'], isEmpty);
    expect(rows[0]['location'], '텍스트 3행');
    expect(rows[0]['source_id'], '본문 1');
    expect(rows[0].keys, isNot(contains('unitScanIndex')));
  });
  test('문장에 있는 금액과 인사는 주문으로 만들지 않는다', () {
    expect(_text('11.\n금액 110000원\n감사합니다'), isEmpty);
    final row = _text('뉴 2층 11. 드루와').single;
    expect(row['unit'], isNull);
    expect(row['review'], isNotEmpty);
    expect(_text('청평화/3층/나7/리본').single['unit'], '나7');
  });
  test('붙여넣은 열 순서와 빈 열, 개인 사전, 반복 행 유지', () {
    final terms = PersonalTerms.from([
      PersonalTerm(PersonalTermKind.market, '별관옆', '디오트'),
      PersonalTerm(PersonalTermKind.vendor, '드루', '드루와'),
    ]);
    final rows = _text(
      '소매처\t호실\t시장\t도매처\t비고\t층수\r\n'
      '조각집\t007\t별관옆\t드루\t감사합니다\tB1\r\n'
      '조각집\t007\t별관옆\t드루\t감사합니다\tB1\r\n'
      '\tE24\t디오트\t\t드루와\t2층',
      terms,
    );
    expect(rows, hasLength(3));
    expect(_visit(rows.first), ['디오트', '드루와', '지하1층', '007', '조각집']);
    expect(rows.first['review'], isNotEmpty);
    expect(_visit(rows.last), ['디오트', null, '2층', 'E24', null]);
    expect(rows.last['review'], isNotEmpty);
  });
  test('시장과 주소 결합, 합계와 금액 열 무시', () {
    final rows = _text(
      '도매처\t주소\t소매처\t금액\n'
      '바잉\t디오트 지하1층 J29\t초록\t11.\n'
      '합계\t\t\t110000',
    );
    expect(_visit(rows.single), ['디오트', '바잉', '지하1층', 'J29', '초록']);
    expect(rows.single['review'], isEmpty);
  });
  test('엑셀 공유 문자열과 숫자 서식, 숨긴 시트 구분', () {
    final row = _xlsx(syntheticOrderBook()).single;
    expect(_visit(row), ['누죤', '드루와', '2층', '007', '가을마켓']);
    expect(row['location'], '첫표 3행');
    expect(row['source_id'], '원본.xlsx');
    expect(row['review'], isEmpty);
    expect(row.toString(), isNot(contains('110000')));
    final rows = _xlsx(syntheticOrderBook(second: true));
    expect(rows.map((r) => r['location']), ['첫표 3행', '두번째 3행']);
  });
  test('숨긴 행·열과 수식 결과는 근거로 쓰지 않는다', () {
    final hidden = _data
        .replaceAll('3"', '2"')
        .replaceFirst('<row ', '<row hidden="1" ');
    final formula = _data.replaceFirst('<v>6</v>', '<f>1+5</f><v>6</v>');
    final rows = _xlsx(
      syntheticOrderBook(
        first: '$_header$hidden$formula',
        cols: '<cols><col min="5" max="5" hidden="true"/></cols>',
      ),
    );
    expect(_visit(rows.single), ['누죤', null, '2층', '007', null]);
    expect(rows.single['review'], isNotEmpty);
  });
  test('기존 합성 XLSX에도 주소 보완이 필요한 주문을 남긴다', () {
    final rows = _xlsx(
      File('test/fixtures/synthetic-order.xlsx').readAsBytesSync(),
    );
    expect(rows.first['vendor'], '시험상점');
    expect(rows.first['review'], isNotEmpty);
    expect(rows.first['unit'], isNull);
  });
  test('100건을 표로 붙여넣거나 XLSX로 열면 다섯 필드와 행 순서가 같다', () {
    final table = StringBuffer('시장\t도매처명\t층수\t호수\t소매처명\t금액\n');
    final sheet = StringBuffer(_header);
    final expected = <List<String>>[];
    for (var i = 1; i <= 100; i++) {
      final unit = i.toString().padLeft(3, '0');
      final n = i + 1;
      table.writeln('뉴\t드루와$i\t2층\t$unit\t가을마켓\t110000');
      sheet.write('''<row r="$n">
        <c r="A$n" t="inlineStr"><is><t>뉴</t></is></c>
        <c r="B$n" t="inlineStr"><is><t>드루와$i</t></is></c>
        <c r="C$n"><v>2</v></c><c r="D$n" s="1"><v>$i</v></c>
        <c r="E$n" t="inlineStr"><is><t>가을마켓</t></is></c>
        <c r="F$n"><v>110000</v></c></row>''');
      expected.add(['누죤', '드루와$i', '2층', unit, '가을마켓']);
    }
    expect(_text(table.toString()).map(_visit).toList(), expected);
    final rows = _xlsx(syntheticOrderBook(first: sheet.toString()));
    expect(rows.map(_visit).toList(), expected);
  });
  test('빈 입력, 제한 초과, 손상된 ZIP/XML 거부', () {
    expect(() => _text('  '), throwsFormatException);
    expect(() => _text('가' * 20001), throwsFormatException);
    expect(
      () => _xlsx(Uint8List.fromList([80, 75, 3, 4])),
      throwsFormatException,
    );
    expect(
      () => _xlsx(syntheticOrderBook(first: '<!DOCTYPE workbook>')),
      throwsFormatException,
    );
    expect(
      () => _xlsx(syntheticOrderBook(first: '<row>')),
      throwsFormatException,
    );
    expect(
      () => _xlsx(
        syntheticOrderBook(first: '<row><c t="s"><v>9999</v></c></row>'),
      ),
      throwsFormatException,
    );
    expect(
      () => _xlsx(syntheticOrderBook(first: 'x' * (4 * 1024 * 1024))),
      throwsFormatException,
    );
  });
}
