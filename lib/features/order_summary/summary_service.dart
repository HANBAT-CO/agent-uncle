import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show kDebugMode, kIsWeb, defaultTargetPlatform, TargetPlatform;
import '../../core/media/native_gallery_batch.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

enum OrderInputSource { photos, workbook }

typedef FilePicker =
    Future<List<XFile>> Function(
      OrderInputSource source,
      int limit,
      int remainingBytes,
    );
const maxFileBytes = 10 * 1024 * 1024;
const maxBatchBytes = 20 * 1024 * 1024;
const maxFiles = 20;
const _formatTypes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

Future<List<XFile>> pickOrderFiles(
  OrderInputSource source,
  int limit,
  int remainingBytes,
) async {
  if (source == OrderInputSource.photos &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS) {
    final selected = await pickIosGalleryImages(limit, remainingBytes);
    return [
      for (final image in selected)
        XFile.fromData(
          image.bytes,
          name: image.name,
          path: image.name,
          mimeType: image.mime,
        ),
    ];
  }
  return openFiles(
    acceptedTypeGroups: [
      if (source == OrderInputSource.workbook)
        XTypeGroup(
          label: '엑셀 파일',
          extensions: const ['xlsx'],
          mimeTypes: [_formatTypes['xlsx']!],
          uniformTypeIdentifiers: const [
            'org.openxmlformats.spreadsheetml.sheet',
          ],
        )
      else
        const XTypeGroup(
          label: '사진',
          extensions: ['png', 'jpeg', 'jpg'],
          mimeTypes: ['image/jpeg', 'image/png'],
          uniformTypeIdentifiers: ['public.jpeg', 'public.png'],
        ),
    ],
  );
}

class SummaryFailure implements Exception {
  const SummaryFailure(this.message, {this.source});
  final String message;
  final String? source;
}

class OrderFile {
  const OrderFile(this.id, this.name, this.mime, this.bytes, [this.error]);
  final String id, name, mime;
  final Uint8List? bytes;
  final String? error;

  static Future<OrderFile> read(XFile file, String id, int remaining) async {
    final mime = _formatTypes[file.name.split('.').last.toLowerCase()];
    OrderFile invalid(String message) =>
        OrderFile(id, file.name, mime ?? '', null, message);
    if (mime == null) return invalid('PNG, JPEG 또는 XLSX 파일을 선택해 주세요.');
    try {
      final length = await file.length();
      if (length <= 0 || length > maxFileBytes) {
        return invalid('파일당 10MB 이하의 비어 있지 않은 파일을 선택해 주세요.');
      }
      if (length > remaining) return invalid('첨부 파일의 합계는 20MB까지예요.');
      final data = await file.readAsBytes();
      if (data.length != length) return invalid('파일이 변경됐어요. 다시 선택해 주세요.');
      final signature = switch (mime) {
        'image/png' => [137, 80, 78, 71, 13, 10, 26, 10],
        'image/jpeg' => [255, 216, 255],
        _ => [80, 75, 3, 4],
      };
      if (data.length < signature.length ||
          signature.indexed.any((v) => data[v.$1] != v.$2)) {
        return invalid('확장자와 파일 내용이 일치하지 않아요.');
      }
      return OrderFile(id, file.name, mime, data);
    } catch (_) {
      return invalid('파일을 읽을 수 없어요. 다시 선택해 주세요.');
    }
  }
}

abstract interface class SummaryTransport {
  Future<Object?> extract(List<OrderFile> files);
  void cancel();
}

const contractVersion = 'order-summary.v2';

/// 서버 함수는 120초 안에 결과나 504(timeout)를 돌려준다. 앱은 그 응답을 받을
/// 수 있도록 조금 더 기다린 뒤 요청을 취소한다.
const summaryRequestTimeout = Duration(seconds: 130);

class ProjectSummaryTransport implements SummaryTransport {
  ProjectSummaryTransport({
    required this.project,
    required this.publishableKey,
    required this.accessToken,
    this.clientFactory = http.Client.new,
    this.onSessionExpired,
  });
  final Uri project;
  final String publishableKey;
  final Future<String?> Function() accessToken;
  final http.Client Function() clientFactory;
  final Future<void> Function()? onSessionExpired;
  http.Client? _client;
  int _generation = 0;
  @override
  void cancel() {
    _generation++;
    _client?.close();
    _client = null;
  }

  @override
  Future<Object?> extract(List<OrderFile> files) => _extract(files);

