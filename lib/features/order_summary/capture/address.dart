import '../market_catalog.dart';
import '../personal_terms.dart';

typedef Json = Map<String, dynamic>;

/// 사전 키를 정규식 명령으로 해석하지 않는다. 한글 사이 공백과 영문 대소문자는 무시한다.
RegExp _pattern(Iterable<String> custom) {
  final names =
      {
          for (final e in orderMarketAliases.entries) ...[e.key, ...e.value],
          ...orderReviewAliases.keys,
          ...custom,
        }.map(orderMarketKey).where((s) => s.isNotEmpty).toSet().toList()
        ..sort((a, b) => b.length.compareTo(a.length));
  final pattern = names
      .map(
        (s) => s.runes
            .map((r) => RegExp.escape(String.fromCharCode(r)))
            .join(r'\s*'),
      )
      .join('|');
  return RegExp(
    r'(?<market>MARKET)\s*/?\s*(?:(?<building>[A-Z]동|본관|신관|구관)\s*/?\s*)?'
            r'(?:(?<floor>FLOOR)\s*(?<unit>UNIT)|(?<short>B|\d{1,2})(?:\s*-\s*(?<bare>UNIT)|(?<section>[가-힣A-Z])\s*-\s*(?<room>\d{1,4}))|(?<compact>[1-9])\s*(?<sectionUnit>[A-Z]-?\d{2,4})|(?<weak>[1-9])\s+(?<roomOnly>\d{2,4})(?=\s+(?:샘플|픽업|수거|방문|대납)))'
            r'(?:호|\s+호(?![가-힣]))?(?![A-Z0-9])'
        .replaceAll('FLOOR', _floor)
        .replaceAll('UNIT', _unit)
        .replaceAll('MARKET', pattern),
    caseSensitive: false,
    unicode: true,
  );
}

// 같은 상가 패턴으로 시작하는 주소만 처리한다. 날짜와 호수를 혼동하지 않도록
// 슬래시 축약은 괄호 안에 상호가 있거나 호수가 명시된 경우에만 푼다.
final _slashAddress = RegExp(
  r'(?<!\d)(지하\s*|지|B)?([1-9]\d?)\s*/\s*([가-힣A-Za-z]?-?\d{1,4})'
  r'(?=\s*호(?:\s|$)|\s*\((?![월화수목금토일](?:요일)?\s*\))[^()\n]*[가-힣A-Za-z])',
  caseSensitive: false,
);

String _expandAddress(String line) {
  final s = line
      .replaceFirstMapped(
        RegExp(r'^(\d{1,3})(?=[가-힣A-Za-z][^/]*\s*/\s*(?:지하|외곽|\d{1,2}\s*층))'),
        (m) => '${m[1]}. ',
      )
      .replaceFirstMapped(
        RegExp(r'^([가-힣A-Za-z ]+)\s*-\s*(?=[1-9]\d?\s*-\s*[가-힣A-Za-z]?-?\d)'),
        (m) => '${m[1]} ',
      )
      .replaceAllMapped(
        RegExp(r'지하\s*(\d{1,2})(?=[A-Za-z]-?\d)'),
        (m) => '지하${m[1]}층 ',
      )
      .replaceAllMapped(
        RegExp(r'(층|지하)\s*([가-힣A-Za-z])\s+(?=\d{1,4}(?:호|\s|$))'),
        (m) => '${m[1]} ${m[2]}',
      );
  return s.replaceAllMapped(
    _slashAddress,
    (m) => '${m[1] ?? ""}${m[2]}층 ${m[3]}',
  );
}

final _shared = _pattern(const []);
const _unit =
    r'(?:신관|본관|구관)?(?:[A-Z]-?[0-9O]{1,4}|[가-힣]-?\d{1,4}|\d{1,4})(?:-\d{1,3})?';
const _floor =
    r'(?:(?:지하\s*|지\s*|B)?\d{1,2}|지하)\s*(?:층|F(?=\s))|외곽|지하(?=\s|[가-힣]\d)|B\d+(?=\s)|지\d+(?=\s)';
