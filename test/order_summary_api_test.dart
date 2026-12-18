import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_uncle/core/config/supabase_config.dart';
import 'package:agent_uncle/features/order_summary/summary_app.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/features/order_summary/summary_session.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final file = OrderFile(
    'b1-1',
    '합성 원본 이름.png',
    'image/png',
    Uint8List.fromList([1, 2, 3]),
  );
  ProjectSummaryTransport service(
    Future<http.Response> Function(http.Request) send, {
    String? token = 'session',
  }) => ProjectSummaryTransport(
    project: Uri.https('project.invalid'),
    publishableKey: 'publishable',
    accessToken: () async => token,
    clientFactory: () => MockClient(send),
  );
  test('공개 Flutter 설정에서 HTTPS 프로젝트 주소와 publishable key를 읽는다', () {
    if (const bool.fromEnvironment('VERIFY_TASK8_DOTENV')) {
      expect(const bool.hasEnvironment('SUPABASE_URL'), true);
      expect(const bool.hasEnvironment('SUPABASE_PUBLISHABLE_KEY'), true);
    }
    expect(Uri.parse(SupabaseConfig.url).scheme, 'https');
    expect(SupabaseConfig.publishableKey.startsWith('sb_publishable_'), true);
  });
  test('앱이 프로젝트의 인증 엔드포인트에 v2 및 선택한 파일만 전송한다', () async {
    final result = jsonDecode(
      File('test/fixtures/order_summary_response.json').readAsStringSync(),
    );
    final transport = service((r) async {
      expect(
        r.url,
        Uri.https('project.invalid', '/functions/v1/order-summary'),
      );
      expect(r.method, 'POST');
      expect(r.headers['authorization'], 'Bearer session');
      expect(r.headers['apikey'], 'publishable');
      expect(r.followRedirects, false);
      expect(jsonDecode(r.body), {
        'version': 'order-summary.v2',
        'files': [
          {'id': 'b1-1', 'mime': 'image/png', 'data': 'AQID'},
        ],
      });
      return http.Response.bytes(utf8.encode(jsonEncode(result)), 200);
    });
    final parsed = await OrderSummary.parse(await transport.extract([file]), [
      'b1-1',
    ]);
    expect(parsed.rows, hasLength(3));
  });
  test('제외한 일곱 항목은 값과 검토 사유 모두 허용하지 않는다', () async {
    final raw = File(
      'test/fixtures/order_summary_response.json',
    ).readAsStringSync();
    for (final (field, value) in [
      ('product', '합성 셔츠'),
      ('color', '파랑'),
      ('size', 'M'),
      ('quantity', 2),
      ('unit_price', 1000),
      ('amount', 2000),
      ('kind', 'order'),
    ]) {
      final doc = jsonDecode(raw) as Json;
      final row = doc['rows'][0] as Json;
      row[field] = value;
      await expectLater(
        OrderSummary.parse(doc, ['b1-1']),
        throwsA(isA<SummaryFailure>()),
      );
      row.remove(field);
      row['review'] = [
        {'field': field, 'reason': '미기재'},
      ];
      await expectLater(
        OrderSummary.parse(doc, ['b1-1']),
        throwsA(isA<SummaryFailure>()),
      );
    }
  });
  test('위치 근거와 사유만 있고 도매처 정보가 전혀 없는 행은 거부한다', () async {
    final result = jsonDecode(
      File('test/fixtures/order_summary_response.json').readAsStringSync(),
    );
    final row = result['rows'][0] as Json;
    const fields = ['market', 'vendor', 'address'];
    row.addAll({
      for (final field in fields) field: null,
      'review': [
        for (final field in fields) {'field': field, 'reason': '확인 불가'},
      ],
    });
    await expectLater(
      OrderSummary.parse(result, ['b1-1']),
      throwsA(isA<SummaryFailure>()),
    );
  });
  test('401, 429, 거절, 미완료, 잘못된 버전 및 본문을 실패로 전달한다', () async {
    for (final (status, body, text) in [
      (401, '{}', '로그인'),
      (429, '{}', '요청이 많아요'),
      (422, '{"error":"refused"}', '거절'),
      (502, '{"error":"upstream"}', '분석 모델'),
      (502, '{"error":"incomplete"}', '끝까지'),
      (504, '{}', '초과'),
      (409, '{}', '규격'),
      (200, '{"version":"order-summary.v1"}', '규격'),
      (200, '<html>', '규격'),
    ]) {
      final transport = service((_) async => http.Response(body, status));
      await expectLater(
        transport.extract([file]),
        throwsA(
          isA<SummaryFailure>().having(
            (f) => f.message,
            'message',
            contains(text),
          ),
        ),
      );
    }
  });
  for (final (status, body, message) in [
    (
      404,
      '{"code":"NOT_FOUND","message":"Requested function was not found"}',
      '서버에서 주문서 분석 기능을 찾을 수 없어요. 관리자에게 문의해 주세요.',
    ),
    (429, '{}', '요청이 많아요. 잠시 후 다시 시도해 주세요.'),
  ]) {
    testWidgets('동의 취소 시 전송하지 않고 $status 뒤 같은 첨부로 분석을 다시 요청한다', (t) async {
      var calls = 0;
      final path = 'test/fixtures/synthetic-order.png';
      final result = File(
        'test/fixtures/order_summary_response.json',
      ).readAsBytesSync();
      final transport = service((request) async {
        calls++;
        expect(request.url.path, '/functions/v1/order-summary');
        expect(request.headers['authorization'], 'Bearer session');
        expect(jsonDecode(request.body)['files'].single['id'], 'b1-1');
        return calls == 1
            ? http.Response(body, status)
            : http.Response.bytes(result, 200);
      });
      await t.pumpWidget(
        OrderSummaryApp(
          transport: transport,
          picker: (_, _, _) async => [
            XFile.fromData(
              File(path).readAsBytesSync(),
              name: 'synthetic-order.png',
              path: 'synthetic-order.png',
            ),
          ],
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
      await t.pumpAndSettle();
      await t.tap(find.text('사진 보관함'));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('추가 완료'));
      await t.pumpAndSettle();
      expect(find.textContaining('OpenAI'), findsOneWidget);
      await t.tap(find.text('돌아가기'));
      await t.pumpAndSettle();
      expect(calls, 0);
      await t.tap(find.text('추가 완료'));
      await t.pumpAndSettle();
      await t.tap(find.text('분석 요청'));
      await t.pumpAndSettle();
      expect(calls, 1);
      expect(find.text(message), findsOneWidget);
      expect(find.text('synthetic-order.png'), findsOneWidget);
      expect(find.text('합성 도매처 · 가상 위치 가 (3)'), findsNothing);
      await t.tap(find.text('추가 완료'));
      await t.pumpAndSettle();
      await t.tap(find.text('분석 요청'));
      await t.pump();
      // The engine loads the bundled result schema outside the widget test clock.
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('합성 도매처 · 가상 위치 가 (3)'), findsOneWidget);
    });
  }
  testWidgets('인증 전 화면은 기존 공급자로 로그인을 시작하며 취소를 표시한다', (t) async {
    var calls = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SummarySignIn(
            google: () async {
              calls++;
              return false;
            },
            kakao: () async => true,
          ),
        ),
      ),
    );
    expect(find.text('카카오로 로그인'), findsOneWidget);
    await t.tap(find.text('Google로 로그인'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('로그인 창을 열 수 없어요.'), findsOneWidget);
  });
}
