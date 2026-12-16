import '../../local/domain/models.dart';
import 'summary_service.dart';

/// 한 로그인 세션의 분석 결과만 메모리에 보관한다. 같은 값의 다른 행은 합치지 않는다.
class SummaryHistory {
  final results = <DateTime, List<OrderSummary>>{};
  final updatedAt = <DateTime, DateTime>{};
  int batch = 0;
  final _candidates = Map<Json, OrderCandidate>.identity();
  final _receivedAt = Map<Json, DateTime>.identity();
  final _appliedJobs = <String>{};

  bool containsJob(OrderSummary summary) =>
      _appliedJobs.contains(summary.jobId);

  DateTime? receivedAt(Json row) => _receivedAt[row];

  void record(DateTime day, OrderSummary summary, DateTime received) {
    if (summary.jobId case final id? when !_appliedJobs.add(id)) return;
    (results[day] ??= []).add(summary);
    updatedAt[day] = received;
    for (final row in summary.rows) {
      _receivedAt[row] = received;
    }
  }

  final _settlementAmounts = Map<Json, int>.identity();

  int? settlementAmount(Json row) => _settlementAmounts[row];
  bool hasSettlementAmount(Json row) => _settlementAmounts.containsKey(row);
  void setSettlementAmount(Json row, int? amount) {
    if (amount == null) {
      _settlementAmounts.remove(row);
    } else if (amount >= 0) {
      _settlementAmounts[row] = amount;
    }
  }

  List<OrderCandidate> candidates(List<OrderSummary> summaries) {
    final items = <OrderCandidate>[];
    for (final summary in summaries) {
      final sources = {for (final s in summary.sources) s['id']: s};
      for (final row in summary.rows) {
        final source = row['source_id'] as String;
        items.add(
          _candidates.putIfAbsent(
            row,
            () => OrderCandidate(
              row,
              summary.sourceLabel(source),
              (sources[source]!['notes'] as List).cast<String>(),
            ),
          ),
        );
      }
    }
    return items;
  }
}

/// 원본의 location은 사진/시트 안의 근거 위치다. 도매처 주소와 섞지 않는다.
class OrderCandidate {
  OrderCandidate(this.row, this.source, this.notes);

  final Json row;
  final String source;
  final List<String> notes;
  final id = newId();
  final operation = newId();
  bool sent = false;

  static const kinds = {
    'order': '주문',
    'return': '반품',
    'pending': '미송',
    'cancel': '취소',
    'sample': '샘플',
    'change': '변경',
  };
  static const labels = {
    'market': '시장',
    'vendor': '도매처',
    'address': '주소',
    'product': '품명',
    'color': '색상',
    'size': '사이즈',
    'quantity': '수량',
    'unit_price': '단가',
    'amount': '금액',
    'kind': '거래 구분',
    'source': '원본',
    'overlap': '겹치는 행',
  };
  static const _nonOrderLabels = {
    '점포 방문',
    '대납',
    '픽업',
    '대납 및 픽업',
    '픽업 및 반품',
    '입고 일정 변경',
    '추가 요청',
    '기존 요청 변경',
    '후속 요청 확인 필요',
    '추가 요청 (업무 미확인)',
    '재주문 확인 필요',
    '주소별 업무 확인 필요',
    '교환',
  };
  static String? operationLabel(Json row) {
    for (final issue in row['review'] as List) {
      final reason = issue['reason'];
      if (issue['field'] == 'kind' && _nonOrderLabels.contains(reason)) {
        return reason as String;
      }
    }
    return null;
  }

  static String kindLabel(Json row) =>
      operationLabel(row) ?? kinds[row['kind']] ?? '구분 미확인';

  String get kind => kindLabel(row);
  bool get canOrder =>
      operationLabel(row) == null &&
      (row['kind'] == 'order' || row['kind'] == null);
  String get title =>
      row['product'] as String? ??
      (operationLabel(row) != null
          ? row['vendor'] as String? ?? row['address'] as String? ?? '위치 미확인'
          : '품명 미확인');
  static String? retailerContext(Json row) {
    const marker = '소매처: ';
    for (final issue in row['review'] as List) {
      final reason = issue['reason'];
      if (issue['field'] == 'source' &&
          reason is String &&
          reason.startsWith(marker)) {
        final label = reason.substring(marker.length);
        if (label.length >= 2 &&
            label.length <= 28 &&
            !label.contains(RegExp(r'[\r\n]')))
          return label;
      }
    }
    return null;
  }

  static String? evidenceLocation(Json row) {
    final location = (row['location'] as String?)?.trim();
    if (location == null ||
        location.isEmpty ||
        location.length > 70 ||
        location.contains(RegExp(r'[\r\n]')))
      return null;
    return location;
  }

  String get evidence =>
      [source, if (evidenceLocation(row) case final at?) at].join(' · ');
  String get option => [
    row['color'],
    row['size'],
  ].whereType<String>().map((s) => s.trim()).join(' / ');

  /// Model prose is not customer-facing. Preserve raw evidence in the row but
  /// display only bounded, known review labels.
  static Set<String> reviewLabels(Json row) {
    const actionable = {'market', 'vendor', 'address', 'product', 'quantity'};
    final operational = operationLabel(row) != null;
    return {
      for (final issue in row['review'] as List)
        if (issue['field'] == 'overlap')
          '겹치는 캡처 확인'
        else if (issue['field'] == 'source' &&
            issue['reason'] == '변경 대상 원본 확인 필요')
          '변경 대상 원본 확인 필요'
        else if (actionable.contains(issue['field']) &&
            !(operational &&
                {'vendor', 'product', 'quantity'}.contains(issue['field'])))
          "${labels[issue['field']]} 확인 필요",
    };
  }

  Iterable<String> get reasons => reviewLabels(row);

  Data seed(Account user) => {
    'requestType': 'product',
    'wholesaler': row['vendor'] ?? '',
    'market': row['market'] ?? '',
    'location': row['address'] ?? '',
    'product': row['product'] ?? '',
    'option': option,
    'quantity': row['quantity'] ?? '',
    'unit_price': row['unit_price'] ?? '',
    'amount': row['amount'] ?? '',
    'address': user.s('address'),
    'addressDetail': user.s('addressDetail'),
    'note': user.s('deliveryNote'),
  };
}

int orderInteger(String text, String label, {bool quantity = false}) {
  final value = int.tryParse(text.trim(), radix: 10);
  if (value == null ||
      value < (quantity ? 1 : 0) ||
      value > (quantity ? 2147483647 : 1000000000000)) {
    throw AppFailure(
      quantity
          ? '수량은 1개 이상 2,147,483,647개 이하의 정수로 입력해 주세요.'
          : '$label 항목은 0원 이상 1조 원 이하의 정수로 입력하거나 비워 주세요.',
    );
  }
  return value;
}

/// 사입 요청의 기존 서버 허용 필드 중 note만 참고 금액을 보존할 수 있다.
/// 단가와 합계는 서로 추론하지 않으며 실지급·청구 필드에 쓰지 않는다.
String orderNote(String note, String unitPrice, String amount) {
  final prices = [
    if (unitPrice.trim().isNotEmpty) "단가 ${orderInteger(unitPrice, '단가')}원",
    if (amount.trim().isNotEmpty) "금액 ${orderInteger(amount, '금액')}원",
  ];
  return [
    if (note.trim().isNotEmpty) note.trim(),
    if (prices.isNotEmpty) '주문서 참고 금액 · ${prices.join(' · ')}',
  ].join('\n');
}
