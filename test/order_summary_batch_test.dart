import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final example =
      jsonDecode(
            File(
              'test/fixtures/order_summary_response.json',
            ).readAsStringSync(),
          )
          as Json;

  List<OrderFile> files(int count) => [
    for (var i = 1; i <= count; i++)
      OrderFile('b1-$i', '$i.png', 'image/png', Uint8List.fromList([1, 2, i])),
  ];

  List<String> ids(http.Request request) => [
    for (final file in jsonDecode(request.body)['files']) file['id'] as String,
  ];

  http.Response response(List<String> ids, {int rowsPerId = 25}) =>
      http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'version': contractVersion,
            'sources': [
              for (final id in ids) {'id': id, 'notes': []},
            ],
            'rows': [
              for (final id in ids)
                for (var i = 0; i < rowsPerId; i++)
                  {...(example['rows'][0] as Json), 'source_id': id},
            ],
          }),
        ),
        200,
      );

  ProjectSummaryTransport service(
    Future<http.Response> Function(http.Request) send, {
    Duration timeout = summaryRequestTimeout,
    PhotoScanner? scanner,
  }) => ProjectSummaryTransport(
    project: Uri.https('project.invalid'),
    publishableKey: 'publishable',
    accessToken: () async => 'session',
    clientFactory: () => MockClient(send),
    requestTimeout: timeout,
    photoScanner: scanner ?? (_) async => [],
  );

  test('7장 × 25품목을 3+2+2장으로 나눠 원본 순서와 동일 품목을 모두 보존한다', () async {
    final used = <List<String>>[];
    final input = files(7);
    final result = await service((req) async {
      used.add(ids(req));
      return response(used.last);
    }).extract(input);
    final expected = input.map((file) => file.id).toList();
    expect(used, [
      expected.sublist(0, 3),
      expected.sublist(3, 5),
      expected.sublist(5),
    ]);
    final accepted = await OrderSummary.parse(result, expected);
    expect(accepted.rows, hasLength(175));
    expect(accepted.rows.map((row) => row['source_id']), [
      for (final id in expected) ...List<String>.filled(25, id),
    ]);
    expect(accepted.rows[0], accepted.rows[1]);
  });

  test('17장 × 30품목은 5개 한도 안에서 510행을 한 번만 반환한다', () async {
    final counts = <int>[];
    final input = files(17);
    final expected = input.map((file) => file.id).toList();
    final transport = service(
      (req) async {
        if (req.method == 'OPTIONS') {
          return http.Response('', 204, headers: {'x-order-summary-ocr': '1'});
        }
        final group = ids(req);
        for (final entry
            in (jsonDecode(req.body)['files'] as List).cast<Json>()) {
          final index = base64Decode(entry['data'] as String).last;
          if (index == 12) {
            expect(entry.containsKey('ocr'), isFalse);
          } else {
            expect(entry['ocr'], [
              {'line': 1, 'address': '4-$index', 'x': 350, 'y': 650},
            ]);
          }
        }
        counts.add(group.length);
        return response(group, rowsPerId: 30);
      },
      scanner: (bytes) async {
        if (bytes.last == 12) throw StateError('simulated unsupported OCR');
        return [
          {'address': '4-${bytes.last}', 'x': 350, 'y': 650},
        ];
      },
    );
    final accepted = await OrderSummary.parse(
      await transport.extract(input),
      expected,
    );
    expect(counts, [4, 4, 3, 3, 3]);
    expect(accepted.rows, hasLength(510));
    expect(accepted.rows.map((row) => row['source_id']), [
      for (final id in expected) ...List.filled(30, id),
    ]);
  });

  test('구버전과 오류 응답은 사진 재전송 없이 기존 요청만 보낸다', () async {
    for (final probe in [204, 400, 404]) {
      final methods = <String>[];
      final input = files(1);
      final transport = service(
        (req) async {
          methods.add(req.method);
          if (req.method == 'OPTIONS') return http.Response('', probe);
          final payload = jsonDecode(req.body)['files'] as List;
          expect((payload.single as Json).containsKey('ocr'), isFalse);
          return response(ids(req));
        },
        scanner: (_) async => [
          {'address': '1-01', 'x': 300, 'y': 600},
        ],
      );
      await transport.extract(input);
      expect(methods, ['OPTIONS', 'POST']);
    }
  });

  test('서버 분할이 실패한 응답은 다시 업로드하지 않는다', () async {
    var calls = 0;
    final transport = service((req) async {
      return ++calls == 2
          ? http.Response(
              '{"error":"invalid_result","split_exhausted":true}',
              502,
            )
          : response(ids(req));
    });
    await expectLater(
      transport.extract(files(7)),
      throwsA(isA<SummaryFailure>()),
    );
    expect(calls, 2);
  });

  test('구버전 서버의 502 계약 오류는 실패 묶음에 한해 재분할한다', () async {
    final sent = <List<String>>[];
    final transport = service((req) async {
      final group = ids(req);
      sent.add(group);
      return sent.length == 2
          ? http.Response('{"error":"invalid_result"}', 502)
          : response(group);
    });
    final input = files(7);
    final result = await OrderSummary.parse(
      await transport.extract(input),
      input.map((file) => file.id).toList(),
    );
    expect(sent, [
      ['b1-1', 'b1-2', 'b1-3'],
      ['b1-4', 'b1-5'],
      ['b1-4'],
      ['b1-5'],
      ['b1-6', 'b1-7'],
    ]);
    expect(result.rows, hasLength(175));
  });

  test('고밀도 그룹이 불완전하면 그 그룹만 분할하고 처리된 그룹은 다시 보내지 않는다', () async {
    final used = <List<String>>[];
    final transport = service((req) async {
      final group = ids(req);
      used.add(group);
      if (group.first == 'b1-6' && group.length == 2) {
        return http.Response('{"error":"incomplete"}', 502);
      }
      return response(group);
    });
    final input = files(7);
    final result = await OrderSummary.parse(
      await transport.extract(input),
      input.map((file) => file.id).toList(),
    );
    expect(used, [
      ['b1-1', 'b1-2', 'b1-3'],
      ['b1-4', 'b1-5'],
      ['b1-6', 'b1-7'],
      ['b1-6'],
      ['b1-7'],
    ]);
    expect(result.rows, hasLength(175));
  });

  test('두 번째 묶음의 다른 원본 ID와 429는 전체 실패이며 이어서 보내지 않는다', () async {
    for (final failure in [
      response(['b1-1', 'b1-6', 'b1-7', 'b1-8']),
      http.Response('{"error":"rate_limited"}', 429),
    ]) {
      var calls = 0;
      final transport = service((req) async {
        return ++calls == 2 ? failure : response(ids(req));
      });
      await expectLater(
        transport.extract(files(9)),
        throwsA(isA<SummaryFailure>()),
      );
      expect(calls, 2);
    }
  });

  test('사진 한 장의 출력이 불완전하면 해당 파일과 해결 방법을 표시한다', () async {
    var calls = 0;
    final transport = service((_) async {
      calls++;
      return http.Response('{"error":"incomplete"}', 502);
    });
    final failure = isA<SummaryFailure>()
        .having((e) => e.source, 'source', 'b1-1')
        .having((e) => e.message, 'message', contains('1.png'))
        .having((e) => e.message, 'message', contains('사진은 나눠서'));
    await expectLater(transport.extract(files(1)), throwsA(failure));
    expect(calls, 1);
  });

  test('20장 시 실패한 첫 2개 이하 묶음 이후에 자동 분할하지 않는다', () async {
    var calls = 0;
    final transport = service((_) async {
      calls++;
      return http.Response('{"error":"incomplete"}', 502);
    });
    await expectLater(
      transport.extract(files(20)),
      throwsA(isA<SummaryFailure>()),
    );
    expect(calls, 2);
  });

  test('취소된 요청은 늦은 응답이 와도 다음 그룹으로 진행하지 않는다', () async {
    final sent = Completer<void>();
    final wait = Completer<http.Response>();
    var calls = 0;
    final transport = service((_) {
      calls++;
      sent.complete();
      return wait.future;
    });
    final result = transport.extract(files(7));
    final expectation = expectLater(
      result,
      throwsA(
        isA<SummaryFailure>().having(
          (e) => e.message,
          'message',
          contains('취소'),
        ),
      ),
    );
    await sent.future;
    transport.cancel();
    wait.complete(response(['b1-1', 'b1-2', 'b1-3', 'b1-4']));
    await expectation;
    expect(calls, 1);
  });

  test('요청 재개는 같은 인증과 첨부만 허용하고 취소 시 성공분을 폐기한다', () async {
    final input = files(12);
    final used = <(String, List<String>)>[];
    var token = 'session-a';
    var failTail = true;
    final transport = ProjectSummaryTransport(
      project: Uri.https('project.invalid'),
      publishableKey: 'fixture',
      accessToken: () async => token,
      clientFactory: () => MockClient((req) async {
        final group = ids(req);
        used.add((req.headers['authorization']!, group));
        if (group.first == 'b1-10' && failTail) {
          return http.Response('{"error":"rate_limited"}', 429);
        }
        return response(group);
      }),
    );
    final partial = isA<SummaryFailure>().having(
      (e) => e.completedFiles,
      'completedFiles',
      9,
    );
    String first(List<(String, List<String>)> requests) =>
        requests.first.$2.first;

    await expectLater(transport.extract(input), throwsA(partial));
    used.clear();
    token = 'session-b';
    await expectLater(transport.extract(input), throwsA(partial));
    expect(used, hasLength(4));
    expect(first(used), 'b1-1');
    expect(used.every((r) => r.$1 == 'Bearer session-b'), true);

    used.clear();
    final changed = files(12); // Same IDs, but not the same attachment objects.
    await expectLater(transport.extract(changed), throwsA(partial));
    expect(used, hasLength(4));
    expect(first(used), 'b1-1');

    used.clear();
    transport.cancel();
    failTail = false;
    await transport.extract(changed);
    expect(used, hasLength(4));
    expect(first(used), 'b1-1');
  });

  test('응답하지 않는 그룹은 타임아웃 후 새 그룹을 시작하지 않는다', () async {
    final wait = Completer<http.Response>();
    var calls = 0;
    final transport = service((_) {
      calls++;
      return wait.future;
    }, timeout: const Duration(milliseconds: 5));
    await expectLater(
      transport.extract(files(7)),
      throwsA(
        isA<SummaryFailure>().having(
          (e) => e.message,
          'message',
          contains('초과'),
        ),
      ),
    );
    wait.complete(response(['b1-1', 'b1-2', 'b1-3', 'b1-4']));
    expect(calls, 1);
  });
}
