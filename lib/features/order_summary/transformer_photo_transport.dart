import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:http/http.dart' as http;

import 'summary_service.dart';
import 'transformer_review_export.dart';
import 'transformer_photo_client_stub.dart'
    if (dart.library.io) 'transformer_photo_client_native.dart';

const transformerPhotoLimit = 4;
const transformerPhotoBytes = 12 * 1024 * 1024;

typedef ReviewPhotoAnalyzer =
    Future<TransformerReviewExport> Function(List<OrderFile> photos);

/// Debug-only private Transformer bridge. Web never exposes this control.
class TransformerPhotoTransport {
  static const _demoHost = String.fromEnvironment(
    'AGENT_UNCLE_TRANSFORMER_DEMO_HOST',
  );
  static const _demoPort = int.fromEnvironment(
    'AGENT_UNCLE_TRANSFORMER_DEMO_PORT',
    defaultValue: 443,
  );
  static const usesPrivateServer = _demoHost != '';
  static const releasePilot = bool.fromEnvironment(
    'AGENT_UNCLE_TRANSFORMER_RELEASE_PILOT',
  );
  static const _releaseHost = String.fromEnvironment(
    'AGENT_UNCLE_TRANSFORMER_RELEASE_HOST',
  );
  static const _releasePort = 8443;
  static const demoTerraStub = bool.fromEnvironment(
    'AGENT_UNCLE_TRANSFORMER_TERRA_STUB',
  );
  static const _trustedCertificate = String.fromEnvironment(
    'AGENT_UNCLE_TRANSFORMER_LOCAL_CERT',
  );
  static const _token = String.fromEnvironment(
    'AGENT_UNCLE_TRANSFORMER_LOCAL_TOKEN',
  );

  static Future<TransformerReviewExport> analyze(List<OrderFile> photos) async {
    if (!kDebugMode ||
        (!usesPrivateServer && _trustedCertificate.isEmpty) ||
        !_validToken(_token)) {
      throw const SummaryFailure('로컬 Transformer가 설정되지 않았어요.');
    }
    final http.Client client;
    try {
      client = localTransformerClient(
        _trustedCertificate.isEmpty ? null : base64Decode(_trustedCertificate),
      );
    } catch (_) {
      throw const SummaryFailure('로컬 Transformer 인증서를 확인해 주세요.');
    }
    try {
      return await transfer(
        client,
        photos,
        token: _token,
        demoHost: _demoHost,
        demoPort: _demoPort,
      );
    } finally {
      client.close();
    }
  }

  static Future<OrderSummary> reviewInPrivateTerra(
    List<OrderFile> photos,
    String receipt,
  ) async {
    if (!kDebugMode ||
        !const bool.fromEnvironment('AGENT_UNCLE_TRANSFORMER_TERRA_REVIEW') ||
        !usesPrivateServer) {
      throw const SummaryFailure('비공개 Terra 검토가 설정되지 않았어요.');
    }
    final client = localTransformerClient(
      _trustedCertificate.isEmpty ? null : base64Decode(_trustedCertificate),
    );
    try {
      return await transferTerra(
        client,
        photos,
        receipt,
        token: _token,
        demoHost: _demoHost,
        demoPort: _demoPort,
        expectStub: demoTerraStub,
      ).timeout(summaryRequestTimeout);
    } on TimeoutException {
      throw const SummaryFailure('Terra 검토 시간이 초과됐어요. 자동 재전송은 없어요.');
    } on SummaryFailure {
      rethrow;
    } catch (_) {
      throw const SummaryFailure('비공개 Terra 검토 응답을 확인하지 못했어요.');
    } finally {
      client.close();
    }
  }

  static Future<TransformerReviewExport> analyzeReleasePilot(
    List<OrderFile> photos,
    Future<String?> Function() sessionToken,
  ) async {
    final token = await _releaseToken(sessionToken);
    final client = localTransformerClient(null);
    try {
      return await transfer(
        client,
        photos,
        token: token,
        demoHost: _releaseHost,
        demoPort: _releasePort,
        releaseSession: true,
      );
    } finally {
      client.close();
    }
  }

