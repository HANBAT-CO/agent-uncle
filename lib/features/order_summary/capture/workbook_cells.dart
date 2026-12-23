import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

typedef DocumentLine = ({int number, Map<int, String> cells});
typedef OrderSheet = ({String name, List<DocumentLine> lines});

const _tooLarge = FormatException('엑셀 파일이 커요. 필요한 행만 별도 파일로 나눠 주세요.');
const _invalid = FormatException('엑셀 파일을 읽지 못했어요. 암호 없이 XLSX로 다시 저장해 주세요.');

/// 압축 해제 전에 선언 크기와 실제 출력 크기를 각각 제한한다.
/// ZIP 파일명은 메모리 안의 키로만 사용한다.
class _BoundedOutput extends OutputMemoryStream {
  _BoundedOutput(this.limit) : super(size: limit);
  final int limit;

  void _check(int count) {
    if (count < 0 || length + count > limit) throw _invalid;
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _check(count);
    super.writeBackReference(distance, count);
  }
}

class _Parts {
  _Parts(Uint8List bytes) {
    if (bytes.length > 10 * 1024 * 1024) throw _tooLarge;
    if (bytes.length < 22) throw _invalid;
    final zip = ZipDirectory()..read(InputMemoryStream(bytes));
    if (zip.fileHeaders.length > 2000) throw _tooLarge;
    for (final header in zip.fileHeaders) {
      final name = header.filename;
      if (entries.containsKey(name)) throw _invalid;
      entries[name] = header;
    }
  }

  final entries = <String, ZipFileHeader>{};
  int _bytes = 0;
  int _nodes = 0;

  XmlElement read(String path) {
    final entry = entries[path];
    final file = entry?.file;
    if (entry == null ||
        file == null ||
        file.filename != path ||
        entry.generalPurposeBitFlag.isOdd ||
        file.flags.isOdd ||
        !const [0, 8].contains(entry.compressionMethod)) {
      throw _invalid;
    }
    final size = entry.uncompressedSize;
    _bytes += size;
    if (size < 1 || size > 4 * 1024 * 1024 || _bytes > 12 * 1024 * 1024) {
      throw _tooLarge;
    }
    final raw = file.getRawContent();
    final bytes = entry.compressionMethod == 8
        ? Inflate(raw, output: _BoundedOutput(size)).getBytes()
        : raw;
    if (bytes.length != size || getCrc32(bytes) != entry.crc32) throw _invalid;
    final xml = utf8.decode(bytes);
    if (xml.contains('<!DOCTYPE') || xml.contains('<!ENTITY')) throw _invalid;
    int depth = 0;
    final events = parseEvents(
      xml,
      validateDocument: true,
      validateNesting: true,
    );
    final bounded = events.map((e) {
      if (++_nodes > 160000) throw _tooLarge;
      if (e is XmlStartElementEvent && !e.isSelfClosing && ++depth > 64) {
        throw _tooLarge;
      }
      if (e is XmlEndElementEvent) depth--;
      return e;
    });
    return const XmlNodeDecoder()
        .convert(bounded.toList())
        .whereType<XmlElement>()
        .single;
  }
}

extension on XmlElement {
  String? attr(String key) =>
      attributes.where((a) => a.name.local == key).firstOrNull?.value;
  Iterable<XmlElement> childrenNamed(String key) =>
      childElements.where((e) => e.name.local == key);
  bool get hidden => const ['true', '1'].contains(attr('hidden'));

  // 서식이 섞인 문자열은 <r><t> 조각만 이어 붙인다. 발음 안내는 제외한다.
  String get literal => childElements
      .expand(
        (e) => switch (e.name.local) {
          'r' => e.childrenNamed('t'),
          't' => [e],
          _ => const <XmlElement>[],
        },
      )
      .map((e) => e.innerText)
      .join();
}

int _column(String letters) {
  int value = 0;
  for (final n in letters.codeUnits) {
    value = value * 26 + n - 64;
  }
  if (value > 16384) throw _invalid;
  return value;
}

/// 숫자 7에 000 서식이 적용됐으면 화면의 007을 보존한다.
List<int> _widths(_Parts zip) {
  const path = 'xl/styles.xml';
  if (!zip.entries.containsKey(path)) return [];
  final styles = zip.read(path);
  final formats = <String, int>{};
  for (final fmt in styles.findAllElements('numFmt', namespaceUri: '*')) {
    final code = fmt.attr('formatCode') ?? '';
    if (RegExp(r'^0{2,12}$').hasMatch(code)) {
      formats[fmt.attr('numFmtId')!] = code.length;
    }
  }
  return [
    for (final list in styles.childrenNamed('cellXfs'))
      for (final xf in list.childrenNamed('xf'))
        formats[xf.attr('numFmtId')] ?? 0,
  ];
}

