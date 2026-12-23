import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import '../../core/media/native_gallery_batch.dart';
import 'market_catalog.dart';
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

enum OrderInputSource { photos, workbook, text }

typedef FilePicker =
    Future<List<XFile>> Function(
      OrderInputSource source,
      int limit,
      int remainingBytes,
    );
const maxFileBytes = 10 * 1024 * 1024;
const maxBatchBytes = 20 * 1024 * 1024;
const maxFiles = orderAttachmentLimit;
// 서버와 동일하게 UTF-16 코드 단위로 센다. 줄바꿈·탭은 표의 근거로 남긴다.
const maxOrderTextLength = 20000;
const _textRejected = '서버에서 텍스트 첨부를 받지 못했어요. 주문 내용과 서버의 텍스트 지원 여부를 확인해 주세요.';
final _invalidOrderControl = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]');
bool _validOrderText(String value) =>
    value.length <= maxOrderTextLength &&
    value.trim().isNotEmpty &&
    !_invalidOrderControl.hasMatch(value);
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
  if (source == OrderInputSource.text) {
    throw const SummaryFailure('텍스트는 주문서 입력란에 붙여넣어 주세요.');
  }
  if (limit < 1 || limit > maxFiles) {
    throw const SummaryFailure('파일은 한 번에 $maxFiles개까지 첨부할 수 있어요.');
  }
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
  const SummaryFailure(
    this.message, {
    this.source,
    this.canSplit = false,
    this.completedFiles = 0,
    this.deadlineSpent = false,
    this.jobRetryable = false,
    this.jobId,
    this.authenticationFailed = false,
    this.sessionExpired = false,
    this.reviewSources = const [],
  });
  final String message;
  final String? source;
  final bool canSplit, authenticationFailed, sessionExpired, deadlineSpent;
  final int completedFiles;
  final bool jobRetryable;
  final String? jobId;
  final List<String> reviewSources;
}

class OrderFile {
  const OrderFile(this.id, this.name, this.mime, this.bytes, [this.error]);
  factory OrderFile.fromText(String text, String id) {
    const name = '붙여넣은 주문.txt';
    const mime = 'text/plain';
    if (!_validOrderText(text)) {
      final reason = text.length > maxOrderTextLength
          ? '텍스트는 한 번에 $maxOrderTextLength자까지 입력할 수 있어요.'
          : text.trim().isEmpty
          ? '주문 내용을 입력해 주세요.'
          : '텍스트에 읽을 수 없는 문자가 있어요.';
      return OrderFile(id, name, mime, null, reason);
    }
    return OrderFile(id, name, mime, utf8.encode(text));
  }
  final String id, name, mime;
  final Uint8List? bytes;
  final String? error;