final _ignore = RegExp(
  r'계좌|은행|연락처|전화번호|주민등록|소매명\s*[:：]|소매처\s*[:：]|입금자|문의사항|\d{3}[- ]\d{3,4}[- ]\d{4}|\d{9,}',
);
final _greet = RegExp(
  r'감사(?:합니다|드립니다|해요|해용|요)|고맙습니다|수고하세요|고생하세요|안녕하세요|좋은\s*(?:하루|밤)|오늘\s*(?:이렇게|도|은)|사장님(?=\s|$)|삼촌(?=\s|$)|(?:^|\s)(?:미송|장끼|샘플)(?=\s|만|$)|잘\s*부탁|부탁|대납|픽업|챙겨|찾아주|들러주|수거|쪽으로|플리즈|입고|방문|없어요|내일|는낼|추가요|추가욤',
);
// Only a complete, separate closing phrase may be removed from a name.
// Short ambiguous words such as 감사 remain in the result for review.
final _closing = RegExp(
  r'(?:^|[\s,，]+)(?:고마워요|고맙습니다|감사합니다|감사드립니다|감사해요|수고하세요|고생하세요|안녕하세요|(?:잘\s*)?부탁(?:드립니다|드려요)|(?:잘\s*)?다녀오세요|좋은\s*(?:하루|밤)(?:\s*되세요)?)[\s.,~!♡♥]*$',
);
String stripClosing(String text) {
  var value = text.trim();
  while (true) {
    final next = value.replaceFirst(_closing, '').trim();
    if (next == value) return value;
    value = next;
  }
}

bool attachedNumber(String text) =>
    RegExp(r'[가-힣A-Za-z]\d{1,5}\.(?=\s|$)').hasMatch(text);

// Require one complete address with no trailing content. For an empty
// prefix the caller may inspect a separate box on that same visual line.
class AddressReader {
  AddressReader(this.terms)
    : _addr = terms.marketAliases.isEmpty
          ? _shared
          : _pattern(terms.marketAliases);
  final PersonalTerms terms;
  final RegExp _addr;
  String? prefixOfAddress(String text) {
    final match = _addr.firstMatch(text);
    if (match == null || match.end != text.length) return null;
    return text.substring(0, match.start).trim();
  }

  static final _prefix = RegExp(r'^(?:[•●*]\s*)?(?:주문내용\s*[:：]\s*)?\d+[.,]\s*');
  static final _endCard = RegExp(r'/\s*(?:대납|픽업|직접결제|선결제)\s*$');
  static final _question = RegExp(
    r'\?|인가요|맞나요|아세요|참고용|참고만|다녀온|다녀왔|위치\s*확인|영업시간|픽업\s*없|주문\s*없|^>|^인용',
  );
  static final _cut = RegExp(r'전체\s*보기|\.{2,}|…');
  String _clean(String s) => normalizeMarketText(s)
      .replaceAll(RegExp(r'[—–ㅡᅳ−‐‑]'), '-')
      .replaceAll(RegExp(r'[\u200B\uFEFF]'), '')
      .trim();
  String _normFloor(String s) {
    final key = orderMarketKey(s);
    if (key == '외곽') return key;
    final digits = RegExp(r'\d+').firstMatch(key)?.group(0);
    if (digits == null) return '지하';
    return '${key.startsWith('지') || key.startsWith('B') ? '지하' : ''}$digits층';
  }

