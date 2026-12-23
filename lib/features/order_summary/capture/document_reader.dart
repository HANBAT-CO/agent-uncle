import 'dart:typed_data';

import '../market_catalog.dart';
import '../personal_terms.dart';
import 'address.dart';
import 'excel_screen.dart';
import 'screens.dart';
import 'workbook_cells.dart';

/// 붙여넣은 표의 빈 셀과 줄 번호를 보존한다.
Json parseOrderText(String text, String source, PersonalTerms terms) {
  if (text.trim().isEmpty) throw const FormatException('주문 내용을 입력해 주세요.');
  if (text.length > 20000) {
    throw const FormatException('텍스트를 20,000자 이하로 나눠 주세요.');
  }
  final lines = text
      .replaceAll('\uFEFF', '')
      .split(RegExp(r'\r\n?|\n|\u2028|\u2029'));
  final table = <DocumentLine>[];
  for (final (i, line) in lines.indexed) {
    if (line.trim().isEmpty) continue;
    if (line.length > 2000) {
      throw const FormatException('긴 문장은 줄을 나눠서 입력해 주세요.');
    }
    final cells = line.split('\t');
    table.add((
      number: i + 1,
      cells: {
        for (final (j, cell) in cells.indexed)
          if (cell.trim().isNotEmpty) j + 1: cell.trim(),
      },
    ));
  }
  return _document([(name: '', lines: table)], source, terms);
}

Json parseOrderWorkbook(Uint8List bytes, String source, PersonalTerms terms) =>
    _document(visibleOrderSheets(bytes), source, terms);

const _columns = {
  ...orderColumnHeaders,
  '도매': 'vendor',
  '도매상호': 'vendor',
  '도매상호명': 'vendor',
  '도매매장명': 'vendor',
  '소매': 'retailer',
  '주소': 'address',
  '도매처주소': 'address',
  '위치': 'address',
  '층/호수': 'address',
  '동': 'building',
};
final _retailer = RegExp(r'(?:^|[\s,|/])소매(?:처명?|명|상호명?)\s*[:：]\s*(.*?)$');
final _skip = RegExp(r'^(?:합계|소계|총계|총합계|합산|총액|결제|정산|합계금액)(?:\s|[:：₩(]|$)');
final _blank = RegExp(
  r'^(?:미기재|미입력|미정|없음|공란|미확인|해당없음|n/a|[-–—.]+)$',
  caseSensitive: false,
);
final _money = RegExp(r'^(?:₩[\d,]+|[\d,]+(?:[.．]|(?:만\s*)?원|만))$');
final _contact = RegExp(
  r'(?:계좌|입금자|연락처|전화번호|주민등록|@|\d{3}[- ]\d{3,4}[- ]\d{4}|\d{9,})',
);
final _address = RegExp(
  r'^(?:(.+?)\s+)?((?:지하|지|B)?\s*\d{1,2}(?:층|F)|(?:지하|지|B)\d{1,2})'
  r'(?:\s*[-/ ]?\s*((?:[가-힣A-Za-z]-?)?\d{1,4}(?:-\d{1,4})?)\s*호?)?$',
  caseSensitive: false,
);
final _letter = RegExp(r'\p{L}', unicode: true);

String? _clean(String? raw) {
  if (raw == null) return null;
  final value = normalizeMarketText(raw).trim();
  if (value.isEmpty ||
      value.length > 100 ||
      value.startsWith('=') ||
      value.contains(RegExp(r'[\x00-\x1f\u2028\u2029]')) ||
      _blank.hasMatch(value) ||
      _contact.hasMatch(value) ||
      _money.hasMatch(value)) {
    return null;
  }
  return value;
}

Map<String, int>? _header(DocumentLine line) {
  final fields = <String, int>{};
  var duplicate = false;
  for (final cell in line.cells.entries) {
    final key = cell.value.replaceAll(RegExp(r'[\s.:：▼▽▾↑↓]'), '');
    final field = _columns[key];
    if (field == null) continue;
    if (fields.containsKey(field)) duplicate = true;
    fields[field] = cell.key;
  }
  if (fields.length < 2 ||
      !fields.keys.any(
        (f) => const ['market', 'address', 'floor', 'unit'].contains(f),
      )) {
    return null;
  }
  return duplicate ? {} : fields;
}

