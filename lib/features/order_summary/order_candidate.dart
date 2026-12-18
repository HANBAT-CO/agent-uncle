import 'package:flutter/foundation.dart';

import '../../local/domain/models.dart';
import 'summary_service.dart';

/// 한 로그인 세션의 분석 결과만 메모리에 보관한다. 같은 값의 다른 행은 합치지 않는다.
class SummaryHistory extends ChangeNotifier {
  final results = <DateTime, List<OrderSummary>>{};
  final updatedAt = <DateTime, DateTime>{};
  int batch = 0;
  String? progressLabel;
  final _candidates = Map<Json, OrderCandidate>.identity();

  /// 검토 중에도 새로 판독된 도매처를 같은 목록에 반영한다.
  void refreshReview() => notifyListeners();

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

  /// 원본과 별도로 이 로그인 세션에만 수정한 도매처와 요청 설정을 보관한다.
  late final Data pickup = {
    'requestType': 'wholesaler',
    'wholesaler': row['vendor'] ?? '',
    'market': row['market'] ?? '',
    'location': row['address'] ?? '',
  };

  static const labels = {
    'market': '시장',
    'vendor': '도매처',
    'address': '주소',
    'source': '원본',
    'overlap': '겹치는 행',
  };
  String get evidence => "$source · ${row['location']}";
  bool get overlaps =>
      (row['review'] as List).any((issue) => issue['field'] == 'overlap');
  Iterable<String> get reasons sync* {
    yield* notes;
    for (final issue in row['review'] as List) {
      yield "${labels[issue['field']]} 확인 필요 · ${issue['reason']}";
    }
  }
}
