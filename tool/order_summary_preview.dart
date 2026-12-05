// 합성 예시 전용 별도 진입점. 제품 앱(lib/main.dart)에서 가져오지 않는다.
import 'dart:convert';
import 'package:agent_uncle/features/order_summary/summary_app.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

void main() {
  final bytes = base64Decode(
    const String.fromEnvironment('SUMMARY_SYNTHETIC_PNG'),
  );
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Banner(
        message: '합성 미리보기',
        textStyle: const TextStyle(
          fontFamily: 'Paperlogy',
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
        location: BannerLocation.topStart,
        child: OrderSummaryApp(
          transport: _Preview(),
          picker: (source, _, _) async {
            if (source == OrderInputSource.workbook) {
              final sheet = base64Decode(
                const String.fromEnvironment('SUMMARY_SYNTHETIC_XLSX'),
              );
              if (sheet.isEmpty) return [];
              return [
                XFile.fromData(
                  sheet,
                  name: '합성 주문 예시.xlsx',
                  path: '합성 주문 예시.xlsx',
                ),
              ];
            }
            if (bytes.isEmpty) throw const FormatException('합성 PNG 설정 필요');
            return [
              XFile.fromData(bytes, name: '합성 주문 예시.png', path: '합성 주문 예시.png'),
            ];
          },
        ),
      ),
    ),
  );
}

class _Preview implements SummaryTransport {
  @override
  void cancel() {}
  @override
  Future<Object?> extract(List<OrderFile> files) async {
    await Future<void>.delayed(const Duration(milliseconds: 650));
    return {
      'version': contractVersion,
      'sources': [
        for (final file in files)
          {
            'id': file.id,
            'notes': ['합성 예시의 정해진 검토 결과입니다.'],
          },
      ],
      'rows': [
        for (final file in files)
          {
            'source_id': file.id,
            'location': '사진 중앙 주문 목록',
            'market': '합성상가',
            'vendor': '시험상점',
            'address': '가상1층',
            'product': '합성셔츠',
            'color': '파랑',
            'size': '중간',
            'quantity': 2,
            'unit_price': 1000,
            'amount': 2000,
            'kind': 'order',
            'review': [],
          },
      ],
    };
  }
}