  // 주소 바로 뒤 조사 다음에 업무 문구가 올 때 상호를 추측하지 않는다.
  // '에서'처럼 실제 상호가 될 수도 있는 글자를 모든 상호에서 삭제하지 않는다.
  static final _instructionAfterAddress = RegExp(
    r'^(?:에서|으로|부터|까지|에|로|은|는|도|만)\s*(?:대납|픽업|수거|방문|부탁|찾아|들러|챙겨|받아|전달|보내|다녀|가주세요|가\s*주세요)',
  );
  String? _vendor(String tail) {
    if (_instructionAfterAddress.hasMatch(tail.trimLeft())) return null;
    var name = tail
        .replaceFirst(RegExp(r'^[\s/·:,;\-]+'), '')
        .split('/')
        .first
        .trim();
    // 명시적으로 저장한 이름은 일반적인 인사말 규칙보다 우선한다.
    if (terms.vendor(name) != null) return name;
    if (terms.ignores(name)) return null;
    // 괄호가 업무 메모를 감싼 경우와 상호 자체를 감싼 경우를 구분한다.
    name = name
        .replaceFirst(
          RegExp(r'\s*\(\s*(?:픽업|대납|교환|미송|샘플|수거)(?:\s|[):]|$).*'),
          '',
        )
        .replaceFirst(RegExp(r'(?:^|\s)교환\s*$'), '')
        .trim();
    final wrapped = RegExp(r'^\(\s*([^()]+?)\s*\)?$').firstMatch(name);
    if (wrapped != null) name = wrapped[1]!.trim();
    if (terms.ignores(name)) return null;
    if (terms.vendor(name) != null) return name;
    final root = stripClosing(name);
    if (terms.vendor(root) != null) return root;
    name = root
        .split(_greet)
        .first
        .split(RegExp(r'(?:^|\s)\d+[.,]?(?:원|개|장|시|만)?(?:\s|$)'))
        .first;
    name = name.replaceFirst(RegExp(r'[.,~!?…☆♡♥ㆍ\s]+$'), '').trim();
    if (name.length > 55 ||
        !RegExp(r'[가-힣a-zA-Z]').hasMatch(name) ||
        _ignore.hasMatch(name) ||
        RegExp(
          r'^(?:네|는|은|추가|요|넵|수고|오케이|오늘|없음|상호미상|미정)$|[;:=?]|[ㅎㅋㅠㅜ]{2}',
        ).hasMatch(name)) {
      return null;
    }
    return name;
  }

  double _number(Json l, String key) => (l[key] as num?)?.toDouble() ?? 0;
  bool _near(Json a, Json b) =>
      _number(b, 'y') - _number(a, 'y') < 0.047 &&
      (_number(a, 'x') - _number(b, 'x')).abs() < 0.16;
  // 층이 없는 번호를 임의로 층/호수로 쪼개지 않는다. 주소가 생략된 주문은
  // 같은 상가의 번호가 연속되거나 도로명과 호수가 분명할 때만 제안한다.
  static final _numberOnly = RegExp(
    r'^([가-힣A-Za-z][가-힣A-Za-z ]{1,30}?)\s+(\d{2,4})$',
  );
  static final _road = RegExp(
    r'^(.{2,20}?)\s+([A-Za-z]동)\s+((?:뒷건물\s+)?[가-힣0-9]+(?:로|길)\s+\d+(?:-\d+)?)\s+(\d{1,4})호\s+(.+)$',
  );

  Json? _partial(String s, int i, String source, List<Json> lines) {
    final road = _road.firstMatch(s);
    final short = _numberOnly.firstMatch(s);
    if (road == null && short == null) return null;
    final market = (road ?? short)![1]!;
    if (resolveOrderMarket(market, hasAddress: false) == null) return null;
    if (short != null &&
        ![i - 1, i + 1].any((j) {
          if (j < 0 || j >= lines.length) return false;
          if (lines[i]['messageId'] != lines[j]['messageId']) return false;
          final other = _numberOnly.firstMatch(
            _clean(lines[j]['text'] as String),
          );
          return other != null &&
              orderMarketKey(other[1]!) == orderMarketKey(market);
        })) {
      return null;
    }
    return <String, dynamic>{
      'index': i,
      'source_id': source,
      'location': '사진 ${i + 1}행',
      'market': market,
      'vendor': road == null ? null : _vendor(road[5]!),
      if (road != null) 'building': road[2]!.toUpperCase(),
      'address': road?[4] ?? '',
      'review': <Json>[
        {
          'field': 'address',
          'reason': road == null
              ? '원문 $s · 층과 호수가 나뉘어 있지 않아요. 직접 확인해 주세요.'
              : '도로명 주소 ${road[3]} · 층수를 확인해 주세요.',
        },
      ],
    };
  }

