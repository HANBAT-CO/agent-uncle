import 'dart:math' as math;

import '../market_catalog.dart';
import '../personal_terms.dart';
import 'address.dart';
import 'excel_screen.dart';
import 'retailer_heading.dart';

/// All boxes use a top-left origin, normalized to the visible selection.
/// Small screenshots have additional readings. Never create new rows from these.
String _fold(String s) => s.toUpperCase().replaceAll(RegExp(r'\s+'), '');
double _n(Json r, String k) => (r[k] as num?)?.toDouble() ?? 0;
String _text(Json a) => (a['text'] ?? '').toString().trim();
double _cy(Json a) => _n(a, 'y') + _n(a, 'h') / 2;
bool _next(Json a, Json b) {
  final h = math.max(_n(a, 'h'), _n(b, 'h'));
  final dy = _cy(b) - _cy(a);
  return h > 0 &&
      dy > .50 * h &&
      dy < 1.85 * h &&
      (_n(a, 'x') - _n(b, 'x')).abs() < .040;
}

Json? _overlap(Json a, List<Json> scan) {
  final candidates = scan.where((b) {
    final h = math.max(_n(a, 'h'), _n(b, 'h'));
    final left = math.max(_n(a, 'x'), _n(b, 'x'));
    final right = math.min(_n(a, 'x') + _n(a, 'w'), _n(b, 'x') + _n(b, 'w'));
    return h > 0 &&
        (_cy(a) - _cy(b)).abs() < h * .5 &&
        right - left > .62 * math.max(_n(a, 'w'), _n(b, 'w'));
  }).toList();
  return candidates.length == 1 ? candidates.single : null;
}

Json _vote(Json anchor, List<List<Json>> rest) {
  final guesses = <String, List<String>>{};
  for (final row in [anchor, for (final s in rest) _overlap(anchor, s)]) {
    if (row == null || _text(row).isEmpty) continue;
    guesses.putIfAbsent(_fold(_text(row)), () => []).add(_text(row));
  }
  String chosen = _text(anchor);
  for (final group in guesses.values) {
    if (group.length > (rest.length + 1) / 2) chosen = group.first;
  }
  return {...anchor, 'text': chosen, if (guesses.length > 1) 'disagree': true};
}

final _preview = RegExp(r'채팅방[,，]?\s*참여자|채팅방\s*검색|친구[·,]?\s*채팅방');
final _message = RegExp(r'메시지\s*입력|전체\s*보기|카카오톡|카톡|오[전후]\s*\d{1,2}[:：]\d{2}');
final _skip = RegExp(
  r'안\s*(?:가|오|들러|들리|해).{0,5}(?:되|돼)|가지\s*마|방문\s*불필요|패스해|빼\s*주',
);
final _badName = RegExp(
  r'^(?:이름|주문|요청|가능|사진|확인|픽업|배송|부탁|대납|추가|입금|오늘|내일|네|넵|감사|수고|안녕|오전|오후|채팅|전체|카톡|방문|상호|미정)|(?:님|요|니다|주세요|세요|해줘|부탁|감사|원|장)$|[!?@#/:]|\d{4,}|[.]{2,}|…',
);
final _legitUnit = RegExp(
  r'^(?:신관|본관|구관)?(?:[a-zA-Z가-힣]-?)?\d{1,4}(?:-\d{1,4})?$',
);
String? _nonBlank(Object? x) {
  final v = (x ?? '').toString().trim();
  return v.isEmpty ? null : v;
}

void _flag(Json r, String field, String reason) {
  final issues = r['review'] as List;
  if (!issues.any((i) => i['reason'] == reason)) {
    issues.add(<String, String>{'field': field, 'reason': reason});
  }
}

