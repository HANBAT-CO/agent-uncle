import 'dart:math' as math;

import 'address.dart' show stripClosing;

const _labels = {'market': '상가', 'floor': '층', 'unit': '호수', 'vendor': '상호'};
const orderColumnHeaders = {
  '상가': 'market',
  '상가명': 'market',
  '시장': 'market',
  '시장명': 'market',
  '건물': 'market',
  '건물명': 'market',
  '동대문상가': 'market',
  '층': 'floor',
  '층수': 'floor',
  '층명': 'floor',
  '호수': 'unit',
  '호': 'unit',
  '호실': 'unit',
  '매장번호': 'unit',
  '상호': 'vendor',
  '상호명': 'vendor',
  '도매처': 'vendor',
  '도매처명': 'vendor',
  '매장명': 'vendor',
  '거래처명': 'vendor',
  '업체명': 'vendor',
  '소매명': 'retailer',
  '소매처': 'retailer',
  '소매처명': 'retailer',
  '소매상호': 'retailer',
  '소매상호명': 'retailer',
  '소매가게명': 'retailer',
};
final _other = RegExp(
  r'^(결제|결재|결제방법|결제수단|결제금액|금액|합계|수량|상품명|품명|단가|비고|메모|번호|순번|내용|주문|전화번호|색상|사이즈|no)$',
);
final _ui = RegExp(
  r'^(sheet\d+|excel|microsoftexcel|셀스타일|수식|데이터|삽입|페이지레이아웃|조건부서식|표서식|자동합계|홈|보기|검토|fx)$',
);
final _skip = RegExp(
  r'^(총합계|합계|소계|총계|합산|메모|비고|결제|결재|정산|총액|합계금액)(?:[:：0-9₩(]|금액|완료|내역|$)',
);
final _blank = RegExp(r'^(미기재|미입력|미정|없음|공란|미확인|해당없음|n/a|[-–—.]+)$');
final _payment = RegExp(
  r'^(현금|카드|선결제|후결제|계좌이체|이체|송금|입금|완납|미결제|미수|완료|외상|선불|후불|[₩]?[\d,]+원)$',
);

/// 소매처로 표시된 칸만 허용한다. 연락처·계좌나 인사말은 이름에 붙이지 않는다.
String? orderRetailerName(String? raw) {
  if (raw == null ||
      raw.length > 100 ||
      raw.contains(
        RegExp(
          r'[\x00-\x1f\u2028\u2029@=]|계좌|입금자|연락처|전화번호|주민등록|\d{3}[- ]\d{3,4}[- ]\d{4}|\d{9,}',
        ),
      )) {
    return null;
  }
  final name = stripClosing(raw);
  final key = name.toLowerCase().replaceAll(RegExp(r'\s'), '');
  if (_blank.hasMatch(key) ||
      _payment.hasMatch(key) ||
      _skip.hasMatch(key) ||
      RegExp(r'^[₩\d,]+(?:만)?원?$').hasMatch(key) ||
      !name.contains(RegExp(r'\p{L}', unicode: true))) {
    return null;
  }
  return name;
}

class _Cell {
  final String text;
  final int? scanIndex;
  final double x, y, h;
  _Cell(Map<String, dynamic> line)
    : scanIndex = line['scanIndex'] as int?,
      text = (line['text'] ?? '').toString().trim(),
      x = _num(line['x']) + _num(line['w']) / 2,
      h = _num(line['h']),
      y = _num(line['y']) + _num(line['h']) / 2;
  static double _num(dynamic v) => v is num ? v.toDouble() : 0.0;
  String get key => text.toLowerCase().replaceAll(RegExp(r'[\s.:：▼▽▾↑↓]'), '');
  String? get field => orderColumnHeaders[key];
  bool get header => field != null || _other.hasMatch(key);
}

List<List<_Cell>> _bands(List<Map<String, dynamic>> lines) {
  final cells = lines.map(_Cell.new).where((c) => c.text.isNotEmpty).toList()
    ..sort((a, b) => a.y.compareTo(b.y));
  final bands = <List<_Cell>>[];
  for (final c in cells) {
    if (bands.isEmpty ||
        c.y - bands.last.first.y >
            math.max(.003, .55 * math.max(c.h, bands.last.first.h))) {
      bands.add([]);
    }
    bands.last.add(c);
  }
  for (final band in bands) {
    band.sort((a, b) => a.x.compareTo(b.x));
  }
  return bands;
}

bool _headerRow(List<_Cell> band) =>
    band.any((c) => c.field != null) && band.where((c) => c.header).length >= 2;