Json? _tableRow(
  DocumentLine line,
  Map<String, int> header,
  String source,
  String? retailer,
  PersonalTerms terms,
) {
  String? raw(String field) => line.cells[header[field]];
  if (line.cells.isEmpty || _skip.hasMatch(line.cells.values.first)) {
    return null;
  }
  final data = <String, dynamic>{
    'source_id': source,
    'review': <Json>[],
    for (final k in ['market', 'floor', 'unit', 'vendor', 'building'])
      k: _clean(raw(k)),
    'retailer': header.containsKey('retailer')
        ? orderRetailerName(raw('retailer'))
        : retailer,
  };
  if (_skip.hasMatch(data['market'] ?? '') ||
      _skip.hasMatch(data['vendor'] ?? '')) {
    return null;
  }
  if (data['vendor'] is String &&
      !(data['vendor'] as String).contains(_letter)) {
    data['vendor'] = null;
  }
  final address = _clean(raw('address'));
  if (address != null) {
    final parts = _address.firstMatch(address.replaceAll('/', ' '));
    if (parts != null) {
      data['market'] ??= parts[1];
      data['floor'] ??= parts[2];
      data['unit'] ??= parts[3];
    } else {
      data['review'].add({
        'field': 'address',
        'reason': '주소를 확인해 주세요. 원문 $address',
      });
    }
  }
  // 금액이나 인사말 한 칸만으로 주문을 만들지 않는다.
  final fields = [
    'market',
    'floor',
    'unit',
  ].where((k) => data[k] != null).length;
  if (address == null &&
      (fields == 0 || fields == 1 && data['vendor'] == null)) {
    return null;
  }
  if (header.containsKey('retailer') && data['retailer'] == null) {
    data['review'].add({'field': 'retailer', 'reason': '소매처 칸을 확인해 주세요.'});
  }
  return normalizeOrderFields(data, terms);
}

/// 본문은 사용자가 직접 선택했으므로 앱 메뉴 확인을 생략하고 캡처와 같은
/// 문장·주소 처리 규칙을 쓴다. 소매처는 명시적인 표기가 있을 때만 연결한다.
List<Json> _messages(
  List<DocumentLine> lines,
  String source,
  PersonalTerms terms,
  Set<String> notes,
  String location,
) {
  if (lines.length > 2500) throw const FormatException('텍스트의 줄 수를 줄여 주세요.');
  final labels = <String?>[];
  final boxes = <Json>[];
  String? current;
  for (final (i, line) in lines.indexed) {
    var content = normalizeMarketText(line.cells.values.join(' '));
    if (content.length > 2000) {
      throw const FormatException('주문 한 줄이 너무 길어요. 내용을 나눠 주세요.');
    }
    final tag = _retailer.firstMatch(content);
    var retailer = current;
    if (tag != null) {
      retailer = orderRetailerName(tag[1]);
      content = content.substring(0, tag.start).trim();
      if (content.isEmpty) current = retailer;
    }
    labels.add(retailer);
    content = content.replaceAll(RegExp(r'층\s*/\s*(?=[가-힣A-Za-z0-9])'), '층 ');
    boxes.add({'text': content, 'x': 0.0, 'y': i * .03, 'h': .02});
  }
  final result = parseScreen(
    {
      'bubble': true,
      'scans': [boxes],
    },
    source,
    terms: terms,
  );
  final rows = (result['rows'] as List).cast<Json>();
  if (rows.isNotEmpty) notes.addAll((result['notes'] as List).cast<String>());
  for (final row in rows) {
    final index = row.remove('index') as int;
    row['retailer'] = labels[index];
    row['location'] = '$location ${lines[index].number}행';
    row.remove('unitScanIndex');
    row.remove('alternatives');
  }
  return rows;
}

Json _document(List<OrderSheet> sheets, String source, PersonalTerms terms) {
  final rows = <Json>[];
  final notes = <String>{};
  final text = sheets.length == 1 && sheets.first.name.isEmpty;
  for (final sheet in sheets) {
    final location = text ? '텍스트' : sheet.name;
    Map<String, int>? header;
    String? retailer;
    final messages = <DocumentLine>[];
    final before = rows.length;
    void flush() {
      if (messages.isEmpty) return;
      rows.addAll(_messages(messages, source, terms, notes, location));
      messages.clear();
    }

    for (final line in sheet.lines) {
      final fields = _header(line);
      if (fields != null) {
        flush();
        header = fields;
        if (fields.isEmpty) {
          notes.add(
            '$location ${line.number}행에 같은 제목이 여러 번 나와요. 한 표씩 선택해 주세요.',
          );
        }
        continue;
      }
      if (header == null) {
        if (line.cells.length == 1) {
          final tag = _retailer.firstMatch(line.cells.values.single);
          if (tag != null && tag.start == 0) {
            retailer = orderRetailerName(tag[1]);
          }
        }
        messages.add(line);
      } else if (header.isNotEmpty) {
        final row = _tableRow(line, header, source, retailer, terms);
        if (row != null) {
          row['location'] = '$location ${line.number}행';
          rows.add(row);
        }
      }
    }
    flush();
    if (rows.length == before) {
      notes.add('$location에서 주문을 찾지 못했어요. 상가·도매처·층수·호수와 표의 열 제목을 확인해 주세요.');
    }
    if (rows.length > 1000) {
      throw const FormatException('주문을 한 번에 1,000건 이하로 나눠 주세요.');
    }
  }
  return {
    'kind': text ? 'text' : 'workbook',
    'rows': rows,
    'notes': notes.toList(),
  };
}
