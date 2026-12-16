import 'dart:async';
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
    PhotoScanner? scanner,
    bool enableJobs = false,
  }) => ProjectSummaryTransport(
    project: Uri.https('project.invalid'),
    publishableKey: 'publishable',
    accessToken: () async => token,
    clientFactory: () => MockClient(send),
    photoScanner: scanner ?? (_) async => [],
    enableJobs: enableJobs,
  );
  testWidgets('기존 작업 파일별 검토와 재시도 종료를 업로드 화면에서 구분한다', (t) async {
    final id = '11111111-1111-4111-8111-111111111111';
    final ids = [for (var i = 1; i <= 12; i++) 'b1-$i'];
    final operations = <Object?>[];
    var tried = false;
    final backend = service((request) async {
      if (request.method == 'OPTIONS') {
        return http.Response('', 204, headers: {'x-order-summary-jobs': '1'});
      }
      final packet = jsonDecode(request.body) as Json;
      final operation = packet['job_op'];
      operations.add(operation);
      expect(packet.containsKey('groups'), false);
      if (operation != 'latest') expect(packet['id'], id);
      if (operation == 'retry') tried = true;
      return http.Response(
        jsonEncode({
          'id': id,
          'state': 'needs_review',
          'completed': 11,
          'total': 12,
          'source_ids': ids,
          'retryable': !tried,
          'source_states': [
            for (final (i, id) in ids.indexed)
              {'id': id, 'state': i == 8 ? 'review' : 'confirmed'},
          ],
        }),
        200,
      );
    }, enableJobs: true);
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(OrderSummaryApp(transport: backend));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.tap(find.text('이전 분석 이어보기'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(find.text('원본에서 확인할 파일'), findsOneWidget);
    expect(find.text('첨부 9번'), findsOneWidget);
    expect(find.textContaining('검증한 11/12장'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.text('미확인 파일 다시 분석'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(find.text('첨부 9번'), findsOneWidget);
    expect(find.textContaining('위 원본은 직접 확인'), findsOneWidget);
    expect(find.text('미확인 파일 다시 분석'), findsNothing);
    expect(find.text('정산 내역서 발급'), findsNothing);
    expect(operations, ['latest', 'status', 'retry']);
  });

  test('일일 한도는 1/12 보존 상태로 종료하고 미처리 파일을 분리한다', () async {
    final id = '11111111-1111-4111-8111-111111111111';
    final ids = [for (var i = 1; i <= 12; i++) 'b1-$i'];
    final operations = <Object?>[];
    final backend = service((request) async {
      final packet = jsonDecode(request.body) as Json;
      operations.add(packet['job_op']);
      return http.Response(
        jsonEncode({
          'id': id,
          'state': 'needs_review',
          'completed': 1,
          'total': 12,
          'source_ids': ids,
          'retryable': false,
          'block_reason': 'daily_quota',
          'can_resume_after_reset': false,
          'source_states': [
            for (final (i, id) in ids.indexed)
              {
                'id': id,
                'state': i == 0
                    ? 'confirmed'
                    : i < 3
                    ? 'review'
                    : 'pending',
              },
          ],
        }),
        200,
      );
    }, enableJobs: true);
    await expectLater(
      backend.durableSummary(const [], retry: true, retryJobId: id),
      throwsA(
        isA<SummaryFailure>()
            .having((e) => e.message, 'quota', contains('일일 분석 한도'))
            .having((e) => e.message, 'partial', contains('1/12장'))
            .having((e) => e.jobRetryable, 'no retry', false)
            .having((e) => e.reviewSources, 'manual files', hasLength(11))
            .having(
              (e) => e.reviewSources.last,
              'unprocessed',
              '첨부 12번 (한도로 미처리)',
            ),
      ),
    );
    expect(operations, ['status']);
  });

  test('공개 Flutter 설정에서 HTTPS 프로젝트 주소와 publishable key를 읽는다', () {
    if (const bool.fromEnvironment('VERIFY_TASK8_DOTENV')) {
      expect(const bool.hasEnvironment('SUPABASE_URL'), true);
      expect(const bool.hasEnvironment('SUPABASE_PUBLISHABLE_KEY'), true);
    }
    expect(Uri.parse(SupabaseConfig.url).scheme, 'https');
    expect(SupabaseConfig.publishableKey.startsWith('sb_publishable_'), true);
  });
  test('앱이 프로젝트의 인증 엔드포인트에 v1 및 선택한 파일만 전송한다', () async {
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
        'version': 'order-summary.v1',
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
  test('401, 429, 거절, 미완료, 잘못된 버전 및 본문을 실패로 전달한다', () async {
    for (final (status, body, text) in [
      (401, '{}', '로그인'),
      (429, '{}', '요청이 많아요'),
      (422, '{"error":"refused"}', '거절'),
      (502, '{"error":"upstream"}', '분석 모델'),
      (502, '{"error":"incomplete"}', '끝까지'),
      (504, '{}', '초과'),
      (409, '{}', '규격'),
      (200, '{"version":"v2"}', '규격'),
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
      expect(
        find.byKey(const ValueKey('order-transfer-confirmation')),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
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
      expect(find.text('가상 위치 가 (3)'), findsNothing);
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
      expect(find.text('가상 위치 가 (3)'), findsOneWidget);
    });
  }
  testWidgets('실제 AI 주문서 12장: 9장 성공 후 실패한 마지막 묶음만 재분석', (t) async {
    final template =
        jsonDecode(
              File(
                'test/fixtures/order_summary_response.json',
              ).readAsStringSync(),
            )
            as Json;
    final bytes = File('test/fixtures/synthetic-order.png').readAsBytesSync();
    final used = <List<String>>[];
    final first = Completer<http.Response>();
    final third = Completer<http.Response>();
    var finalGroupCalls = 0;

    http.Response summary(List<String> ids) => http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'version': contractVersion,
          'sources': [
            for (final id in ids) {'id': id, 'notes': []},
          ],
          'rows': [
            for (final id in ids)
              for (var i = 0; i < 25; i++)
                {...(template['rows'][0] as Json), 'source_id': id},
          ],
        }),
      ),
      200,
    );
    final transport = service(
      (request) async {
        if (request.method == 'OPTIONS') {
          expect(request.body, isEmpty);
          expect(request.headers['authorization'], isNull);
          return http.Response('', 204, headers: {'x-order-summary-ocr': '1'});
        }
        final entries = (jsonDecode(request.body)['files'] as List)
            .cast<Json>();
        for (final entry in entries) {
          final source = (base64Decode(entry['data'] as String)).last;
          expect(entry['id'], 'b1-$source');
          expect(entry['ocr'], [
            {'line': 1, 'address': '1-$source', 'x': 440, 'y': 220},
          ]);
        }
        final ids = (jsonDecode(request.body)['files'] as List)
            .map((file) => file['id'] as String)
            .toList();
        used.add(ids);
        if (ids.first == 'b1-1') return first.future;
        if (ids.first == 'b1-7') return third.future;
        if (ids.first == 'b1-10' && finalGroupCalls++ == 0) {
          return http.Response('{"error":"timeout"}', 504);
        }
        return summary(ids);
      },
      scanner: (image) async => [
        {'address': '1-${image.last}', 'x': 440, 'y': 220, 'raw': '전송 금지'},
      ],
    );
    await t.pumpWidget(
      OrderSummaryApp(
        transport: transport,
        picker: (_, _, _) async => [
          for (var i = 1; i <= 12; i++)
            XFile.fromData(
              Uint8List.fromList([...bytes, i]),
              name: 'synthetic-$i.png',
              path: 'synthetic-$i.png',
            ),
        ],
      ),
    );
    Future<void> flush() async {
      await t.pump();
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 70)),
      );
      await t.pump();
    }

    Future<void> submit() async {
      await t.tap(find.text('추가 완료'));
      await t.pumpAndSettle();
      await t.tap(find.text('분석 요청'));
      await flush();
    }

    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('캡처본이나 엑셀 파일 첨부'));
    await t.pumpAndSettle();
    await t.tap(find.text('사진 보관함'));
    await flush();
    await t.pumpAndSettle();
    await submit();
    expect(used, [
      ['b1-1', 'b1-2', 'b1-3'],
      ['b1-4', 'b1-5', 'b1-6'],
      ['b1-7', 'b1-8', 'b1-9'],
    ]);
    expect(find.textContaining('검증 완료 3/12장'), findsOneWidget);
    first.complete(summary(used.first));
    third.complete(summary(used[2]));
    final resumedNotice = find.textContaining('검증한 9장은 임시 보관했어요');
    for (var i = 0; i < 10 && resumedNotice.evaluate().isEmpty; i++) {
      await flush();
    }
    expect(resumedNotice, findsOneWidget);
    expect(find.text('가상 위치 가 (225)'), findsNothing);
    expect(find.text('가상 위치 가 (300)'), findsNothing);
    expect(used, hasLength(4));

    await submit();
    final completeGroup = find.text('가상 위치 가 (300)');
    for (var i = 0; i < 10 && completeGroup.evaluate().isEmpty; i++) {
      await flush();
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(used, hasLength(5));
    expect(used.last, ['b1-10', 'b1-11', 'b1-12']);
    expect(find.text('가상 위치 가 (300)'), findsOneWidget);
  });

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