  bool get _canSubmit {
    final data = bytes;
    if (data == null ||
        error != null ||
        data.isEmpty ||
        data.length > maxFileBytes) {
      return false;
    }
    if (mime != 'text/plain') return true;
    if (data.length > maxOrderTextLength * 3) return false;
    try {
      return _validOrderText(utf8.decode(data));
    } on FormatException {
      return false;
    }
  }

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

// 파일 선택기를 통하지 않는 붙여넣기와 재시도에도 같은 합산 한도를 적용한다.
void _validateAttachments(List<OrderFile> files, {bool resume = false}) {
  if ((!resume && files.isEmpty) ||
      files.length > maxFiles ||
      files.map((file) => file.id).toSet().length != files.length ||
      files.any((file) => !file._canSubmit)) {
    throw const SummaryFailure('분석할 첨부 파일을 확인해 주세요.');
  }
  if (files.fold<int>(0, (sum, file) => sum + file.bytes!.length) >
      maxBatchBytes) {
    throw const SummaryFailure('첨부 파일의 합계는 20MB까지예요.');
  }
}

abstract interface class SummaryTransport {
  Future<Object?> extract(List<OrderFile> files);
  void cancel();
}

const contractVersion = 'order-summary.v1';

/// 서버 함수는 120초 안에 결과나 504(timeout)를 돌려준다. 앱은 그 응답을 받을
/// 수 있도록 조금 더 기다린 뒤 요청을 취소한다.
const summaryRequestTimeout = Duration(seconds: 130);
const _targetFilesPerRequest = 3;
// The existing server quota allows at most five requests per minute. This
// bounds one extraction attempt, but does not assume other requests are absent.
const _maxRequestsPerAttempt = 5;

int _initialRequestCount(int fileCount) =>
    ((fileCount + _targetFilesPerRequest - 1) ~/ _targetFilesPerRequest).clamp(
      1,
      _maxRequestsPerAttempt,
    );

int _requestBudget(int fileCount) => fileCount <= 1
    ? 1
    : (_initialRequestCount(fileCount) + 2).clamp(1, _maxRequestsPerAttempt);

Duration projectSummaryTimeout(int fileCount) =>
    summaryRequestTimeout * _requestBudget(fileCount);

Queue<List<OrderFile>> _planGroups(List<OrderFile> files) {
  final count = _initialRequestCount(files.length);
  final groups = Queue<List<OrderFile>>();
  var start = 0;
  for (var i = 0; i < count; i++) {
    // Avoid a 3+3+1 tail when a 3+2+2 plan has lower peak output pressure.
    final size = files.length ~/ count + (i < files.length % count ? 1 : 0);
    groups.add(files.sublist(start, start + size));
    start += size;
  }
  return groups;
}

// Short-lived results stay in-memory within the open attachments dialog. They
// are never returned to the UI until every source has a validated response.
class _AnalysisResume {
  _AnalysisResume(this.token, List<OrderFile> files)
    : files = List.unmodifiable(files);
  final String token;
  final List<OrderFile> files;
  final sources = <String, Json>{};
  final rows = <String, List<Json>>{};
  DateTime updatedAt = DateTime.now();

  bool matches(String currentToken, List<OrderFile> currentFiles) =>
      token == currentToken &&
      DateTime.now().difference(updatedAt) < const Duration(minutes: 15) &&
      files.length == currentFiles.length &&
      files.indexed.every(
        (entry) => identical(entry.$2, currentFiles[entry.$1]),
      );

  void save(OrderSummary group) {
    for (final source in group.sources) {
      final id = source['id'] as String;
      sources[id] = source;
      rows[id] = [];
    }
    for (final row in group.rows) {
      rows[row['source_id'] as String]!.add(row);
    }
    updatedAt = DateTime.now();
  }
}

typedef PhotoScanner = Future<List<Json>> Function(Uint8List bytes);

Future<List<Json>> _nativePhotoScan(Uint8List bytes) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return [];
  const channel = MethodChannel('agent_uncle/order_photo_ocr');
  final result = await channel.invokeListMethod<Object?>('addresses', {
    'bytes': bytes,
    // 한 글자 약칭은 부분 일치만으로 주소 힌트를 만들지 않는다.
    'catalog': [
      for (final market in orderMarketAliases.entries)
        if (!isReviewOnlyMarket(market.key))
          for (final token in [market.key, ...market.value])
            if (orderMarketKey(token).length > 1) orderMarketKey(token),
    ],
  });
  return [
    for (final item in result ?? const [])
      if (item is Map) Map<String, dynamic>.from(item),
  ];
}

