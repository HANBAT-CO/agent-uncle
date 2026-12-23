import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/document_reader_test.dart' show syntheticOrderBook;
import '../test/support/unified_order_scenario.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('주문서 가져오기 · 기기 내 텍스트와 XLSX를 편집하고 확인', (tester) async {
    final folder = await Directory.systemTemp.createTemp('order-check-');
    try {
      final file = await File(
        '${folder.path}/주문.xlsx',
      ).writeAsBytes(syntheticOrderBook());
      await runOrderScenario(tester, workbook: XFile(file.path));
    } finally {
      await folder.delete(recursive: true);
    }
  });
}