  Future<OrderSummary> extractTerraReview(
    List<OrderFile> files,
    String receipt,
  ) async {
    if (!kDebugMode ||
        !const bool.fromEnvironment('AGENT_UNCLE_TRANSFORMER_TERRA_REVIEW') ||
        files.isEmpty ||
        files.length > 2 ||
        files.any(
          (file) =>
              file.bytes == null ||
              (file.mime != 'image/png' && file.mime != 'image/jpeg'),
        ) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,768}\.[0-9a-f]{64}$').hasMatch(receipt)) {
      throw const SummaryFailure('사용 가능한 Terra 개발 검토가 없어요.');
    }
    try {
      final result = await _extract(
        files,
        terraReceipt: receipt,
      ).timeout(summaryRequestTimeout);
      return await OrderSummary.parse(
        result,
        files.map((file) => file.id).toList(),
      );
    } on TimeoutException {
      cancel();
      throw const SummaryFailure('Terra 검토 시간이 초과됐어요. 자동으로 다시 보내지 않아요.');
    }
  }

  Future<Object?> _extract(
    List<OrderFile> files, {
    String? terraReceipt,
  }) async {
    cancel();
    final attempt = _generation;
    if (project.scheme != 'https' ||
        project.host.isEmpty ||
        project.userInfo.isNotEmpty ||
        publishableKey.isEmpty) {
      throw const SummaryFailure('요약 서버 설정을 확인해 주세요.');
    }
    final token = await accessToken();
    if (token == null || token.isEmpty) {
      throw const SummaryFailure('로그인이 필요해요. 파일은 전송되지 않았어요.');
    }
    if (attempt != _generation) throw const SummaryFailure('요청을 취소했어요.');
    final client = clientFactory();
    _client = client;
    try {
      final request =
          http.Request(
              'POST',
              project.resolve(
                terraReceipt == null
                    ? '/functions/v1/order-summary'
                    : '/functions/v1/transformer-terra-review',
              ),
            )
            ..followRedirects = false
            ..headers.addAll({
              'content-type': 'application/json',
              'apikey': publishableKey,
              'authorization': 'Bearer $token',
              'x-transformer-review-receipt': ?terraReceipt,
            })
            ..body = jsonEncode({
              'version': contractVersion,
              'files': [
                for (final f in files)
                  {'id': f.id, 'mime': f.mime, 'data': base64Encode(f.bytes!)},
              ],
            });
      final response = await client.send(request);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > 2000000) {
          throw const SummaryFailure('요약 응답이 너무 커요.');
        }
        bytes.add(chunk);
      }
      final raw = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      Object? body;
      try {
        body = jsonDecode(raw);
      } on FormatException {
        body = null;
      }
      if (response.statusCode != 200) {
        if (response.statusCode == 401 && attempt == _generation) {
          await onSessionExpired?.call();
        }
        final code = body is Map ? body['error'] ?? body['code'] : null;
        final message = switch ((response.statusCode, code)) {
          (403, 'review_forbidden') ||
          (403, 'review_receipt') => '이 계정 또는 사진은 Terra 검토 대상으로 승인되지 않았어요.',
          (429, 'review_budget_exhausted') =>
            '이 Terra 검토는 이미 실행했거나 한도 2회에 도달했어요.',
          (503, 'review_disabled') => 'Terra 개발 검토 서버가 켜져 있지 않아요.',
          (401, _) || (403, _) => '로그인 세션이 만료됐어요. 다시 로그인해 주세요.',
          (404, 'NOT_FOUND') => '서버에서 주문서 분석 기능을 찾을 수 없어요. 관리자에게 문의해 주세요.',
          (429, _) => '요청이 많아요. 잠시 후 다시 시도해 주세요.',
          (504, _) || (_, 'timeout') => '분석 시간이 초과됐어요.',
          (413, _) => '첨부 파일이나 엑셀 내용이 너무 커요.',
          (_, 'version_mismatch') || (409, _) => '앱과 서버의 주문서 규격이 달라요.',
          (_, 'refused') => '모델이 이 자료의 분석을 거절했어요.',
          (_, 'incomplete') => '분석 결과가 끝까지 도착하지 않았어요.',
          (_, 'invalid_result') => '모델 결과가 주문서 규격과 일치하지 않아요.',
          (_, 'workbook') => '엑셀 시트 내용을 읽을 수 없어요.',
          (502, 'upstream') => '분석 모델이 요청을 처리하지 못했어요. 잠시 후 다시 시도해 주세요.',
          (503, _) => '요약 서비스에 연결할 수 없어요.',
          _ => '주문서를 분석하지 못했어요.',
        };
        throw SummaryFailure(
          message,
          source: body is Map && body['source'] is String
              ? body['source']
              : null,
        );
      }
      if (terraReceipt != null) {
        if (body is! Map ||
            body.length != 3 ||
            body['version'] != 'transformer-terra-review.v1' ||
            body['review_only'] != true ||
            body['summary'] is! Map) {
          throw const SummaryFailure('Terra 검토 응답의 안전 표시를 확인할 수 없어요.');
        }
        body = body['summary'];
      }
      if (body is! Map || body['version'] != contractVersion) {
        throw const SummaryFailure('서버 응답의 주문서 규격을 확인할 수 없어요.');
      }
      return body;
    } on SummaryFailure {
      rethrow;
    } catch (_) {
      throw const SummaryFailure('요약 서버에 연결할 수 없어요.');
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }
}

