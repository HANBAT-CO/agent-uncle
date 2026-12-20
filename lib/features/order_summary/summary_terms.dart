import 'market_catalog.dart';
import 'personal_terms.dart';
import 'summary_service.dart';

/// 서버 검증을 통과한 사진의 상가와 도매처 칸만 고친다. 기존 검토 사유를 남기고
/// 원래 표기를 사용자에게 알린다. 다른 행·파일 또는 이미 저장한 주문에는 전파하지 않는다.
void applySummaryTerms(OrderSummary summary, PersonalTerms terms) {
  for (final row in summary.rows) {
    final filename = summary.filenames[row['source_id']];
    if (filename == null ||
        !RegExp(r'\.(?:jpe?g|png)$', caseSensitive: false).hasMatch(filename)) {
      continue;
    }
    final address = row['address'] as String?;
    final located =
        address != null &&
        RegExp(
          r'(?:[bB지]\d+|\d{1,2}\s*(?:층|[fF]))\s*[- ]?\s*[가-힣a-zA-Z]?-?\d{1,4}(?:-\d+)?호?$',
        ).hasMatch(address.trim());
    if (!located) continue;
    final issues = List<Json>.from(row['review'] as List);
    void change(String field, String? next, String why) {
      final old = row[field];
      if (next == old) return;
      row[field] = next;
      issues.add({'field': field, 'reason': '$why (원문 $old)'});
    }

    if (row['market'] case final String raw) {
      final canonical = resolveOrderMarket(raw);
      final alias = terms.market(raw);
      if (canonical != null && !isReviewOnlyMarket(canonical)) {
        row['market'] = canonical;
      } else if (alias != null) {
        change('market', alias, '내 사전에 등록한 상가입니다.');
      } else if (canonical == null && marketCandidates(raw).isNotEmpty) {
        change('market', null, '상가명 확인이 필요합니다.');
      }
    }
    if (row['vendor'] case final String raw) {
      final candidate = terms.vendor(raw);
      if (candidate != null) {
        change('vendor', candidate, '내 사전에 등록한 도매처입니다.');
      } else if (terms.ignores(raw)) {
        change('vendor', null, '인사말로 등록한 표현입니다.');
      }
    }
    row['review'] = issues;
  }
}
