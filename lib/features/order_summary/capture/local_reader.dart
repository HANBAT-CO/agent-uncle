import 'dart:convert';

import 'package:flutter/services.dart';

import '../personal_terms.dart';
import '../summary_service.dart';
import 'screens.dart';
import 'review_advisor.dart';

/// 어떤 실패도 서버 업로드로 전환하지 않는다.
Future<Json> readScreen(Uint8List bytes) async {
  const channel = MethodChannel('agent_uncle/order_photo_ocr');
  final raw = await channel.invokeMethod<String>('screenText', {
    'bytes': bytes,
  });
  if (raw == null) throw const FormatException();
  return jsonDecode(raw) as Json;
}

Future<Json> readCapturePage(
  OrderFile file,
  PersonalTerms terms, {
  Future<Json> Function(Uint8List) reader = readScreen,
  ReviewAdvisor? advisor,
}) async {
  if (file.bytes == null || !['image/png', 'image/jpeg'].contains(file.mime)) {
    throw const FormatException('PNG, JPEG 캡처를 선택해 주세요.');
  }
  final page = await reader(file.bytes!);
  final result = parseScreen(page, file.id, terms: terms);
  for (final row in (result['rows'] as List).cast<Json>()) {
    final suggestion = await suggestReviewName(row, terms, advisor);
    if (suggestion != null) row['suggestedVendor'] = suggestion;
    row.remove('alternatives');
  }
  return result;
}
