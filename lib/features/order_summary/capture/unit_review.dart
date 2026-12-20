import '../personal_terms.dart';
import 'address.dart';
import 'screens.dart';

typedef UnitReader =
    Future<List<dynamic>> Function(List<Map<String, double>> regions);

// iOS와 같은 사진별 상한이다. 나머지는 원래 확인 표시를 유지한다.
const _limit = 12;
final _unit = RegExp(r'^[1Iil]-\d{1,4}$');
final _token = RegExp(
  r'(?<![A-Za-z0-9-])[1Iil]-\d{1,4}(?![A-Za-z0-9-]|[.,]\d|\s*(?:만\s*)?원(?=\s|$|[.,]))',
);

Map<String, double>? _region(Json line) {
  final box = <String, double>{};
  for (final key in ['x', 'y', 'w', 'h']) {
    final n = line[key];
    if (n is! num || !n.isFinite || n < 0) return null;
    box[key] = n.toDouble();
  }
  if (box['w']! <= 0 ||
      box['h']! <= 0 ||
      box['h']! > .10 ||
      box['x']! + box['w']! > 1 ||
      box['y']! + box['h']! > 1) {
    return null;
  }
  return box;
}

// 영역 안에 후보가 여럿이거나 다른 번호가 보이면 어느 쪽도 선택하지 않는다.
String? _readUnit(Object? lines) {
  if (lines is! List || lines.isEmpty || lines.length > 8) return null;
  String? value;
  for (final line in lines) {
    if (line is! String || line.length > 2000) return null;
    for (final match in _token.allMatches(line)) {
      if (value != null) return null;
      value = match[0];
    }
  }
  return value;
}

String? _proposal(Object? passes, String original) {
  if (passes is! List || passes.length != 2) return null;
  final a = _readUnit(passes[0]);
  if (a == null ||
      a != _readUnit(passes[1]) ||
      a.substring(1) != original.substring(1) ||
      a.toUpperCase() == original.toUpperCase()) {
    return null;
  }
  return a;
}

/// 원본에서 호수 첫 글자만 바꾼 복사본을 같은 사전으로 검증한다.
/// 재판독된 줄의 상호, 다른 주소, 금액 등은 주문서로 가져오지 않는다.
bool _isolatedChange(
  Json page,
  Json parsed,
  List<Json> rows,
  int index,
  String candidate,
  PersonalTerms terms,
) {
  final row = rows[index];
  final scans = page['scans'] as List;
  final base = List<Json>.of((scans.first as List).cast<Json>());
  final scan = row['unitScanIndex'] as int;
  final line = base[scan];
  base[scan] = {
    ...line,
    'text': (line['text'] as String).replaceFirst(_token, candidate),
  };
  final check = parseScreen(
    {
      ...page,
      'scans': [base, ...scans.skip(1)],
    },
    row['source_id'],
    terms: terms,
  );
  final revised = (check['rows'] as List).cast<Json>();
  if (check['kind'] != parsed['kind'] || revised.length != rows.length) {
    return false;
  }
  for (final (i, prior) in rows.indexed) {
    for (final key in [
      'unitScanIndex',
      'market',
      'building',
      'floor',
      'vendor',
      'unit',
    ]) {
      final expected = i == index && key == 'unit' ? candidate : prior[key];
      if (revised[i][key] != expected) return false;
    }
  }
  return true;
}

/// 사진 한 장의 의심 영역만 한 번에 요청한다. 후보는 표시용이며 원래 값과
/// 검토 상태를 건드리지 않는다. 추가 판독 실패도 원본 검토를 막지 않는다.
Future<void> suggestUnits(
  Json page,
  Json parsed,
  UnitReader read, {
  PersonalTerms terms = const PersonalTerms(),
}) async {
  final rows = (parsed['rows'] as List).cast<Json>();
  final lines = ((page['scans'] as List).first as List).cast<Json>();
  final targets = <int>[];
  final boxes = <Map<String, double>>[];
  for (final (i, row) in rows.indexed) {
    final unit = row['unit'];
    final scan = row['unitScanIndex'];
    if (unit is! String ||
        !_unit.hasMatch(unit) ||
        row['confirmed'] == true ||
        screenDuplicateKey(row) == null ||
        scan is! int ||
        scan < 0 ||
        scan >= lines.length ||
        !(row['review'] as List).any((r) => r['field'] == 'address')) {
      continue;
    }
    final line = lines[scan];
    if (_readUnit([line['text']]) != unit ||
        rows.any((r) => !identical(r, row) && r['unitScanIndex'] == scan)) {
      continue;
    }
    final box = _region(line);
    if (box == null) continue;
    targets.add(i);
    boxes.add(box);
    if (targets.length == _limit) break;
  }
  if (targets.isEmpty) return;
  try {
    final results = await read(boxes).timeout(const Duration(seconds: 5));
    if (results.length != targets.length) return;
    for (final (n, index) in targets.indexed) {
      final row = rows[index];
      final candidate = _proposal(results[n], row['unit']);
      if (candidate != null &&
          row['confirmed'] != true &&
          _isolatedChange(page, parsed, rows, index, candidate, terms)) {
        row['suggestedUnit'] = candidate;
      }
    }
  } catch (_) {
    // 이전 앱의 채널, 인식 실패 및 시간 초과 시 사용자가 직접 확인한다.
  }
}