String _normalize(String s) {
  final t = s
      .replaceAll(RegExp(r'[—–ㅡᅳ−‐‑]'), '-')
      .replaceAll(RegExp(r'층\s*층(?=\s*\d+\s*호)'), '층')
      .replaceAllMapped(
        RegExp(r'지하\s*-\s*(\d{1,2})\s*-\s*(?=[A-Za-z가-힣]?\d)'),
        (m) => '지하${m[1]}층 ',
      )
      .replaceAllMapped(
        RegExp(r'지하\s*(\d{1,2})\s*-\s*(?=[A-Za-z가-힣]?\d)'),
        (m) => '지하${m[1]}층 ',
      )
      .replaceAll(RegExp(r'지하\s*-\s*(?=[A-Za-z가-힣]\d)'), '지하 ')
      .replaceAllMapped(
        RegExp(r'지하\s*(\d{1,2})\s+(?=[A-Za-z가-힣]?-?\d)'),
        (m) => '지하${m[1]}층 ',
      )
      .replaceAllMapped(RegExp(r'뉴죤(?=\s*(?:지하|\d))'), (m) => '누죤');
  return t;
}

bool _known(String name) => marketCandidates(name).isNotEmpty;
final _marketBuilding = RegExp(r'^(.+?)\s*([A-Za-z]동|본관|신관|구관)$');

String screenAddress(Json row) =>
    [row['building'], row['floor'], row['unit']].whereType<String>().join(' ');

(String, String, String)? screenDuplicateKey(Json row) {
  if (['market', 'vendor', 'floor', 'unit'].any((k) => row[k] == null)) {
    return null;
  }
  return (row['market'] as String, row['vendor'] as String, screenAddress(row));
}

// 사진이 겹치면 뒤 사진의 해당 행만 검토 대상으로 남긴다.
// 한 줄만 같거나 소매처가 다른 주문은 묶지 않는다. 원본을 지우거나 합치지 않는다.
void flagOverlappingScreens(List<Json> previous, List<Json> incoming) {
  if (previous.length < 2 || incoming.length < 2) return;
  String? location(Json row) {
    final floor = row['floor'] ?? row['floorHint'];
    if (floor == null ||
        row['vendor'] == null ||
        row['market'] == null ||
        row['unit'] == null) {
      return null;
    }
    return [
      row['market'],
      row['building'] ?? '',
      floor,
      row['unit'],
      row['vendor'],
    ].map((v) => _fold(v as String)).join('\u0000');
  }

  bool compatible(Json a, Json b) {
    final left = a['retailer'] ?? a['suggestedRetailer'];
    final right = b['retailer'] ?? b['suggestedRetailer'];
    return left == null || right == null || _fold(left) == _fold(right);
  }

  final pairs = <(String, String), List<int>>{};
  void scan(List<Json> rows, void Function(int, (String, String)) visit) {
    String? last;
    for (final (i, row) in rows.indexed) {
      final current = location(row);
      if (last != null &&
          current != null &&
          last != current &&
          rows[i - 1]['source_id'] == row['source_id']) {
        visit(i, (last, current));
      }
      last = current;
    }
  }

  scan(previous, (i, pair) => (pairs[pair] ??= []).add(i));
  scan(incoming, (i, pair) {
    for (final j in pairs[pair] ?? const <int>[]) {
      if (previous[j]['source_id'] == incoming[i]['source_id'] ||
          !compatible(previous[j - 1], incoming[i - 1]) ||
          !compatible(previous[j], incoming[i])) {
        continue;
      }
      for (final row in [incoming[i - 1], incoming[i]]) {
        if (row['overlap'] == true) continue;
        row['overlap'] = true;
        _flag(
          row,
          'source',
          '${previous[j]["source_id"]}와 연속된 주문이 겹쳐요. 같은 주문인지 확인해 주세요.',
        );
      }
      break;
    }
  });
}

// Use just one adjacent, non-overlapping box. A dense row with multiple
// candidates, a second bubble or another line must not supply a vendor.
Json? _nameBox(List<Json> lines, int start) {
  final anchor = lines[start];
  final h = _n(anchor, 'h');
  if (h <= 0 || _n(anchor, 'w') <= 0) return null;
  Json? result;
  for (final step in [-1, 1]) {
    for (int i = start + step; i >= 0 && i < lines.length; i += step) {
      final box = lines[i];
      final dy = (_cy(anchor) - _cy(box)).abs();
      if (dy > h * .5) break;
      final height = _n(box, 'h');
      if (result != null ||
          dy > h * .25 ||
          height < h * .75 ||
          height > h * 1.3 ||
          _n(box, 'w') <= 0) {
        return null;
      }
      final gap =
          math.max(_n(anchor, 'x'), _n(box, 'x')) -
          math.min(
            _n(anchor, 'x') + _n(anchor, 'w'),
            _n(box, 'x') + _n(box, 'w'),
          );
      if (gap < 0 ||
          gap > math.min(.04, h * 1.5) ||
          [
            anchor,
            box,
          ].any((b) => _n(b, 'confidence') < .8 || b['disagree'] == true)) {
        return null;
      }
      result = box;
    }
  }
  return result;
}

