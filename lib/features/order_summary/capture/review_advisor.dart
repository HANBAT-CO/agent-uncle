import '../market_catalog.dart';
import '../personal_terms.dart';
import 'address.dart';

/// 한 행 안의 후보마다 12개 이진 특징만 전달한다. 응답은 위치 하나 또는 보류다.
/// 실험용 호출부가 없는 앱은 함수 호출, 화면 전송, 모델 다운로드를 하지 않는다.
typedef ReviewAdvisor = Future<int?> Function(List<List<int>> features);

Future<String?> suggestReviewName(
  Json row,
  PersonalTerms terms,
  ReviewAdvisor? advise,
) async {
  final options = row['alternatives'];
  if (advise == null ||
      options is! List<String> ||
      options.length < 2 ||
      options.length > 8 ||
      row['source_id'] == null ||
      row['index'] == null ||
      row['market'] == null ||
      row['floor'] == null ||
      row['unit'] == null ||
      row['marketChoices'] != null ||
      (row['review'] as List).any(
        (i) => i['field'] == 'address' || i['field'] == 'source',
      ) ||
      isReviewOnlyMarket(row['market'])) {
    return null;
  }
  final names = List<String>.unmodifiable(options);
  final raw = row['rawMarket'] as String;
  final standard = resolveOrderMarket(raw);
  final exact =
      standard != null && orderMarketKey(raw) == orderMarketKey(standard);
  final personal = terms.market(raw);
  if (standard == null && personal == null) return null;
  List<int> bits(String s) {
    final greet = stripClosing(s) != s || terms.ignores(s);
    final known = terms.vendor(s) != null;
    final prose = RegExp(r'부탁|해 주세요|에서 픽업').hasMatch(s);
    return List<int>.unmodifiable([
      if (!greet || known) 1 else 0,
      if (known) 1 else 0,
      if (greet) 1 else 0,
      if (prose || (greet && !known)) 1 else 0,
      if (exact) 1 else 0,
      if (standard != null && !exact) 1 else 0,
      if (standard == null && personal != null) 1 else 0,
      0,
      1,
      1,
      1,
      0,
    ]);
  }

  final inputs = List<List<int>>.unmodifiable(names.map(bits));
  bool eligible(List<int> v) =>
      v[0] == 1 && v[3] == 0 && (v[2] == 0 || v[1] == 1);
  if (inputs.where(eligible).length != 1) return null;
  try {
    final i = await advise(inputs).timeout(const Duration(seconds: 5));
    if (i == null || i < 0 || i >= names.length || !eligible(inputs[i])) {
      return null;
    }
    return names[i];
  } catch (_) {
    return null;
  }
}
