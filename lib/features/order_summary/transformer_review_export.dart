import 'dart:convert';
import 'package:file_selector/file_selector.dart';

const maxTransformerReviewBytes = 256 * 1024;
typedef ReviewBox = ({int left, int top, int right, int bottom});
typedef ReviewPosition = ({int page, List<ReviewBox> boxes, bool synthetic});

/// A non-executable research export, independent of OrderSummary.
class TransformerReviewExport {
  TransformerReviewExport._(this.positions, this.terraReceipt);
  final String? terraReceipt;
  final List<ReviewPosition> positions;
  static const _safety = {'positive', 'approval', 'confirmation', 'execution'};

  static Future<TransformerReviewExport> read(XFile file) async {
    final bytes = <int>[];
    await for (final chunk in file.openRead()) {
      if (bytes.length + chunk.length > maxTransformerReviewBytes) _invalid();
      bytes.addAll(chunk);
    }
    return parse(bytes);
  }

  static TransformerReviewExport parse(
    List<int> bytes, {
    String? terraReceipt,
  }) {
    if (bytes.isEmpty || bytes.length > maxTransformerReviewBytes) _invalid();
    final root = _object(jsonDecode(utf8.decode(bytes)), {
      'version',
      'positions',
      'manual_reviews',
      ..._safety,
    });
    final positions = root['positions'], manual = root['manual_reviews'];
    if (root['version'] is! int ||
        root['version'] != 1 ||
        positions is! List ||
        manual is! List ||
        positions.length + manual.length > 256) {
      _invalid();
    }
    return TransformerReviewExport._(
      List.unmodifiable([
        for (final raw in positions) _row(raw, false),
        for (final raw in manual) _row(raw, true),
      ]),
      terraReceipt != null &&
              RegExp(
                r'^[A-Za-z0-9_-]{1,768}\.[0-9a-f]{64}$',
              ).hasMatch(terraReceipt)
          ? terraReceipt
          : null,
    );
  }

  static ReviewPosition _row(Object? raw, bool synthetic) {
    final row = _object(raw, {
      'page',
      'purpose',
      'request',
      ..._safety,
      if (synthetic) ...{
        'header',
        'title',
        'columns',
        'box',
        'task',
        'source',
      } else
        'boxes',
    });
    final page = row['page'];
    if (page is! int || page < 0 || page >= 256) _invalid();
    late final List<ReviewBox> boxes;
    if (synthetic) {
      if (row['purpose'] != 'structured_manual_review' ||
          row['request'] != 'unconfirmed' ||
          row['source'] != 'synthetic_transport_only' ||
          !const ['P', 'D'].contains(row['task'])) {
        _invalid();
      }
      boxes = [
        'header',
        'title',
        'columns',
        'box',
      ].map((k) => _box(row[k])).toList();
      for (var i = 1; i < boxes.length; i++) {
        final a = boxes[i - 1], b = boxes[i];
        if (a.top + a.bottom >= b.top + b.bottom) _invalid();
      }
    } else {
      final rawBoxes = row['boxes'];
      if (row['purpose'] != 'position_only' ||
          row['request'] != 'unverified' ||
          rawBoxes is! List ||
          rawBoxes.isEmpty ||
          rawBoxes.length > 2) {
        _invalid();
      }
      boxes = rawBoxes.map(_box).toList();
    }
    return (page: page, boxes: List.unmodifiable(boxes), synthetic: synthetic);
  }

  static Map<String, dynamic> _object(Object? raw, Set<String> fields) {
    if (raw is! Map<String, dynamic> ||
        raw.length != fields.length ||
        !raw.keys.every(fields.contains) ||
        raw['positive'] != false ||
        raw['approval'] != false ||
        raw['confirmation'] != false ||
        raw['execution'] != 'deny') {
      _invalid();
    }
    return raw;
  }

  static ReviewBox _box(Object? raw) {
    if (raw is! List || raw.length != 4) _invalid();
    int axis(int i) {
      final value = raw[i];
      if (value is! int || value < 0 || value > 16000000) _invalid();
      return value;
    }

    final x = axis(0), y = axis(1), right = axis(2), bottom = axis(3);
    if (x >= right || y >= bottom) _invalid();
    return (left: x, top: y, right: right, bottom: bottom);
  }

  static Never _invalid() =>
      throw const FormatException('Invalid review export');
}
