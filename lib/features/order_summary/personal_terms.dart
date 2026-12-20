import 'market_catalog.dart';

enum PersonalTermKind { market, vendor, ignore }

String _key(PersonalTermKind kind, String raw) =>
    kind == PersonalTermKind.market
    ? orderMarketKey(raw)
    : raw.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// 주소나 도매처 칸, 독립된 인사말을 구분한 다음 해당 칸 전체에만 적용한다.
class PersonalTerm {
  PersonalTerm._(this.kind, this.alias, this.value);

  factory PersonalTerm(
    PersonalTermKind kind,
    String alias, [
    String value = '',
  ]) {
    final source = alias.trim();
    final target = value.trim();
    if (source.runes.length > 64 || target.runes.length > 64) {
      throw const FormatException('표현을 64자 이내로 입력해 주세요.');
    }
    if (!_valid(source) ||
        (kind != PersonalTermKind.ignore && !_valid(target))) {
      throw const FormatException('글자가 포함된 표현을 한 줄씩 입력해 주세요.');
    }
    if (kind == PersonalTermKind.market) {
      final market = resolveOrderMarket(target, hasAddress: false);
      if (market == null) {
        throw const FormatException('사용할 상가의 정식 이름을 입력해 주세요.');
      }
      final known = marketCandidates(source);
      if (known.isNotEmpty && !known.contains(market)) {
        throw const FormatException('이미 다른 상가에 쓰이는 표현이에요. 상가 이름을 확인해 주세요.');
      }
      return PersonalTerm._(kind, source, market);
    }
    return PersonalTerm._(
      kind,
      source,
      kind == PersonalTermKind.ignore ? '' : target,
    );
  }

  static bool _valid(String input) =>
      !input.contains(RegExp(r'[\x00-\x1f\u2028\u2029]')) &&
      input.contains(RegExp(r'\p{L}', unicode: true));

  final PersonalTermKind kind;
  final String alias;
  final String value;
  String get key => _key(kind, alias);
}

/// 분석을 시작할 때 가져오는 한 계정의 읽기 전용 사본. 규칙은 연쇄 적용하지 않는다.
class PersonalTerms {
  const PersonalTerms() : _terms = const {};
  PersonalTerms.from(Iterable<PersonalTerm> entries)
    : _terms = Map.unmodifiable({for (final t in entries) (t.kind, t.key): t});

  final Map<(PersonalTermKind, String), PersonalTerm> _terms;
  Iterable<PersonalTerm> get entries => _terms.values;
  Iterable<String> get marketAliases => entries
      .where((t) => t.kind == PersonalTermKind.market)
      .map((t) => t.alias);

  PersonalTerm? _match(PersonalTermKind kind, String raw) {
    if (raw.contains(RegExp(r'[\r\n\u2028\u2029]'))) return null;
    return _terms[(kind, _key(kind, raw))];
  }

  String? market(String raw) => _match(PersonalTermKind.market, raw)?.value;
  String? vendor(String raw) => _match(PersonalTermKind.vendor, raw)?.value;
  bool ignores(String raw) => _match(PersonalTermKind.ignore, raw) != null;
}