  static Future<OrderSummary> reviewReleasePilot(
    List<OrderFile> photos,
    String receipt,
    Future<String?> Function() sessionToken,
  ) async {
    final token = await _releaseToken(sessionToken);
    final client = localTransformerClient(null);
    try {
      return await transferTerra(
        client,
        photos,
        receipt,
        token: token,
        demoHost: _releaseHost,
        demoPort: _releasePort,
        releaseSession: true,
      ).timeout(summaryRequestTimeout);
    } on TimeoutException {
      throw const SummaryFailure('Terra 검토 시간이 초과됐어요. 자동 재전송은 없어요.');
    } finally {
      client.close();
    }
  }

  static Future<String> _releaseToken(Future<String?> Function() fetch) async {
    if (!releasePilot || _releaseHost.isEmpty) {
      throw const SummaryFailure('릴리즈 검토 시험이 설정되지 않았어요.');
    }
    final token = await fetch();
    if (token == null || !_validReleaseToken(token)) {
      throw const SummaryFailure('로그인이 필요해요. 사진은 전송되지 않았어요.');
    }
    return token;
  }

  @visibleForTesting
  static Future<OrderSummary> transferTerra(
    http.Client client,
    List<OrderFile> photos,
    String receipt, {
    required String token,
    required String demoHost,
    int demoPort = 443,
    bool expectStub = false,
    bool releaseSession = false,
  }) async {
    if (demoHost.isEmpty ||
        !_validAuth(token, demoHost, demoPort, releaseSession) ||
        (releaseSession && expectStub) ||
        photos.isEmpty ||
        photos.length > 2 ||
        !RegExp(r'^[A-Za-z0-9_-]{1,768}\.[0-9a-f]{64}$').hasMatch(receipt)) {
      throw const SummaryFailure('검토 가능한 첨부 또는 인증이 없어요.');
    }
    final endpoint = _endpoint(demoHost, demoPort, '/v1/terra-review');
    final payload = _photoPayload(photos);
    final request = http.Request('POST', endpoint)
      ..followRedirects = false
      ..headers.addAll({
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
        'accept': 'application/json',
        if (releaseSession) 'x-transformer-auth-lane': 'supabase',
        'x-transformer-review-receipt': receipt,
        'x-transformer-terra-confirm': 'yes',
        'x-transformer-terra-mode': expectStub ? 'stub' : 'live',
      })
      ..body = jsonEncode({
        'version': contractVersion,
        'files': [
          for (var i = 0; i < photos.length; i++)
            {'id': photos[i].id, ...payload[i]},
        ],
      });
    final response = await client.send(request);
    if (response.statusCode != 200) {
      throw SummaryFailure(switch (response.statusCode) {
        403 => '사진 또는 검토 확인표를 검증하지 못했어요.',
        429 => 'Terra 검토를 이미 했거나 두 번의 시연 한도에 도달했어요.',
        _ => '비공개 Terra 검토를 처리하지 못했어요. 자동 재전송은 없어요.',
      });
    }
    final raw = await _bounded(response, 2000000);
    if (response.headers['x-transformer-terra-provider'] !=
        (expectStub ? 'stub' : 'live')) {
      throw const SummaryFailure('Terra 시연 모드가 일치하지 않아요.');
    }
    final body = jsonDecode(utf8.decode(raw));
    if (body is! Map ||
        body.length != 3 ||
        body['version'] != 'transformer-terra-review.v1' ||
        body['review_only'] != true ||
        body['summary'] is! Map ||
        body['summary']['version'] != contractVersion) {
      throw const SummaryFailure('Terra 검토 응답의 안전 표시를 확인할 수 없어요.');
    }
    return OrderSummary.parse(
      body['summary'],
      photos.map((f) => f.id).toList(),
    );
  }