String _cell(XmlElement cell, List<String> shared, List<int> widths) {
  if (cell.childrenNamed('f').isNotEmpty) return '';
  final value = cell.childrenNamed('v').firstOrNull?.innerText.trim() ?? '';
  switch (cell.attr('t')) {
    case 's':
      return shared[int.parse(value)];
    case 'inlineStr':
      return cell.childrenNamed('is').firstOrNull?.literal ?? '';
    case 'str':
      return value;
    case null:
    case 'n':
      final index = int.tryParse(cell.attr('s') ?? '0') ?? 0;
      if (RegExp(r'^\d{1,12}(?:\.0+)?$').hasMatch(value)) {
        final width = index >= 0 && index < widths.length ? widths[index] : 0;
        return value.split('.').first.padLeft(width, '0');
      }
      return value;
    default:
      return '';
  }
}

List<OrderSheet> _sheets(_Parts zip) {
  final paths = <String, String>{};
  final rels = zip.read('xl/_rels/workbook.xml.rels');
  for (final rel in rels.childrenNamed('Relationship')) {
    if (rel.attr('TargetMode') == 'External' ||
        !(rel.attr('Type') ?? '').endsWith('/worksheet')) {
      continue;
    }
    final target = rel.attr('Target')!;
    final path = target.startsWith('/') ? target.substring(1) : 'xl/$target';
    if (!RegExp(r'^xl/worksheets/[^/\\]+\.xml$').hasMatch(path)) throw _invalid;
    paths[rel.attr('Id')!] = path;
  }
  const strings = 'xl/sharedStrings.xml';
  final shared = <String>[
    if (zip.entries.containsKey(strings))
      for (final si in zip.read(strings).childrenNamed('si')) si.literal,
  ];
  final widths = _widths(zip);
  final result = <OrderSheet>[];
  int count = 0, chars = 0;
  final cellRef = RegExp(r'^([A-Z]{1,3})([1-9]\d{0,6})$');
  final book = zip.read('xl/workbook.xml');
  for (final sheet in book.findAllElements('sheet', namespaceUri: '*')) {
    if ((sheet.attr('state') ?? 'visible') != 'visible') continue;
    final path = paths[sheet.attr('id')];
    if (path == null) continue;
    if (result.length >= 50) throw _tooLarge;
    final xml = zip.read(path);
    final hidden = <(int, int)>[];
    for (final col
        in xml
            .findAllElements('col', namespaceUri: '*')
            .where((c) => c.hidden)) {
      if (hidden.length >= 256) throw _tooLarge;
      hidden.add((int.parse(col.attr('min')!), int.parse(col.attr('max')!)));
    }
    final lines = <DocumentLine>[];
    final data = xml.childrenNamed('sheetData').single;
    int last = 0;
    for (final row in data.childrenNamed('row')) {
      final number = int.tryParse(row.attr('r') ?? '') ?? last + 1;
      if (number <= last) throw _invalid;
      last = number;
      if (row.hidden) continue;
      final cells = <int, String>{};
      int column = 0;
      for (final cell in row.childrenNamed('c')) {
        final ref = cell.attr('r');
        if (ref != null) {
          final match = cellRef.firstMatch(ref);
          if (match == null || int.parse(match[2]!) != number) throw _invalid;
          column = _column(match[1]!);
        } else {
          column++;
        }
        if (hidden.any((range) => range.$1 <= column && column <= range.$2)) {
          continue;
        }
        final value = _cell(cell, shared, widths).trim();
        if (value.isEmpty) continue;
        chars += value.length;
        if (++count > 3000 || chars > 100000) throw _tooLarge;
        if (cells.containsKey(column)) throw _invalid;
        cells[column] = value;
      }
      if (cells.isNotEmpty) lines.add((number: number, cells: cells));
    }
    final name = sheet.attr('name')!;
    if (name.isEmpty ||
        name.length > 64 ||
        name.contains(RegExp(r'[\r\n\t]'))) {
      throw _invalid;
    }
    result.add((name: name, lines: lines));
  }
  if (!result.any((s) => s.lines.isNotEmpty)) throw _invalid;
  return result;
}

/// 표시된 셀만 읽는다. 외부 연결과 수식은 열거나 실행하지 않는다.
List<OrderSheet> visibleOrderSheets(Uint8List bytes) {
  try {
    return _sheets(_Parts(bytes));
  } catch (error) {
    if (identical(error, _tooLarge)) throw _tooLarge;
    throw _invalid;
  }
}