class ProjectSummaryTransport implements SummaryTransport {
  ProjectSummaryTransport({
    required this.project,
    required this.publishableKey,
    required this.accessToken,
    this.clientFactory = http.Client.new,
    this.onSessionExpired,
    this.requestTimeout = summaryRequestTimeout,
    this.photoScanner = _nativePhotoScan,
    this.onTimings,
    this.enableJobs = false,
    this.jobPollInterval = const Duration(seconds: 3),
  });
  final Uri project;
  final String publishableKey;
  final Future<String?> Function() accessToken;
  final http.Client Function() clientFactory;
  final Future<void> Function()? onSessionExpired;
  final Duration requestTimeout;
  final PhotoScanner photoScanner;
  // Optional instrumentation; only numeric duration/count fields are exposed.
  final void Function(Map<String, int>)? onTimings;
  final bool enableJobs;
  final Duration jobPollInterval;
  List<OrderFile> _jobUploads = [];
  String? _jobKey, _jobUploadsId;
  Uri get _jobUri => project.resolve('/functions/v1/order-summary');

  Future<bool> supportsJobs() async {
    if (!enableJobs ||
        project.scheme != 'https' ||
        project.userInfo.isNotEmpty) {
      return false;
    }
    final client = clientFactory();
    try {
      final req = http.Request('OPTIONS', _jobUri)..followRedirects = false;
      req.headers['apikey'] = publishableKey;
      final r = await client.send(req).timeout(const Duration(seconds: 2));
      unawaited(r.stream.listen((_) {}).cancel());
      return r.statusCode == 204 && r.headers['x-order-summary-jobs'] == '1';
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  Future<OrderSummary> durableSummary(
    List<OrderFile> files, {
    void Function(int completed, int total)? onProgress,
    bool retry = false,
    String? retryJobId,
  }) async {
    // Existing receipts are resumed by ID, without resubmitting attachments.
    _validateAttachments(files, resume: true);
    _stopRequest();
    final attempt = _generation;
    final client = clientFactory();
    _client = client;
    String? knownJobId = retryJobId;
    var startDispatched = false;

    SummaryFailure connectionFailure() => SummaryFailure(
      knownJobId != null
          ? '진행 중인 분석에 연결하지 못했어요. 이전 분석에서 같은 작업을 다시 확인해 주세요.'
          : files.isNotEmpty
          ? startDispatched
                ? '서버 접수 응답을 받지 못했어요. 첨부를 그대로 두고 다시 누르면 같은 요청을 확인해요.'
                : '분석 요청을 보내지 못했어요. 연결을 확인한 뒤 같은 첨부로 다시 시도해 주세요.'
          : '이전 분석을 조회하지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요.',
      jobId: knownJobId,
    );

    Future<Json?> call(Json packet) async {
      _checkActive(attempt);
      final token = await accessToken();
      _checkActive(attempt);
      if (token == null || token.isEmpty) {
        throw const SummaryFailure('로그인한 계정으로 다시 열어 주세요.');
      }
      final req = http.Request('POST', _jobUri)..followRedirects = false;
      req.headers.addAll({
        'authorization': 'Bearer $token',
        'apikey': publishableKey,
        'content-type': 'application/json',
        'x-order-summary-job': '1',
      });
      req.body = jsonEncode(packet);
      if (packet['job_op'] == 'start') startDispatched = true;
      final r = await client.send(req).timeout(const Duration(seconds: 40));
      final bytes = BytesBuilder();
      await for (final chunk in r.stream.timeout(const Duration(seconds: 30))) {
        _checkActive(attempt);
        if (bytes.length + chunk.length > 2000000) {
          throw const SummaryFailure('저장된 분석 결과가 너무 커요.');
        }
        bytes.add(chunk);
      }
      _checkActive(attempt);
      if ((await accessToken())?.isNotEmpty != true) {
        throw const SummaryFailure('분석을 시작한 계정으로 다시 열어 주세요.');
      }
      _checkActive(attempt);
      if (r.statusCode == 404 && packet['job_op'] == 'latest') return null;
      if (r.statusCode == 400 &&
          packet['job_op'] == 'start' &&
          files.any((file) => file.mime == 'text/plain')) {
        throw const SummaryFailure(_textRejected);
      }
      if (r.statusCode == 401 || r.statusCode == 403) {
        throw SummaryFailure(
          '로그인 상태를 확인하지 못했어요. 같은 계정으로 다시 로그인해 주세요.',
          jobId: knownJobId,
          authenticationFailed: true,
        );
      }
      if (r.statusCode == 409 && packet['job_op'] == 'start') {
        final rejected = jsonDecode(utf8.decode(bytes.takeBytes()));
        if (rejected is Json && rejected.length == 1) {
          if (rejected['error'] == 'busy') {
            throw const SummaryFailure(
              '새 분석을 지금 접수할 수 없어요. 다시 첨부하기 전에 이전 분석에서 진행 상태를 확인해 주세요.',
            );
          }
          if (rejected['error'] == 'conflict') {
            throw const SummaryFailure(
              '첨부가 기존 요청과 일치하지 않아 새 분석을 접수하지 않았어요. 이전 분석에서 기존 작업을 확인해 주세요.',
            );
          }
        }
        throw connectionFailure();
      }
      if (r.statusCode != 200 && r.statusCode != 202) {
        throw connectionFailure();
      }
      final result = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (result is! Json) throw connectionFailure();
      return result;
    }

    try {
      Json? state;
      if (files.isEmpty) {
        state = await call(
          retryJobId == null
              ? {'job_op': 'latest'}
              : {'job_op': 'status', 'id': retryJobId},
        );
        if (state == null) throw const SummaryFailure('이어 볼 분석 작업이 없어요.');
        if (retry &&
            state['state'] == 'needs_review' &&
            state['retryable'] == true) {
          state = await call({'job_op': 'retry', 'id': state['id']});
        }
      } else {
        if (_jobKey == null ||
            files.length != _jobUploads.length ||
            files.indexed.any((e) => !identical(e.$2, _jobUploads[e.$1]))) {
          final rng = Random.secure();
          final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
          bytes[6] = (bytes[6] & 0x0f) | 0x40;
          bytes[8] = (bytes[8] & 0x3f) | 0x80;
          final h = bytes
              .map((b) => b.toRadixString(16).padLeft(2, '0'))
              .join();
          _jobKey =
              '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
          _jobUploads = List.of(files);
          _jobUploadsId = null;
        }
        state = await call({
          'job_op': 'start',
          'key': _jobKey,
          'groups': [
            for (final group in _planGroups(files))
              [
                for (final f in group)
                  {'id': f.id, 'mime': f.mime, 'data': base64Encode(f.bytes!)},
              ],
          ],
        });
      }
      while (state != null) {
        final ids = state['source_ids'];
        final id = state['id'];
        final completed = state['completed'];
        final total = state['total'];
        if (id is! String ||
            ids is! List ||
            ids.any((i) => i is! String) ||
            total is! int ||
            completed is! int ||
            completed < 0 ||
            completed > total ||
            ids.length != total) {
          break;
        }
        knownJobId = id;
        if (files.isNotEmpty) _jobUploadsId = id;
        onProgress?.call(completed, total);
        if (state['state'] == 'complete' && completed == total) {
          final result = await OrderSummary.parse(
            state['result'],
            ids.cast<String>(),
          );
          if ((await accessToken())?.isNotEmpty != true) {
            throw const SummaryFailure('분석을 시작한 계정으로 다시 열어 주세요.');
          }
          _checkActive(attempt);
          _jobUploads = [];
          _jobUploadsId = _jobKey = null;
          result.jobId = id;
          return result;
        }
        if (state['state'] == 'needs_review') {
          final review = state['source_states'];
          final atDailyLimit = state['block_reason'] == 'daily_quota';
          final reviewSources = <String>[];
          final localNames = {
            if (_jobUploadsId == id)
              for (final f in _jobUploads) f.id: f.name,
          };
          if (review is List &&
              review.length == ids.length &&
              review.indexed.every(
                (entry) =>
                    entry.$2 is Map &&
                    entry.$2['id'] == ids[entry.$1] &&
                    [
                      'confirmed',
                      'review',
                      'failed',
                      'pending',
                    ].contains(entry.$2['state']),
              ) &&
              review.where((entry) => entry['state'] == 'confirmed').length ==
                  completed) {
            for (final (index, source) in review.indexed) {
              if (source is Map &&
                  source['id'] == ids[index] &&
                  (['review', 'failed'].contains(source['state']) ||
                      atDailyLimit && source['state'] == 'pending')) {
                final name = localNames[ids[index]] ?? '첨부 ${index + 1}번';
                reviewSources.add(
                  source['state'] == 'pending' ? '$name (한도로 미처리)' : name,
                );
              }
            }
          }
          final progress = '검증한 $completed/$total장이 보관돼 있어요. 아직 최종 결과는 없어요.';
          throw SummaryFailure(
            !atDailyLimit
                ? progress
                : '일일 분석 한도에 도달했어요. $progress '
                      '${state['can_resume_after_reset'] == true ? '한도가 초기화된 뒤 기존 분석을 확인해 주세요.' : '이 작업의 보관 기간은 한도 초기화 전에 끝나요.'}',
            jobRetryable: !atDailyLimit && state['retryable'] == true,
            jobId: id,
            reviewSources: List.unmodifiable(reviewSources),
          );
        }
        if (state['state'] != 'queued' && state['state'] != 'running') break;
        await Future<void>.delayed(jobPollInterval);
        state = await call({'job_op': 'status', 'id': id});
      }
      throw connectionFailure();
    } on TimeoutException {
      throw connectionFailure();
    } on http.ClientException {
      _checkActive(attempt);
      throw connectionFailure();
    } on FormatException {
      throw connectionFailure();
    } finally {
      if (identical(_client, client)) {
        _client = null;
        client.close();
      }
    }
  }

  http.Client? _client;
  _AnalysisResume? _resume;
  int _generation = 0;

  void _stopRequest() {
    _generation++;
    _client?.close();
    _client = null;
  }

  @override
  void cancel() {
    _resume = null;
    _stopRequest();
  }

  void discardCheckedGroups() => _resume = null;

  // Internal timeout stops pending requests without discarding checked groups.
  void stopForDeadline() => _stopRequest();

  @override
  Future<Object?> extract(List<OrderFile> files) => extractWithProgress(files);

  Future<Object?> extractWithProgress(
    List<OrderFile> files, {
    void Function(int completed)? onProgress,
  }) async {
    _stopRequest();
    final attempt = _generation;
    if (project.scheme != 'https' ||
        project.host.isEmpty ||
        project.userInfo.isNotEmpty ||
        publishableKey.isEmpty) {
      throw const SummaryFailure('요약 서버 설정을 확인해 주세요.');
    }
    _validateAttachments(files);
    final token = await accessToken();
    _checkActive(attempt);
    if (token == null || token.isEmpty) {
      _resume = null;
      throw const SummaryFailure('로그인이 필요해요. 파일은 전송되지 않았어요.');
    }
    final previous = _resume;
    final resume = previous != null && previous.matches(token, files)
        ? previous
        : _AnalysisResume(token, files);
    _resume = resume;
    final pending = Queue<List<OrderFile>>();
    final budget = _requestBudget(files.length);
    for (final planned in _planGroups(files)) {
      final remaining = planned
          .where((file) => !resume.sources.containsKey(file.id))
          .toList(growable: false);
      if (remaining.isNotEmpty) pending.add(remaining);
    }

    final client = clientFactory();
    _client = client;
    // Larger batches overlap waiting on the edge, but keep a fixed limit to
    // avoid flooding the account's existing five-requests/minute quota.
    final parallel = files.length >= 10 ? 2 : 1;
    var requests = 0;
    final scanned = <String, Future<List<Json>>>{};
    final readyHints = <String, List<Json>>{};
    var scanExpired = false;
    Future<bool>? opticalSupport;
    Future<List<Json>> hintsFor(OrderFile file) {
      if (!file.mime.startsWith('image/') || scanExpired) {
        return Future.value([]);
      }
      return scanned.putIfAbsent(file.id, () async {
        try {
          final hints = await photoScanner(file.bytes!).timeout(
            const Duration(seconds: 2),
            onTimeout: () {
              scanExpired = true;
              return <Json>[];
            },
          );
          return readyHints[file.id] = [
            for (final (index, item) in hints.take(32).indexed)
              if (item['address'] case final String address)
                if (address.length <= 32 &&
                    item['x'] is int &&
                    item['y'] is int)
                  {
                    'line': index + 1,
                    'address': address,
                    'x': item['x'],
                    'y': item['y'],
                  },
          ];
        } catch (_) {
          return [];
        }
      });
    }

    Future<SummaryFailure?> runGroup(List<OrderFile> group) async {
      final watch = Stopwatch()..start();
      final timings = <String, int>{'files': group.length};
      try {
        final hints = await Future.wait(group.map(hintsFor)).timeout(
          const Duration(milliseconds: 450),
          onTimeout: () {
            scanExpired = true;
            return group
                .map((file) => readyHints[file.id] ?? <Json>[])
                .toList();
          },
        );
        timings['local_ocr_ms'] = watch.elapsedMilliseconds;
        final supported =
            !hints.any((hint) => hint.isNotEmpty) ||
            await (opticalSupport ??= _supportsOpticalHints(client));
        final uploadHints = supported
            ? hints
            : group.map((_) => <Json>[]).toList();
        _checkActive(attempt);
        final httpStarted = watch.elapsedMilliseconds;
        timings['prepare_ms'] = httpStarted;
        Object? body;
        try {
          body = await _extractGroup(
            client,
            token,
            group,
            attempt,
            uploadHints,
            timings,
          ).timeout(requestTimeout);
        } finally {
          timings['http_wall_ms'] = watch.elapsedMilliseconds - httpStarted;
        }
        _checkActive(attempt);
        final parseStarted = watch.elapsedMilliseconds;
        final result = await OrderSummary.parse(body, [
          for (final file in group) file.id,
        ]);
        _checkActive(attempt);
        timings['client_validate_ms'] =
            watch.elapsedMilliseconds - parseStarted;
        resume.save(result);
        onProgress?.call(resume.sources.length);
        return null;
      } on TimeoutException {
        return const SummaryFailure('분석 시간이 초과됐어요.', deadlineSpent: true);
      } on SummaryFailure catch (error) {
        return error;
      } finally {
        timings['wall_ms'] = watch.elapsedMilliseconds;
        try {
          onTimings?.call(Map.unmodifiable(timings));
        } catch (_) {
          // Observability must never affect ordering or safety.
        }
      }
    }

    try {
      onProgress?.call(resume.sources.length);
      final active = <int, Future<(int, List<OrderFile>, SummaryFailure?)>>{};
      SummaryFailure? terminal;
      void fill() {
        while (terminal == null &&
            active.length < parallel &&
            pending.isNotEmpty &&
            requests < budget) {
          final group = pending.removeFirst();
          final slot = ++requests;
          active[slot] = runGroup(group).then((error) => (slot, group, error));
        }
      }

      fill();
      while (active.isNotEmpty) {
        // Keep two lanes busy without waiting for both members of a wave.
        final (slot, group, error) = await Future.any(active.values);
        active.remove(slot);
        _checkActive(attempt);
        if (error?.authenticationFailed == true) {
          _resume = null;
          if (error!.sessionExpired) {
            await onSessionExpired?.call();
            _checkActive(attempt);
          }
          throw const SummaryFailure(
            '로그인 세션이 만료됐어요. 다시 로그인해 주세요.',
            authenticationFailed: true,
          );
        }
        if (resume.rows.values.fold<int>(0, (n, rows) => n + rows.length) >
            1000) {
          _resume = null;
          throw const SummaryFailure('품목이 너무 많아요. 주문서를 나눠서 분석해 주세요.');
        }
        if (error != null &&
            terminal == null &&
            error.canSplit &&
            !error.deadlineSpent &&
            group.length > 1 &&
            requests + pending.length + 2 <= budget) {
          final middle = group.length ~/ 2;
          pending.addFirst(group.sublist(middle));
          pending.addFirst(group.sublist(0, middle));
        } else if (error != null) {
          final singleImage =
              error.canSplit &&
              group.length == 1 &&
              group.single.mime.startsWith('image/');
          terminal ??= SummaryFailure(
            singleImage
                ? '${group.single.name}: ${error.message} 품목이 많은 사진은 나눠서 추가해 주세요.'
                : error.message,
            source: singleImage ? group.single.id : error.source,
            deadlineSpent: error.deadlineSpent,
          );
        }
        fill();
      }
      if (terminal != null) {
        throw SummaryFailure(
          terminal.message,
          source: terminal.source,
          completedFiles: resume.sources.length,
        );
      }
      _checkActive(attempt);
      final result = {
        'version': contractVersion,
        'rows': [for (final file in files) ...resume.rows[file.id]!],
        'sources': [for (final file in files) resume.sources[file.id]!],
      };
      _resume = null;
      return result;
    } finally {
      if (identical(_client, client)) {
        _generation++;
        _client = null;
        client.close();
      }
    }
  }

  void _checkActive(int attempt) {
    if (attempt != _generation) throw const SummaryFailure('요청을 취소했어요.');
  }

  // Only send v1's optional fields after an explicit no-body capability
  // handshake. Old servers, redirects, gateways and timeouts keep the exact
  // old wire format; never retry a real upload on a generic 400.
  Future<bool> _supportsOpticalHints(http.Client client) async {
    try {
      final request =
          http.Request(
              'OPTIONS',
              project.resolve('/functions/v1/order-summary'),
            )
            ..followRedirects = false
            ..headers['apikey'] = publishableKey;
      final response = await client
          .send(request)
          .timeout(const Duration(milliseconds: 900));
      unawaited(response.stream.listen((_) {}).cancel());
      return response.statusCode == 204 &&
          response.headers['x-order-summary-ocr'] == '1';
    } catch (_) {
      return false;
    }
  }

  Future<Object?> _extractGroup(
    http.Client client,
    String token,
    List<OrderFile> files,
    int attempt,
    List<List<Json>> hints,
    Map<String, int> timings,
  ) async {
    try {
      final request =
          http.Request('POST', project.resolve('/functions/v1/order-summary'))
            ..followRedirects = false
            ..headers.addAll({
              'content-type': 'application/json',
              'apikey': publishableKey,
              'authorization': 'Bearer $token',
            })
            ..body = jsonEncode({
              'version': contractVersion,
              'files': [
                for (final (index, f) in files.indexed)
                  {
                    'id': f.id,
                    'mime': f.mime,
                    'data': base64Encode(f.bytes!),
                    if (hints[index].isNotEmpty) 'ocr': hints[index],
                  },
              ],
            });
      final response = await client.send(request);
      _checkActive(attempt);
      final serverTiming = response.headers['server-timing'] ?? '';
      for (final entry in RegExp(
        r'(?:^|,\s*)(auth|input|model_ttfb|model_body|check|total);dur=(\d{1,8})(?=,|$)',
      ).allMatches(serverTiming)) {
        timings['edge_${entry[1]}_ms'] = int.parse(entry[2]!);
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        _checkActive(attempt);
        if (bytes.length + chunk.length > 2000000) {
          throw const SummaryFailure('요약 응답이 너무 커요.');
        }
        bytes.add(chunk);
      }
      _checkActive(attempt);
      final raw = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      Object? body;
      try {
        body = jsonDecode(raw);
      } on FormatException {
        body = null;
      }
      if (response.statusCode != 200) {
        final code = body is Map ? body['error'] ?? body['code'] : null;
        final message = switch ((response.statusCode, code)) {
          (400, 'input') when files.any((file) => file.mime == 'text/plain') =>
            _textRejected,
          (401, _) || (403, _) => '로그인 세션이 만료됐어요. 다시 로그인해 주세요.',
          (404, 'NOT_FOUND') => '서버에서 주문서 분석 기능을 찾을 수 없어요. 관리자에게 문의해 주세요.',
          (429, _) => '요청이 많아요. 잠시 후 다시 시도해 주세요.',
          (504, _) || (_, 'timeout') => '분석 시간이 초과됐어요.',
          (413, _) => '첨부 파일이나 입력한 내용이 너무 커요.',
          (_, 'version_mismatch') || (409, _) => '앱과 서버의 주문서 규격이 달라요.',
          (_, 'refused') => '모델이 이 자료의 분석을 거절했어요.',
          (_, 'incomplete') => '분석 결과가 끝까지 도착하지 않았어요.',
          (_, 'invalid_result') => '모델 결과가 주문서 규격과 일치하지 않아요.',
          (_, 'workbook') => '엑셀 시트 내용을 읽을 수 없어요.',
          (502, 'upstream') => '분석 모델이 요청을 처리하지 못했어요. 잠시 후 다시 시도해 주세요.',
          (503, _) => '요약 서비스에 연결할 수 없어요.',
          _ => '주문서를 분석하지 못했어요.',
        };
        final source = body is Map ? body['source'] : null;
        throw SummaryFailure(
          message,
          source: source is String && files.any((file) => file.id == source)
              ? source
              : null,
          sessionExpired: response.statusCode == 401,
          authenticationFailed:
              response.statusCode == 401 || response.statusCode == 403,
          deadlineSpent:
              response.statusCode == 504 &&
              body is Map &&
              body['deadline_spent'] == true,
          canSplit:
              !(body is Map && body['split_exhausted'] == true) &&
              ((response.statusCode == 504 && code == 'timeout') ||
                  (response.statusCode == 502 &&
                      (code == 'incomplete' || code == 'invalid_result'))),
        );
      }
      if (body is! Map || body['version'] != contractVersion) {
        throw const SummaryFailure('서버 응답의 주문서 규격을 확인할 수 없어요.');
      }
      return body;
    } on SummaryFailure {
      rethrow;
    } catch (_) {
      _checkActive(attempt);
      throw const SummaryFailure('요약 서버에 연결할 수 없어요.');
    }
  }
}

class OrderSummary {
  OrderSummary._(this.rows, this.sources);
  final List<Json> rows, sources;
  String? jobId;
  final filenames = <String, String>{};
  String sourceLabel(String id) => filenames[id] ?? id;

  static Future<OrderSummary> parse(Object? result, List<String> inputs) async {
    final schema =
        jsonDecode(
              await rootBundle.loadString(
                'supabase/functions/order-summary/contract/v1/result.schema.json',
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
    for (final row in rows) {
      if (!inputs.contains(row['source_id'])) _bad();
      for (final field in row.keys) {
        if (row[field] == null &&
            !(row['review'] as List).any((issue) => issue['field'] == field)) {
          _bad();
        }
      }
      if ([
        'quantity',
        'unit_price',
        'amount',
      ].any((k) => row[k] != null && (row[k] < 0 || row[k] > 1000000000000))) {
        _bad();
      }
    }
    for (final source in sources) {
      if ((source['notes'] as List).isEmpty &&
          !rows.any((row) => row['source_id'] == source['id'])) {
        _bad();
      }
    }
    return OrderSummary._([for (final row in rows) Json.of(row)], sources);
  }

  static Never _bad() =>
      throw const SummaryFailure('요약 결과의 형식이나 원본 근거를 확인할 수 없어요.');

  /// v1이 사용하는 JSON Schema 키워드를 파일에서 직접 해석한다.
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
