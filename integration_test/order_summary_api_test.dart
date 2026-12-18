import 'dart:convert';
import 'package:agent_uncle/features/order_summary/summary_app.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const inputs = {
    'xlsx': String.fromEnvironment('SUMMARY_SYNTHETIC_XLSX'),
    'png': String.fromEnvironment('SUMMARY_SYNTHETIC_PNG'),
  };
  const port = int.fromEnvironment('SUMMARY_TEST_PORT');
  for (final input in inputs.entries) {
    testWidgets('인증된 앱 요청과 합성 ${input.key}의 서버 응답을 검증한다', (tester) async {
      final service = ProjectSummaryTransport(
        project: Uri.https('synthetic.invalid'),
        publishableKey: 'synthetic-public',
        accessToken: () async => 'synthetic-session',
        clientFactory: () => MockClient((request) async {
          expect(
            request.url,
            Uri.https('synthetic.invalid', '/functions/v1/order-summary'),
          );
          return http.post(
            Uri.http('127.0.0.1:$port', '/functions/v1/order-summary'),
            headers: request.headers,
            body: request.bodyBytes,
          );
        }),
      );
      await tester.pumpWidget(
        OrderSummaryApp(
          transport: service,
          picker: (_, _, _) async => [
            XFile.fromData(
              base64Decode(input.value),
              name: '합성.${input.key}',
              path: '합성.${input.key}',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(input.key == 'png' ? '사진 보관함' : '엑셀 파일'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('추가 완료'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('분석 요청'));
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (find.text('합성 도매처 · 가상 위치 가 (3)').evaluate().isEmpty &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('합성 도매처 · 가상 위치 가 (3)'), findsOneWidget);
      await tester.tap(find.text('합성 도매처 · 가상 위치 가 (3)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('주소의 마지막 글자 확인 필요'), findsOneWidget);
    }, skip: input.value.isEmpty || port <= 0);
  }
}