  @visibleForTesting
  static Future<TransformerReviewExport> transfer(
    http.Client client,
    List<OrderFile> photos, {
    required String token,
    String demoHost = '',
    int demoPort = 443,
    bool releaseSession = false,
  }) async {
    final endpoint = _endpoint(demoHost, demoPort, '/v1/review');
    final photoLimit = demoHost.isEmpty ? transformerPhotoLimit : 2;
    if (!_validAuth(token, demoHost, demoPort, releaseSession) ||
        photos.isEmpty ||
        photos.length > photoLimit) {
      throw SummaryFailure('검토 사진은 한 번에 1~$photoLimit장 선택해 주세요.');
    }
    final payload = _photoPayload(photos);
    try {
      return await _send(
        client,
        token,
        payload,
        endpoint,
        releaseSession,
      ).timeout(const Duration(minutes: 3));
    } on FormatException {
      throw const SummaryFailure('Transformer 검토 응답 형식이 맞지 않아요.');
    } on SummaryFailure {
      rethrow;
    } catch (_) {
      throw const SummaryFailure('Transformer에 연결할 수 없어요.');
    }
  }

  static Uri _endpoint(String demoHost, int demoPort, String path) {
    if (demoHost.isNotEmpty &&
        (!RegExp(
              r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.tail[a-z0-9]{1,24}\.ts\.net$',
            ).hasMatch(demoHost) ||
            demoPort < 1 ||
            demoPort > 65535)) {
      throw const SummaryFailure('비공개 Transformer 주소를 확인해 주세요.');
    }
    return Uri(
      scheme: 'https',
      host: demoHost.isEmpty ? '127.0.0.1' : demoHost,
      port: demoHost.isEmpty ? 18447 : demoPort,
      path: path,
    );
  }

  static List<Map<String, String>> _photoPayload(List<OrderFile> photos) {
    final payload = <Map<String, String>>[];
    var total = 0;
    for (final photo in photos) {
      final bytes = photo.bytes;
      if (photo.error != null ||
          bytes == null ||
          bytes.isEmpty ||
          bytes.length > maxFileBytes ||
          (photo.mime != 'image/png' && photo.mime != 'image/jpeg')) {
        throw const SummaryFailure('읽을 수 있는 PNG/JPEG 사진을 선택해 주세요.');
      }
      total += bytes.length;
      if (total > transformerPhotoBytes) {
        throw const SummaryFailure('검토 사진 합계는 12MB까지예요.');
      }
      payload.add({'mime': photo.mime, 'data': base64Encode(bytes)});
    }

    return payload;
  }

  static Future<TransformerReviewExport> _send(
    http.Client client,
    String token,
    List<Map<String, String>> payload,
    Uri endpoint,
    bool releaseSession,
  ) async {
    final request = http.Request('POST', endpoint)
      ..followRedirects = false
      ..headers.addAll({
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
        'accept': 'application/json',
        if (releaseSession) 'x-transformer-auth-lane': 'supabase',
      })
      ..body = jsonEncode({'version': 1, 'photos': payload});
    final response = await client.send(request);
    if (response.statusCode != 200) {
      throw const SummaryFailure('로컬 Transformer가 사진을 처리하지 못했어요.');
    }
    final parsed = TransformerReviewExport.parse(
      await _bounded(response, maxTransformerReviewBytes),
      terraReceipt: response.headers['x-transformer-review-receipt'],
    );
    if (parsed.positions.any((p) => p.page >= payload.length)) {
      throw const FormatException('page does not exist');
    }
    return parsed;
  }

  static Future<Uint8List> _bounded(
    http.StreamedResponse response,
    int limit,
  ) async {
    final result = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (result.length + chunk.length > limit) {
        throw const FormatException('oversize');
      }
      result.add(chunk);
    }
    return result.takeBytes();
  }

  static bool _validToken(String token) =>
      RegExp(r'^[0-9a-f]{64}$').hasMatch(token);

  static bool _validReleaseToken(String token) =>
      token.length <= 4096 &&
      RegExp(
        r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$',
      ).hasMatch(token);

  static bool _validAuth(String token, String host, int port, bool release) =>
      release
      ? host == _releaseHost &&
            port == _releasePort &&
            _validReleaseToken(token)
      : _validToken(token);
}
