import 'selected_order_text.dart';
import 'summary_service.dart';

/// 구조가 명시된 사용자 제공 텍스트만 기존 검토 계약에 연결한다.
/// 자유 형식 메시지는 추측하지 않고 미해석 근거로 남긴다.
Future<OrderSummary> prepareSelectedOrderReview(
  SelectedOrderDraft draft,
) async {
  if (!draft.canReviewCompleteText) {
    throw const SummaryFailure('완전한 주문 원문을 먼저 확인해 주세요.');
  }
  final sources = <Json>[];
  final rows = <Json>[];
  const fields = {
    '시장': 'market',
    '도매처': 'vendor',
    '주소': 'address',
    '품명': 'product',
    '색상': 'color',
    '사이즈': 'size',
    '수량': 'quantity',
  };
  for (final message in draft.messages) {
    final notes = <String>[];
    final lines = message.text.split(RegExp(r'\r?\n'));
    for (final (index, line) in lines.indexed) {
      if (line.trim().isEmpty) continue;
      final values = <String, String>{};
      var ambiguous = false;
      for (final part in line.split('|')) {
        final pos = part.indexOf(':');
        if (pos < 0) {
          ambiguous = true;
          break;
        }
        final label = part.substring(0, pos).trim();
        final value = part.substring(pos + 1).trim();
        if (value.isEmpty ||
            values.containsKey(label) ||
            (!fields.containsKey(label) && label != '구분')) {
          ambiguous = true;
          break;
        }
        values[label] = value;
      }
      if (ambiguous || !values.containsKey('품명')) {
        notes.add('${index + 1}행 자유 형식 또는 불완전: 원문 직접 검토 필요');
        continue;
      }
      final row = <String, dynamic>{
        'source_id': message.sourceId,
        'location': '원문 ${index + 1}행',
        for (final f in fields.entries) f.value: values[f.key],
        'unit_price': null,
        'amount': null,
        'kind': switch (values['구분']) {
          '주문' => 'order',
          '반품' => 'return',
          '미송' => 'pending',
          '취소' => 'cancel',
          '샘플' => 'sample',
          '변경' => 'change',
          _ => null,
        },
      };
      final qty = RegExp(r'^([0-9]+)\s*개?$').firstMatch(values['수량'] ?? '');
      final count = int.tryParse(qty?.group(1) ?? '');
      row['quantity'] = count != null && count > 0 && count <= 2147483647
          ? count
          : null;
      row['review'] = [
        for (final entry in row.entries)
          if (entry.value == null)
            {'field': entry.key, 'reason': '원문에서 확정할 수 없음'},
        {'field': 'source', 'reason': '사용자 원문 대조 후 승인 필요'},
      ];
      rows.add(row);
    }
    if (notes.isEmpty && !rows.any((r) => r['source_id'] == message.sourceId)) {
      notes.add('해석할 수 있는 주문 행 없음');
    }
    sources.add({'id': message.sourceId, 'notes': notes});
  }
  return OrderSummary.parse({
    'version': contractVersion,
    'sources': sources,
    'rows': rows,
  }, draft.messages.map((m) => m.sourceId).toList());
}