void _sameLineName(
  Json row,
  List<Json> lines,
  int start,
  AddressReader reader,
) {
  if (row['vendor'] != null || row['location'] != '사진 ${start + 1}행') return;
  final prefix = reader.prefixOfAddress(_text(lines[start]));
  if (prefix == null) return;
  final box = prefix.isEmpty ? _nameBox(lines, start) : null;
  if (prefix.isEmpty && box == null) return;
  final name = box != null ? _text(box) : prefix;
  if (!RegExp(r'^[가-힣a-zA-Z]{2,16}$').hasMatch(name) ||
      _badName.hasMatch(name) ||
      stripClosing(name) != name ||
      _known(name) ||
      RegExp(r'^(?:삼촌|사장|여기|그리고|이번|저희|가게|카카오톡|신규|소매|도매|거래처)').hasMatch(name)) {
    return;
  }
  row['vendor'] = name;
  (row['review'] as List).removeWhere((m) => m['field'] == 'vendor');
  _flag(
    row,
    'vendor',
    box == null
        ? '주소 앞의 이름이 도매처명인지 확인해 주세요.'
        : '같은 줄에서 따로 읽힌 이름이 도매처명인지 확인해 주세요.',
  );
}

/// 캡처·본문·엑셀에서 열을 구분한 뒤 같은 상가 사전과 검토 기준을 적용한다.
Json normalizeOrderFields(Json row, PersonalTerms terms, {String? heading}) {
  for (final k in ['market', 'vendor', 'floor', 'unit']) {
    row[k] = _nonBlank(row[k]);
  }
  final f = row['floor'] as String?;
  if (f != null) {
    final match = RegExp(r'^(지하|지|B)?(\d{1,2})(?:층|F)?$').firstMatch(_fold(f));
    if (match != null) {
      row['floor'] = '${match[1] == null ? "" : "지하"}${match[2]}층';
    } else {
      _flag(row, 'address', '층 번호가 명확하지 않습니다. 원문 $f');
      if (f == '외곽' || f == '지하') row['floorHint'] = f;
      row['floor'] = null;
    }
  }
  final unit = (row['unit'] as String?)
      ?.replaceFirst(RegExp(r'\s*호$'), '')
      .trim();
  if (unit != null) {
    if (RegExp(r'^\d+(?:[.．]|만\s*원|원)$').hasMatch(unit)) {
      _flag(row, 'address', '호수 표기가 모호해 비웠습니다. 원문을 확인해 주세요.');
      row['unit'] = null;
    } else {
      if (!_legitUnit.hasMatch(unit)) _flag(row, 'address', '호수 표기를 확인해 주세요.');
      if (RegExp(r'^[1Iil]-\d+').hasMatch(unit)) {
        _flag(row, 'address', '원문 $unit. 숫자 1과 영문 I, 소문자 l을 확인해 주세요.');
      }
      row['unit'] = _nonBlank(unit);
    }
  }
  if (row['market'] != null) {
    final market = row['market'] as String;
    final split = _marketBuilding.firstMatch(market);
    var token = market;
    if (split != null &&
        (_known(split[1]!) || terms.market(split[1]!) != null)) {
      row['building'] = split[2]!.toUpperCase();
      token = split[1]!.trim();
    }
    final hasAddress =
        row['floor'] != null &&
        row['unit'] != null &&
        _legitUnit.hasMatch(row['unit']);
    final common = resolveOrderMarket(token, hasAddress: hasAddress);
    final custom = hasAddress ? terms.market(token) : null;
    final choices = marketCandidates(token);
    final context = choices.contains(heading) ? heading : null;
    row['rawMarket'] = token;
    // 단축명은 전체 주소가 뒤따를 때만 한 개의 별칭 후보를 표시한다.
    // 사용자 사전과 같은 말풍선의 근거를 우선하며 자동 일괄 확인은 막는다.
    final shortcut =
        hasAddress &&
        const {'퀸즈', '디자이너'}.contains(orderMarketKey(token)) &&
        choices.length == 1;
    row['market'] =
        common ?? custom ?? context ?? (shortcut ? choices.single : null);
    if (custom != null && context != null && custom != context) {
      row['market'] = null;
      _flag(row, 'market', '사전과 원문 상가명이 다릅니다.');
    } else if (custom != null && common == null) {
      _flag(row, 'market', '내 사전의 상가 별칭을 적용했습니다.');
    } else if (context != null && common == null) {
      _flag(row, 'market', '같은 말풍선의 제목에서 연결했습니다.');
    }
    if (row['market'] == null) {
      row['marketChoices'] = choices;
      _flag(
        row,
        'market',
        choices.isEmpty
            ? '상가명을 확인해 주세요.'
            : '상가를 골라 주세요. ${choices.join(" · ")}',
      );
    } else if (shortcut) {
      _flag(row, 'market', '원문 $token · 상가 약칭을 확인해 주세요.');
    } else if (isReviewOnlyMarket(row['market'])) {
      _flag(row, 'market', '소매·별도 시설입니다. 방문 대상인지 확인해 주세요.');
    }
  }
  if (row['vendor'] != null) {
    final raw = row['vendor'] as String;
    row['rawVendor'] = raw;
    final custom = terms.vendor(raw);
    final name = custom ?? stripClosing(raw);
    if (custom == null &&
        (name.isEmpty ||
            terms.ignores(raw) ||
            RegExp(r'^(?:주문|픽업|확인|미정|네|넵)$').hasMatch(name))) {
      row['vendor'] = null;
      _flag(row, 'vendor', '상호와 안내 문구를 확인해 주세요.');
    } else {
      row['vendor'] = name;
      if (custom != null) _flag(row, 'vendor', '내 사전의 도매처명을 적용했습니다.');
      if (attachedNumber(name)) {
        _flag(row, 'vendor', '상호에 붙은 숫자가 상호의 일부인지 확인해 주세요.');
      } else if (name == '감사') {
        _flag(row, 'vendor', '감사가 상호인지 인사말인지 확인해 주세요.');
      }
    }
  }
  for (final k in ['market', 'vendor', 'floor', 'unit']) {
    final key = ['floor', 'unit'].contains(k) ? 'address' : k;
    if (row[k] == null &&
        !(row['review'] as List).any((i) => i['field'] == key)) {
      _flag(
        row,
        key,
        '${const {"market": "상가", "vendor": "도매처명", "floor": "층수", "unit": "호수"}[k]} 확인이 필요합니다.',
      );
    }
  }
  return row;
}

