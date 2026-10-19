import '../domain/convenience_models.dart';
import '../domain/models.dart';

List<Data> storedWholesalerRows(Data source, {bool preserveEmpty = false}) {
  final rows = <Data>[];
  final raw = source['wholesalers'];
  if (raw is List) {
    for (final entry in raw) {
      if (entry is! Map) continue;
      final row = _normalizeWholesalerRow(
        Map<String, Object?>.from(
          entry.map((key, value) => MapEntry('$key', value)),
        ),
      );
      if (preserveEmpty || _hasWholesalerValue(row)) rows.add(row);
    }
  }
  if (rows.isEmpty) {
    final row = _normalizeWholesalerRow({
      'wholesaler': textOf(source, 'wholesaler'),
      'location': textOf(source, 'location'),
      'paymentMode': textOf(source, 'paymentMode'),
      'favoriteId': textOf(source, 'favoriteId'),
    });
    if (preserveEmpty || _hasWholesalerValue(row)) rows.add(row);
  }
  return rows;
}

Data sanitizeWholesalerChangeValues(Data values) {
  final raw = values['wholesalers'];
  if (raw is! List || raw.isEmpty || raw.length > maxRequestWholesalers) {
    throw const AppFailure('도매처를 1곳 이상, 최대 10곳까지 입력해 주세요.');
  }
  for (final entry in raw) {
    if (entry is! Map ||
        entry['wholesaler'] is! String ||
        entry['location'] is! String ||
        (entry['wholesaler'] as String).trim().isEmpty ||
        (entry['location'] as String).trim().isEmpty) {
      throw const AppFailure('도매처 이름과 위치를 입력해 주세요.');
    }
    if (entry.containsKey('paymentMode') &&
        !['advance', 'direct', 'review'].contains(entry['paymentMode'])) {
      throw const AppFailure('도매처 결제 방식을 확인해 주세요.');
    }
  }
  final rows = storedWholesalerRows(values, preserveEmpty: true);
  return {
    'requestType': 'wholesaler',
    'wholesalers': rows,
    if (values.containsKey('address')) 'address': textOf(values, 'address'),
    if (values.containsKey('addressDetail'))
      'addressDetail': textOf(values, 'addressDetail'),
    if (values.containsKey('note')) 'note': textOf(values, 'note'),
    if (values.containsKey('destinationOverride'))
      'destinationOverride': flagOf(values, 'destinationOverride'),
    'reason': textOf(values, 'reason').trim(),
  };
}

List<int> sanitizeWholesalerCancelIndexes(Data values, int length) {
  final raw = values['wholesalerIndexes'];
  if (raw is! List || raw.isEmpty) {
    throw const AppFailure('취소할 도매처를 1곳 이상 선택해 주세요.');
  }
  final indexes = <int>[];
  final seen = <int>{};
  for (final item in raw) {
    final index = switch (item) {
      int value => value,
      num value when value.isFinite && value == value.truncateToDouble() =>
        value.toInt(),
      String value when RegExp(r'^-?[0-9]+$').hasMatch(value.trim()) =>
        int.tryParse(value.trim()),
      _ => null,
    };
    if (index == null || index < 0 || index >= length || !seen.add(index)) {
      throw const AppFailure('취소할 도매처 선택을 다시 확인해 주세요.');
    }
    indexes.add(index);
  }
  indexes.sort();
  return indexes;
}

Data applyWholesalerChange(Data request, Data values) {
  final changes = sanitizeWholesalerChangeValues(values);
  return applyWholesalerRows({
    ...request,
    'product': '',
    'option': '',
    'photos': <String>[],
    'quantity': 1,
    for (final key in [
      'address',
      'addressDetail',
      'note',
      'destinationOverride',
    ])
      if (changes.containsKey(key)) key: changes[key],
  }, storedWholesalerRows(changes, preserveEmpty: true));
}

List<String> wholesalerNames(Iterable<Data> rows) => [
  for (final row in rows)
    convenienceWholesalerLabel(row, fallback: '도매처').trim(),
];

Data applyWholesalerRows(Data target, List<Data> rows) {
  final stored = [for (final row in rows) _normalizeWholesalerRow(row)];
  final first = stored.isEmpty ? const <String, Object?>{} : stored.first;
  return {
    ...target,
    'wholesalers': stored,
    'wholesaler': textOf(first, 'wholesaler'),
    'location': textOf(first, 'location'),
  };
}

List<Data> appendCancelledWholesalerSnapshots(
  Data request,
  List<Data> cancelledRows, {
  required List<int> indexes,
  required String reason,
  required String actor,
  required String proposalId,
  required DateTime now,
}) {
  final snapshots = <Data>[..._existingCancelledWholesalers(request)];
  final cancelledAt = now.toIso8601String();
  for (var offset = 0; offset < cancelledRows.length; offset++) {
    snapshots.add({
      ...cancelledRows[offset],
      'originalIndex': indexes[offset],
      'reason': reason,
      'cancelledAt': cancelledAt,
      'cancelledBy': actor,
      'proposalId': proposalId,
    });
  }
  return snapshots;
}

List<Data> _existingCancelledWholesalers(Data request) {
  final raw = request['cancelledWholesalers'];
  if (raw is! List) return const [];
  return [
    for (final entry in raw)
      if (entry is Map)
        Map<String, Object?>.from(
          entry.map((key, value) => MapEntry('$key', value)),
        ),
  ];
}

bool _hasWholesalerValue(Data row) =>
    textOf(row, 'wholesaler').trim().isNotEmpty ||
    textOf(row, 'location').trim().isNotEmpty;

Data _normalizeWholesalerRow(Data row) {
  final favoriteId = textOf(row, 'favoriteId').trim();
  return {
    'wholesaler': textOf(row, 'wholesaler').trim(),
    'location': textOf(row, 'location').trim(),
    'paymentMode': normalizeConveniencePaymentMode(textOf(row, 'paymentMode')),
    if (favoriteId.isNotEmpty) 'favoriteId': favoriteId,
  };
}