  ({List<Json> rows, List<String> notes}) parseLines(
    List<Json> lines,
    String source,
  ) {
    final rows = <Json>[], notes = <String>{};
    String text(int n) => _expandAddress(_clean(lines[n]['text'] as String));
    bool reference = false;
    for (int i = 0; i < lines.length; i++) {
      final start = i;
      var s = text(i);
      if (s.contains('메시지 입력')) break;
      if (s.isEmpty || s.length > 2000 || _ignore.hasMatch(s)) continue;
      if (_cut.hasMatch(s) && s.contains(RegExp(r'전체\s*보기|^\.{3}|^…'))) {
        notes.add('접힌 내용은 전체보기에서 확인해 주세요.');
        continue;
      }
      if (RegExp(r'참고용|픽업\s*없|주문\s*없').hasMatch(s)) reference = true;
      if (RegExp(r'오늘\s*(?:요청|부탁)|주문내용\s*[:：]').hasMatch(s)) reference = false;
      if (reference || _question.hasMatch(s)) {
        if (_addr.hasMatch(s)) notes.add('문의나 참고 문구가 있는 주소는 원본에서 확인해 주세요.');
        continue;
      }
      // 목록 번호와 슬래시, 다음 줄의 위치가 모두 맞을 때만 이어서 읽는다.
      if (_prefix.hasMatch(s) && s.contains('/') && _addr.hasMatch(s)) {
        while (i + 1 < lines.length && i - start < 3 && !_endCard.hasMatch(s)) {
          final next = text(i + 1);
          if (!_near(lines[i], lines[i + 1]) ||
              (lines[i]['messageId'] != null &&
                  lines[i]['messageId'] != lines[i + 1]['messageId']) ||
              next.isEmpty ||
              next.length > 64 ||
              _prefix.hasMatch(next) ||
              _addr.hasMatch(next) ||
              _ignore.hasMatch(next) ||
              _question.hasMatch(next) ||
              !next.contains('/') ||
              !s.trimRight().endsWith('/') && !_endCard.hasMatch(next)) {
            break;
          }
          s = '$s $next';
          i++;
        }
      }
      final hits = _addr
          .allMatches(s)
          .where(
            (m) =>
                m.start == 0 ||
                RegExp(r'[\s.!?+·/:,;，\-~]').hasMatch(s[m.start - 1]) ||
                RegExp(r'(?:오늘|그리고|삼촌|사장님)$').hasMatch(s.substring(0, m.start)),
          )
          .toList();
      if (hits.isEmpty) {
        final partial = _partial(s, start, source, lines);
        if (partial != null) {
          rows.add(partial);
          continue;
        }
        if (RegExp(r'(?:한\s*번|다시)\s*(?:더\s*)?(?:들려|들러|방문)').hasMatch(s)) {
          notes.add('주소가 없는 재방문 요청이 있어요. 원문을 확인해 주세요.');
        }
      }
      if (hits.isEmpty &&
          RegExp(
            r'\d+\s*층|지하\s*\d+|[가-힣]\s*\d+\s*호|재주문|[가-힣]층\s*.+호',
          ).hasMatch(s)) {
        notes.add('주소 일부만 보이는 줄이 있어요. 원본을 확인해 주세요.');
      }
      for (final (n, m) in hits.indexed) {
        final g = m.namedGroup;
        final floor = _normFloor(
          g('floor') ?? g('short') ?? g('compact') ?? g('weak')!,
        );
        final no =
            g('unit') ??
            g('bare') ??
            g('sectionUnit') ??
            g('roomOnly') ??
            ('${g('section')!}-${g('room')!}');
        final market = g('market')!;
        final raw = s.substring(
          m.end,
          n + 1 < hits.length ? hits[n + 1].start : s.length,
        );
        final extra = RegExp(
          r'[,，]\s*([A-Z가-힣]?-?[0-9]+)호',
        ).allMatches(raw).toList();
        final tail = extra.isEmpty ? raw : raw.substring(0, extra.first.start);
        // 11호는 호수다. 11. 또는 11만 원을 호수로 채우지 않는다.
        final marker = RegExp(
          r'^(?:[.．](?![.．])(?:[0-9]+)?|,\d{3}(?:,\d{3})*\s*원?|\s*만\s*원|만(?=\s|$)|원(?=\s|$))',
        ).firstMatch(tail);
        final hold =
            RegExp(r'^\d+$').hasMatch(no) &&
            !m[0]!.endsWith('호') &&
            marker != null;
        final prefix = RegExp(
          r'^\s*\d+(?:[.．](?![.．])|만\s*원|원)\s+',
        ).firstMatch(tail);
        void add(
          String unit,
          String? level,
          String? vendor, {
          bool ambiguous = false,
        }) {
          final review = <Json>[];
          void flag(String key, String reason) =>
              review.add({'field': key, 'reason': reason});
          if (g('weak') != null || g('compact') != null) {
            flag('address', '층과 호수 단위가 없어 번호 순서를 확인해 주세요.');
          }
          if (ambiguous) {
            flag('address', '숫자 뒤의 표기가 모호해 호수를 비웠어요. 원문을 확인해 주세요.');
          }
          if ((ambiguous || prefix != null) && vendor != null) {
            flag('vendor', '숫자 다음에 나온 이름을 원본에서 확인해 주세요.');
          }
          if (RegExp(r'^\s*\([^()]+$').hasMatch(tail) && vendor != null) {
            flag('vendor', '닫는 괄호가 없어 상호가 잘렸을 수 있어요.');
          }
          if (vendor == null) flag('vendor', '상호가 보이지 않아요.');
          if (vendor != null && attachedNumber(tail)) {
            flag('vendor', '상호에 붙은 숫자가 상호의 일부인지 확인해 주세요.');
          }
          if (level == null || level == '지하' || level == '외곽') {
            flag('address', '층수를 확인해 주세요.');
          }
          // 영문 구역 뒤 숫자 자리에서만 O와 0이 혼동되는 경우를 제안한다.
          // 원문은 검토 사유에 함께 표시한다. 1-10과 I-10은 자동 치환하지 않는다.
          if (RegExp(r'^[A-Za-z]-?[0-9O]*O[0-9O]*$').hasMatch(unit) &&
              RegExp(r'[0-9]').hasMatch(unit)) {
            final proposed = unit[0] + unit.substring(1).replaceAll('O', '0');
            flag('address', '원문 $unit, 제안 $proposed. 영문 O와 숫자 0을 확인해 주세요.');
            unit = proposed;
          }
          if (_cut.hasMatch(tail) || RegExp(r'입고|내일|재주문|는낼').hasMatch(tail)) {
            flag('source', '오늘 방문할 곳인지 원문을 확인해 주세요.');
          }
          if (lines
              .sublist(start, i + 1)
              .any((l) => (l['confidence'] as num? ?? 1) < 0.4)) {
            flag('source', '흐린 글자를 확인해 주세요.');
          }
          if (i > start) flag('vendor', '두 줄에서 읽은 상호를 확인해 주세요.');
          rows.add({
            'source_id': source,
            'market': market,
            'index': start,
            if (g('building') != null) 'building': g('building')!.toUpperCase(),
            'address': [?level, unit].join(' '),
            if (ambiguous) 'holdUnit': true,
            'vendor': vendor,
            'location': i == start
                ? '사진 ${start + 1}행'
                : '사진 ${start + 1}~${i + 1}행',
            'review': review,
          });
        }

        final name = hold
            ? tail.substring(marker.end)
            : tail.substring(prefix?.end ?? 0);
        final vendor = _vendor(name);
        add(no, floor, vendor, ambiguous: hold);
        // 전체 이름 후보와 안내 문구가 함께 보인 경우만 별도 검토에 사용한다.
        if (vendor != null &&
            stripClosing(name) != name.trim() &&
            name.length <= 55) {
          rows.last['alternatives'] = [vendor, name.trim()];
        }
        for (final e in extra) {
          add(e.group(1)!, null, null);
        }
      }
    }
    if (rows.isEmpty && notes.isEmpty) notes.add('방문할 상가와 주소를 찾지 못했어요.');
    return (rows: rows, notes: notes.toList());
  }
}