// When cropping or masking removes all chrome, require both aligned address
// structure and a pickup cue, or a long run of complete list entries.
bool _messageList(List<Json> lines, AddressReader reader) {
  if (lines.length < 2 ||
      lines.any(
        (l) =>
            RegExp(r'^(결제|메모|상호|도매처명|호수|층수|합계|거래명세서|영수증)$').hasMatch(_text(l)),
      )) {
    return false;
  }
  int addressed = 0, named = 0, requests = 0;
  final bins = <int, int>{};
  for (final l in lines) {
    final text = _normalize(_text(l));
    if (text.length > 250 ||
        text.isEmpty ||
        _n(l, 'w') <= 0 ||
        _n(l, 'h') <= 0) {
      continue;
    }
    final rows = reader.parseLines([
      {...l, 'text': text},
    ], 'candidate').rows;
    if (rows.isEmpty) continue;
    addressed++;
    if (rows.any((r) => r['vendor'] != null)) named++;
    if (RegExp(r'부탁|픽업|들러|다녀|찾아주|챙겨|대납').hasMatch(text)) requests++;
    final x = (_n(l, 'x') * 20).round();
    bins[x] = (bins[x] ?? 0) + 1;
  }
  if (addressed < 2 || !bins.values.any((v) => v >= 2)) return false;
  return requests > 0 ||
      (named >= 3 &&
          named * 2 >= lines.length &&
          bins.values.any((v) => v >= 3));
}

