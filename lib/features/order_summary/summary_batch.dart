import 'dart:async';

import 'summary_service.dart';

/// 파일 순서를 지키고 분당 5회인 서버 한도 안에서 재시도 여지를 남긴다.
/// 한 대화가 여러 장으로 이어지면 사용자가 분할을 끌 수 있다.
class SummaryBatch {
  SummaryBatch(this._transport, List<OrderFile> files, {required bool together})
    : total = files.length,
      photosOnly = files.every((file) => file.mime.startsWith('image/')) {
    final groups = groupCount(total, together: together);
    for (var n = 0; n < groups; n++) {
      final start = (total * n / groups).ceil();
      final end = (total * (n + 1) / groups).ceil();
      _pending.add(List.unmodifiable(files.sublist(start, end)));
    }
  }

  static int groupCount(int count, {required bool together}) =>
      together || count <= 1 ? 1 : (count / 3).ceil().clamp(2, 4);

  final SummaryTransport _transport;
  final _pending = <List<OrderFile>>[];
  final int total;
  final bool photosOnly;
  final results = <OrderSummary>[];
  int completed = 0;
  int rows = 0;
  bool _busy = false;
  bool stopped = false;
  SummaryFailure? error;
  bool get pending => _pending.isNotEmpty;
  String get counts => photosOnly
      ? '사진 $completed/$total장 완료 · 도매처 $rows건'
      : '파일 $completed/$total개 완료 · 도매처 $rows건';
  String get status {
    if (stopped) return '분석 중단 · $counts';
    if (error != null) return '분석 일시 중지 · $counts';
    if (pending) return '분석 중 · $counts';
    return counts;
  }

  String get failedNames => _pending.first
      .where((file) => error?.source == null || error?.source == file.id)
      .map((file) => file.name)
      .join(', ');

  void stop() {
    if (!pending) return;
    stopped = true;
    error = null;
    _pending.clear();
    if (_busy) _transport.cancel();
  }

  /// 검증을 마친 묶음만 확정한다. 실패한 묶음은 명시적인 재시도까지 보존한다.
  Future<void> next() async {
    if (!pending || _busy) return;
    _busy = true;
    error = null;
    final files = _pending.first;
    try {
      final raw = await _transport
          .extract(files)
          .timeout(summaryRequestTimeout);
      if (stopped) return;
      final summary = await OrderSummary.parse(raw, [
        for (final file in files) file.id,
      ]);
      if (stopped) return;
      summary.filenames.addEntries(files.map((f) => MapEntry(f.id, f.name)));
      _flagOverlaps(summary);
      results.add(summary);
      completed += files.length;
      rows += summary.rows.length;
      _pending.removeAt(0);
    } on TimeoutException {
      if (stopped) return;
      _transport.cancel();
      error = const SummaryFailure('2분 넘게 응답하지 않았어요. 다시 시도해 주세요.');
    } catch (e) {
      if (!stopped) {
        error = e is SummaryFailure
            ? e
            : const SummaryFailure('주문서를 정리하지 못했어요.');
      }
    } finally {
      _busy = false;
    }
  }

  // 묶음 사이에서는 모델이 다른 사진을 볼 수 없다. 세 값이 모두 일치해도
  // 실제로 같은 곳을 재요청했을 수 있으므로 두 원본을 모두 보존한다.
  void _flagOverlaps(OrderSummary incoming) {
    if (results.isEmpty) return;
    final earlier = <(String, String, String), List<Json>>{};
    (String, String, String)? store(Json row) {
      String key(String field) => (row[field] as String? ?? '')
          .replaceAll(RegExp(r'\s+'), '')
          .toLowerCase();
      final k = (key('market'), key('vendor'), key('address'));
      return k.$1.isEmpty || k.$2.isEmpty || k.$3.isEmpty ? null : k;
    }

    void flag(Json row) {
      final issues = row['review'] as List;
      if (issues.any((i) => i['field'] == 'overlap')) return;
      row['review'] = [
        ...issues,
        {'field': 'overlap', 'reason': '다른 파일에도 같은 도매처와 주소가 있어요.'},
      ];
    }

    for (final summary in results) {
      for (final row in summary.rows) {
        final k = store(row);
        if (k != null) (earlier[k] ??= []).add(row);
      }
    }
    for (final row in incoming.rows) {
      final matches = earlier[store(row)];
      if (matches == null) continue;
      flag(row);
      for (final match in matches) {
        flag(match);
      }
    }
  }
}