class OrderSummary {
  OrderSummary._(this.rows, this.sources);
  final List<Json> rows, sources;
  final filenames = <String, String>{};
  String sourceLabel(String id) => filenames[id] ?? id;

  // 여러 묶음이 같은 앱 자산을 공유한다. 사용자 응답은 캐시하지 않는다.
  static Json? _schema;

  static Future<OrderSummary> parse(Object? result, List<String> inputs) async {
    final schema = _schema ??=
        jsonDecode(
              await rootBundle.loadString(
                'supabase/functions/order-summary/contract/v2/result.schema.json',
              ),
            )
            as Json;
    _validateShape(schema, result);
    final doc = result as Json;
    final sources = (doc['sources'] as List).cast<Json>();
    final rows = (doc['rows'] as List).cast<Json>();
    if (sources.length != inputs.length ||
        !sources.indexed.every((e) => e.$2['id'] == inputs[e.$1]) ||
        rows.length > 1000) {
      _bad();
    }
    // 모델이 다른 사진의 행을 먼저 썼어도 사용자가 선택한 파일 순서로
    // 복원한다. 한 파일 안의 행 순서와 동일한 도매처의 반복은 유지한다.
    final bySource = {for (final id in inputs) id: <Json>[]};
    for (final row in rows) {
      final matches = bySource[row['source_id']];
      if (matches == null) _bad();
      matches.add(row);
      for (final field in row.keys) {
        if (row[field] == null &&
            !(row['review'] as List).any((issue) => issue['field'] == field)) {
          _bad();
        }
      }
      if (row['market'] == null &&
          row['vendor'] == null &&
          row['address'] == null) {
        _bad();
      }
    }
    for (final source in sources) {
      if ((source['notes'] as List).isEmpty &&
          bySource[source['id']]!.isEmpty) {
        _bad();
      }
    }
    return OrderSummary._([
      for (final group in bySource.values) ...group,
    ], sources);
  }

  static Never _bad() =>
      throw const SummaryFailure('요약 결과의 형식이나 원본 근거를 확인할 수 없어요.');

  /// v2가 사용하는 JSON Schema 키워드를 파일에서 직접 해석한다.
  static void _validateShape(Json schema, Object? value) {
    if (schema.keys.any(
      (k) => !{
        'type',
        'properties',
        'required',
        'additionalProperties',
        'items',
        'enum',
      }.contains(k),
    )) {
      _bad();
    }
    final types = schema['type'] is List
        ? schema['type'] as List
        : [schema['type']];
    final type = switch (value) {
      null => 'null',
      String() => 'string',
      int() => 'integer',
      List() => 'array',
      Map() => 'object',
      _ => '?',
    };
    if (!types.contains(type) ||
        schema['enum'] != null && !(schema['enum'] as List).contains(value)) {
      _bad();
    }
    if (value is String && (value.trim().isEmpty || value.length > 4000)) {
      _bad();
    }
    if (value is List) {
      if (value.length > 1000) _bad();
      for (final item in value) {
        _validateShape(schema['items'] as Json, item);
      }
    }
    if (value is Map) {
      final props = schema['properties'] as Json;
      if (!(schema['required'] as List).every(value.containsKey) ||
          value.keys.any((key) => !props.containsKey(key))) {
        _bad();
      }
      for (final key in value.keys) {
        _validateShape(props[key] as Json, value[key]);
      }
    }
  }
}
