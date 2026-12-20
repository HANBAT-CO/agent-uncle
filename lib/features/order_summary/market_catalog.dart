import 'market_catalog_data.dart';

export 'market_catalog_data.dart';

final _spacing = RegExp(r'\s+');
final _lineBreak = RegExp(r'[\r\n\u2028\u2029]');
final _wide = RegExp(r'[！-～]');
final _jamo = RegExp(r'[\u1100-\u1112][\u1161-\u1175][\u11a8-\u11c2]?');

/// 캡처의 전각 ASCII와 분리된 현대 한글 자모를 조합한다.
/// 띄어쓰기와 대소문자를 유지해 같은 줄의 이름·주소 경계를 확인할 수 있다.
String normalizeMarketText(String raw) {
  // 한글 음절 조합식은 Unicode 표준 3.12절 참조.
  final text = raw.replaceAllMapped(_jamo, (match) {
    final syllable = match[0]!;
    final initial = syllable.codeUnitAt(0) - 0x1100;
    final medial = syllable.codeUnitAt(1) - 0x1161;
    final last = syllable.length == 3 ? syllable.codeUnitAt(2) - 0x11a7 : 0;
    return String.fromCharCode(0xac00 + (initial * 21 + medial) * 28 + last);
  });
  return text.replaceAllMapped(
    _wide,
    (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
  );
}

/// 부분 일치 없이 같은 상가 필드 안의 대소문자·공백 차이만 무시한다.
String orderMarketKey(String raw) =>
    normalizeMarketText(raw).toUpperCase().replaceAll(_spacing, '');

final _index = <String, String>{
  for (final market in orderMarketAliases.entries)
    for (final name in [market.key, ...market.value])
      orderMarketKey(name): market.key,
};

/// 주소 문맥이 없는 경우 [hasAddress]를 false로 지정해 한 글자 약칭을 보류한다.
String? resolveOrderMarket(String raw, {bool hasAddress = true}) {
  if (_lineBreak.hasMatch(raw)) return null;
  final key = orderMarketKey(raw);
  if (key.length == 1 && !hasAddress) return null;
  return _index[key];
}

/// 사용자 검토용 후보. 후보가 하나여도 자동 확정할 수 없는 표현이 있다.
List<String> marketCandidates(String raw) {
  if (_lineBreak.hasMatch(raw)) return const [];
  final key = orderMarketKey(raw);
  final known = _index[key];
  if (known != null) return [known];
  return orderReviewAliases[key] ?? const [];
}

/// 소매·별도 시설의 이름을 찾은 경우 방문 대상인지 한 번 더 확인한다.
bool isReviewOnlyMarket(String canonical) => retailMarkets.contains(canonical);