/// The full message parser is not used as a fallback on a spreadsheet.
Json parseScreen(
  Json page,
  String source, {
  PersonalTerms terms = const PersonalTerms(),
}) {
  final reader = AddressReader(terms);
  final scans = (page['scans'] as List)
      .map((s) => (s as List).cast<Json>())
      .toList();
  if (scans.isEmpty || scans.length > 3 || scans.any((s) => s.length > 2500)) {
    throw const FormatException('판독 줄 수를 확인해 주세요.');
  }
  final base = scans.first;
  // 세로 정렬과 표 묶음 처리 후에도 호수를 읽은 원본 영역을 찾을 수 있게 한다.
  final rest = scans.skip(1).toList();
  final lines = <Json>[
    for (final (index, line) in base.indexed)
      {..._vote(line, rest), 'scanIndex': index},
  ]..sort((a, b) => _cy(a).compareTo(_cy(b)));
  final notes = <String>{};
  final rows = <Json>[];
  Json result(String kind) {
    if (rows.isEmpty && notes.isEmpty) notes.add('읽을 수 있는 주문이 없습니다.');
    if (rows.length > 1000) throw const FormatException('행이 너무 많습니다.');
    return {'kind': kind, 'rows': rows, 'notes': notes.toList()};
  }

  if (isExcelScreen(lines)) {
    final parsed = parseExcelScreen(lines, source);
    if (parsed.rows.isEmpty && parsed.notes.length > 1) {
      notes.add('상가·도매처명·층수·호수를 모두 구분할 수 있는 표가 없습니다. 열 제목까지 보이도록 선택해 주세요.');
    } else {
      notes.addAll(parsed.notes);
    }
    for (final r in parsed.rows) {
      if (page['small'] == true || lines.any((l) => l['disagree'] == true)) {
        _flag(r, 'source', '작은 표이거나 확대 결과가 달라 원문을 확인해 주세요.');
      }
      rows.add(normalizeOrderFields(r, terms));
    }
    return result('excel');
  }
  final preview =
      lines.any((l) => _preview.hasMatch(_text(l))) ||
      (lines.any((l) => _text(l).contains('안읽음')) &&
          lines.any((l) => _text(l).contains('즐겨찾기')));
  if (!preview &&
      page['bubble'] != true &&
      !lines.any((l) => _message.hasMatch(_text(l)))) {
    if (!_messageList(lines, reader)) {
      notes.add('카톡이나 엑셀 화면으로 확인되지 않아 보류했습니다. 말풍선 또는 열 제목까지 포함해 주세요.');
      return result('unknown');
    }
    notes.add('화면의 메뉴가 보이지 않아 요청 문구와 주소 배치로 카톡 목록을 추정했습니다. 원본을 확인해 주세요.');
  }
  if (preview) notes.add('채팅 목록의 미리보기입니다. 원문을 열어 확인해 주세요.');
  if (page['small'] == true) notes.add('작은 캡처입니다. 도매처명과 호수를 원문과 대조해 주세요.');
  final clean = <Json>[];
  for (int i = 0; i < lines.length; i++) {
    final s = _text(lines[i]);
    final excluded =
        _skip.hasMatch(s) ||
        (i + 1 < lines.length &&
            _next(lines[i], lines[i + 1]) &&
            _skip.hasMatch(_text(lines[i + 1])));
    if (excluded) notes.add('방문하지 않아도 된다는 문구와 연결된 줄을 보류했습니다.');
    clean.add({...lines[i], 'text': excluded ? '' : _normalize(s)});
  }
  final parsed = reader.parseLines(clean, source);
  notes.addAll(parsed.notes);
  for (final raw in parsed.rows) {
    final start = raw['index'] as int;
    final original = lines[start];
    final parts = (raw['address'] as String).split(' ');
    final unit = parts.removeLast();
    final floor = parts.isEmpty ? null : parts.removeLast();
    final r = <String, dynamic>{
      ...raw,
      'floor': floor,
      'unit': unit,
      'unitScanIndex': original['scanIndex'],
    }..remove('address');
    if (r.remove('holdUnit') == true) r['unit'] = null;
    if (parts.isNotEmpty) {
      _flag(r, 'address', '원문의 ${parts.join(" ")} 표기와 호수를 함께 확인해 주세요.');
    }
    if (_text(original) != _text(clean[start]) &&
        RegExp(r'층\s*층').hasMatch(_text(original))) {
      _flag(r, 'address', '반복된 층 표기를 한 번만 읽었습니다.');
    }
    if (preview) {
      _flag(r, 'source', '미리보기입니다. 대화 원문을 확인해 주세요.');
      // Only a nearby, aligned single name in the same preview, never a batch heading.
      if (r['vendor'] == null &&
          start > 0 &&
          _next(lines[start - 1], original) &&
          (start + 1 == lines.length || !_next(original, lines[start + 1])) &&
          !_text(original).contains(RegExp(r'\.{2,}|…'))) {
        final previous = _text(lines[start - 1]);
        if (RegExp(r'^[가-힣a-zA-Z][가-힣a-zA-Z0-9 ]{1,19}$').hasMatch(previous) &&
            !_badName.hasMatch(previous) &&
            !previous.contains('층') &&
            !_known(previous)) {
          r['vendor'] = previous;
          (r['review'] as List).removeWhere((m) => m['field'] == 'vendor');
          _flag(r, 'vendor', '위 줄의 이름을 연결했습니다. 원문에서 확인해 주세요.');
          if (lines[start - 1]['disagree'] == true) {
            _flag(r, 'vendor', '확대했을 때 상호가 다르게 읽힙니다.');
          }
        }
      }
    }
    String? heading;
    bool sameBubble(Json other) =>
        page['singleBubble'] == true ||
        (other['bubbleId'] != null &&
            other['bubbleId'] == original['bubbleId']);
    if (!preview) {
      _sameLineName(r, clean, start, reader);
      if (start > 0 &&
          sameBubble(lines[start - 1]) &&
          _next(lines[start - 1], original)) {
        final title = RegExp(
          r'^(?:건물 명시|상가|상가명)\s*[:：]\s*(.+)$',
        ).firstMatch(_text(lines[start - 1]));
        if (title != null) {
          heading = resolveOrderMarket(title[1]!, hasAddress: false);
        }
      }
      // 명시적인 말풍선 경계가 없으면 줄을 넘겨 상호를 만들어내지 않는다.
      if (r['vendor'] == null &&
          start + 1 < lines.length &&
          sameBubble(lines[start + 1]) &&
          _next(original, lines[start + 1]) &&
          reader.prefixOfAddress(_text(clean[start])) == '') {
        final name = _text(clean[start + 1]);
        if (!terms.ignores(name) &&
            (terms.vendor(name) != null ||
                (RegExp(r'^[가-힣a-zA-Z]{2,16}$').hasMatch(name) &&
                    !_badName.hasMatch(name) &&
                    stripClosing(name) == name &&
                    !_known(name) &&
                    !RegExp(r'부탁|픽업|대납|입금|챙겨|미송|장끼').hasMatch(name)))) {
          r['vendor'] = name;
          (r['review'] as List).removeWhere((v) => v['field'] == 'vendor');
          _flag(r, 'vendor', '같은 말풍선의 다음 줄에서 연결했습니다.');
        }
      }
    }
    if (original['disagree'] == true) {
      _flag(r, 'source', '확대 전후 판독이 달라 원문 확인이 필요합니다.');
    }
    if (page['small'] == true && r['vendor'] != null) {
      _flag(r, 'source', '작은 글자입니다. 상호와 호수를 확인해 주세요.');
    }
    rows.add(normalizeOrderFields(r, terms, heading: heading));
  }
  if (!preview) suggestRetailerHeadings(lines, rows);
  return result(preview ? 'preview' : 'kakao');
}
