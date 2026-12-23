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

  String? retailerFor(Json row, {String? fallback}) =>
      _candidates.containsKey(row)
      ? _candidates[row]!.displayRetailer(fallback)
      : OrderCandidate.retailerContext(row) ?? fallback;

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

  // 주문서 복사 확인은 사입 요청 전송, 거래처 등록이나 정산과 별개다.
  bool _confirmed = false;
  String? _retailer;
  bool get confirmed => _confirmed;
  String? get retailerName => _edited ? _retailer : retailerContext(row);
  // 사용자가 직접 지운 소매처명에 계정 이름을 다시 채우지 않는다.
  String? displayRetailer(String? fallback) =>
      _edited ? _retailer : retailerName ?? fallback;
  bool get isVisit => row['kind'] == null && operationLabel(row) == '점포 방문';
  bool get canConfirm => isVisit || (canOrder && row['kind'] == 'order');

  static final _address = RegExp(
    r'(?:^|[동관\s])(?:(?:지하\s*|지\s*|B)?\d{1,2}\s*(?:층|F)|B\d{1,2})'
    r'\s*[/ ]?\s*[가-힣A-Z]?-?\d{1,4}(?:-\d{1,4})?호?$',
    caseSensitive: false,
  );
  static final _ambiguous = RegExp(r'(?:층|F|\s)\s*[1iIl]-\d+호?$');
  static bool _valid(String? name) =>
      name != null &&
      name.trim().isNotEmpty &&
      !name.contains(RegExp(r'[\x00-\x1f\x7f\u2028\u2029]'));

  static bool validAddress(String address) => _address.hasMatch(address);

  bool get complete =>
      _valid(row['market']) &&
      _valid(row['vendor']) &&
      _valid(row['address']) &&
      _address.hasMatch(row['address']) &&
      (retailerName == null || _valid(retailerName));

  /// 원본의 위험 신호는 고치지 않는다. 다른 이름을 저장하면 다시 개별 확인한다.
  bool _edited = false;

  /// 위치 요약에서는 품목·단가 관련 확인 사유를 노출하지 않는다.
  Set<String> get summaryChecks => {
    if (notes.isNotEmpty) '원본 확인 필요',
    if (!complete) '시장·도매처·주소 확인 필요',
    if (row['address'] != null && _ambiguous.hasMatch(row['address']))
      '숫자 1과 영문 I, i, l을 구별해 주세요.',
    for (final issue in row['review'] as List)
      if (issue['field'] == 'overlap')
        '겹치는 캡처 확인'
      else if (issue['field'] == 'source' &&
          issue['reason'] != '소매처: ${retailerContext(row)}')
        '원본 확인 필요'
      else if (const {'market', 'vendor', 'address'}.contains(issue['field']))
        "${labels[issue['field']]} 확인 필요",
  };

  bool get batchEligible {
    if (_confirmed ||
        _edited ||
        !canConfirm ||
        !complete ||
        notes.isNotEmpty ||
        _ambiguous.hasMatch(row['address'])) {
      return false;
    }
    final recognizedRetailer = retailerContext(row);
    for (final issue in row['review'] as List) {
      final field = issue['field'];
      if (field == 'kind' && isVisit && issue['reason'] == '점포 방문') continue;
      if (field == 'source' &&
          recognizedRetailer != null &&
          issue['reason'] == '소매처: $recognizedRetailer') {
        continue;
      }
      if (const {
        'market',
        'vendor',
        'address',
        'source',
        'kind',
        'overlap',
      }.contains(field)) {
        return false;
      }
    }
    return true;
  }

  void saveNames({
    required String market,
    required String vendor,
    required String address,
    required String retailer,
    required bool confirm,
  }) {
    row['market'] = market.isEmpty ? null : market;
    row['vendor'] = vendor.isEmpty ? null : vendor;
    row['address'] = address.isEmpty ? null : address;
    _retailer = retailer.isEmpty ? null : retailer;
    _edited = true;
    _confirmed = confirm && canConfirm && complete;
  }

  void confirmOrdinary() {
    if (batchEligible) _confirmed = true;
  }

  String? confirmedLine(String? fallbackRetailer) {
    if (!_confirmed || !canConfirm || !complete) return null;
    final retailer = displayRetailer(fallbackRetailer);
    return [
      row['market'],
      row['address'],
      row['vendor'],
      if (_valid(retailer)) '소매처 $retailer',
    ].join(' ');
  }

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
            !label.contains(RegExp(r'[\r\n]'))) {
          return label;
        }
      }
    }
    return null;
  }

  static String? evidenceLocation(Json row) {
    final location = (row['location'] as String?)?.trim();
    if (location == null ||
        location.isEmpty ||
        location.length > 70 ||
        location.contains(RegExp(r'[\r\n]'))) {
      return null;
    }
    return location;
  }

  String get evidence => [source, ?evidenceLocation(row)].join(' · ');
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