bool isExcelScreen(List<Map<String, dynamic>> lines) {
  final bands = _bands(lines);
  final ui = bands
      .expand((b) => b)
      .map((c) => c.key)
      .where(_ui.hasMatch)
      .toSet();
  if (ui.contains('excel') ||
      ui.contains('microsoftexcel') ||
      ui.any((k) => k.startsWith('sheet') || k == '셀스타일') ||
      ui.length >= 2) {
    return true;
  }
  for (final band in bands.where(_headerRow)) {
    final fields = band.map((c) => c.field).whereType<String>().toList();
    if (fields.toSet().length >= 3 ||
        (fields.contains('vendor') &&
            band.where((c) => c.header).length >= 3) ||
        (fields.length > fields.toSet().length &&
            band.any((c) => _other.hasMatch(c.key)))) {
      return true;
    }
  }
  return false;
}

({List<Map<String, dynamic>> rows, List<String> notes}) parseExcelScreen(
  List<Map<String, dynamic>> lines,
  String source,
) {
  final rows = <Map<String, dynamic>>[];
  final notes = <String>{};
  final bands = _bands(lines);
  var headers = <_Cell>[];
  final blocks = <Map<String, _Cell>>[];
  int table = 0;
  for (final (i, band) in bands.indexed) {
    if (_headerRow(band)) {
      table++;
      blocks.clear();
      // Keep unrelated column headings as boundaries, including memo/payment.
      headers = band.where((c) => !_ui.hasMatch(c.key)).toList();
      var block = <String, _Cell>{};
      void finish() {
        if (block.isEmpty) return;
        final missing = _labels.keys.where((k) => !block.containsKey(k));
        if (missing.isEmpty) {
          blocks.add(block);
        } else {
          notes.add(
            '표 $table에서 ${missing.map((k) => _labels[k]).join('·')} 열을 확인할 수 없어 제외했습니다.',
          );
        }
        block = {};
      }

      for (final c in headers) {
        final field = c.field;
        if (field == null || field == 'retailer') continue;
        if (block.containsKey(field)) finish();
        block[field] = c;
        if (block.length == 4) finish();
      }
      finish();
      continue;
    }
    if (blocks.isEmpty) continue;
    final cells = <_Cell, List<_Cell>>{};
    for (final c in band) {
      if (_ui.hasMatch(c.key) || c.text.startsWith('=')) continue;
      final col = headers.reduce(
        (a, b) => (a.x - c.x).abs() <= (b.x - c.x).abs() ? a : b,
      );
      if (col.field == null) continue;
      final gap = headers
          .where((h) => h != col)
          .map((h) => (h.x - col.x).abs())
          .reduce(math.min);
      if ((c.x - col.x).abs() > gap * .60) continue;
      (cells[col] ??= []).add(c);
    }
    for (final (j, block) in blocks.indexed) {
      final review = <Map<String, String>>[];
      final result = <String, dynamic>{};
      int? unitScanIndex;
      bool summary = false;
      for (final k in _labels.keys) {
        final values = cells[block[k]] ?? const <_Cell>[];
        if (values.any(
          (c) => _skip.hasMatch(c.text.replaceAll(RegExp(r'\s'), '')),
        )) {
          summary = true;
        }
        final value = values.length == 1 ? values.single : null;
        if (value == null ||
            value.header ||
            _blank.hasMatch(value.key) ||
            _payment.hasMatch(value.key)) {
          result[k] = '';
          review.add({
            'field': 'source',
            'reason':
                '${_labels[k]} 칸은 ${values.length > 1 ? '여러 값이 겹쳐' : '값을 확인할 수 없어'} 비웠습니다.',
          });
        } else {
          result[k] = value.text;
          if (k == 'unit') unitScanIndex = value.scanIndex;
        }
      }
      if (summary ||
          ['market', 'floor', 'unit'].every((k) => result[k] == '')) {
        continue;
      }
      if (result['vendor'] == '' &&
          result.values.where((v) => v != '').length < 2) {
        continue;
      }
      // 여러 표가 한 줄에 있으면 어떤 소매처가 어느 표에 속하는지 단정하지 않는다.
      final retailers = headers.where((h) => h.field == 'retailer').toList();
      if (retailers.isNotEmpty) {
        final values = blocks.length == 1 && retailers.length == 1
            ? cells[retailers.single]
            : null;
        final seller =
            values != null && values.length == 1 && !values.single.header
            ? orderRetailerName(values.single.text)
            : null;
        if (seller == null) {
          review.add({'field': 'retailer', 'reason': '소매처 열을 원문에서 확인해 주세요.'});
        } else {
          result['retailer'] = seller;
        }
      }
      rows.add({
        ...result,
        'unitScanIndex': ?unitScanIndex,
        'source_id': source,
        'review': review,
        'location':
            '표 $table, ${j + 1}번째 열 묶음, 화면 ${i + 1}행 (y=${band.first.y.toStringAsFixed(3)})',
      });
    }
  }
  if (table == 0) notes.add('상가·층·호수·상호를 구분할 열 머리글이 없습니다.');
  if (rows.isEmpty && notes.isEmpty) notes.add('표에서 판독 가능한 주문 행을 찾지 못했습니다.');
  return (rows: rows, notes: notes.toList());
}
