import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/features/order_summary/order_candidate.dart';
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

  test('11개 신규 첨부는 분할 및 작업 접수 전 거절한다', () async {
    var calls = 0;
    final client = service((_) async {
      calls++;
      return http.Response('', 500);
    });
    await expectLater(
      client.extract(files(11)),
      throwsA(isA<SummaryFailure>()),
    );
    await expectLater(
      client.durableSummary(files(11)),
      throwsA(isA<SummaryFailure>()),
    );
    expect(calls, 0);
  });

  for (var size = 11; size <= 20; size++) {
    final count = size;
    test('기접수 $count개는 재첨부 없이 최신 조회·재시도·결과 복원을 지원한다', () async {
      const id = '10000000-0000-4000-8000-000000000001';
      final sourceIds = files(count).map((f) => f.id).toList();
      final calls = <String>[];
      final client = service((request) async {
        final body = jsonDecode(request.body) as Json;
        final op = body['job_op'] as String;
        calls.add(op);
        expect(body, {'job_op': op, if (op != 'latest') 'id': id});
        final ready = op == 'retry';
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'id': id,
              'source_ids': sourceIds,
              'total': count,
              'completed': ready ? count : count - 1,
              'state': ready ? 'complete' : 'needs_review',
              'retryable': !ready,
              if (ready)
                'result': jsonDecode(
                  utf8.decode(response(sourceIds, rowsPerId: 30).bodyBytes),
                ),
            }),
          ),
          200,
        );
      });
      await expectLater(
        client.durableSummary([]),
        throwsA(
          isA<SummaryFailure>().having((e) => e.jobRetryable, 'retry', true),
        ),
      );
      final result = await client.durableSummary(
        [],
        retry: true,
        retryJobId: id,
      );
      expect(calls, ['latest', 'status', 'retry']);
      expect(result.rows, hasLength(count * 30));
      expect(result.rows.map((r) => r['source_id']).toSet(), sourceIds.toSet());
    });
  }

  test('서버 분석은 앱을 닫은 후 새 클라이언트에서 같은 작업을 이어 본다', () async {
    final input = files(10);
    final sourceIds = input.map((f) => f.id).toList();
    final calls = <String>[];
    const id = '10000000-0000-4000-8000-000000000001';
    var state = 'running';
    var completed = 8;
    var token = 'owner';
    final seen = Completer<void>();
    ProjectSummaryTransport make() => ProjectSummaryTransport(
      project: Uri.https('project.invalid'),
      publishableKey: 'fixture',
      enableJobs: true,
      jobPollInterval: const Duration(milliseconds: 10),
      accessToken: () async => token,
      clientFactory: () => MockClient((req) async {
        if (req.method == 'OPTIONS') {
          return http.Response('', 204, headers: {'x-order-summary-jobs': '1'});
        }
        expect(req.headers['x-order-summary-job'], '1');
        final p = jsonDecode(req.body) as Json;
        final action = p['job_op'] as String;
        calls.add(action);
        if (req.headers['authorization'] != 'Bearer owner') {
          return http.Response('', 404);
        }
        if (action == 'start') {
          expect(p['key'], matches(r'^[a-f0-9-]{36}$'));
          expect((p['groups'] as List).map((g) => (g as List).length), [
            3,
            3,
            2,
            2,
          ]);
        } else {
          expect(p.containsKey('groups'), false);
        }
        if (action == 'retry') {
          expect(p['id'], id);
          state = 'complete';
          completed = 10;
        }
        return http.Response(
          jsonEncode({
            'id': id,
            'state': state,
            'completed': completed,
            'total': 10,
            'source_ids': sourceIds,
            'retryable': state == 'needs_review',
            if (state == 'complete')
              'result': jsonDecode(utf8.decode(response(sourceIds).bodyBytes)),
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final first = make();
    expect(await first.supportsJobs(), true);
    final running = first.durableSummary(
      input,
      onProgress: (done, total) {
        expect((done, total), (8, 10));
        if (!seen.isCompleted) seen.complete();
      },
    );
    final closed = expectLater(running, throwsA(isA<SummaryFailure>()));
    await seen.future;
    first.cancel();
    await closed;
    state = 'needs_review';
    final second = make();
    await expectLater(
      second.durableSummary([]),
      throwsA(
        isA<SummaryFailure>().having((e) => e.jobRetryable, 'retry', true),
      ),
    );
    token = 'other';
    await expectLater(
      second.durableSummary([]),
      throwsA(isA<SummaryFailure>()),
    );
    token = 'owner';
    final retry = make();
    final full = await retry.durableSummary([], retry: true, retryJobId: id);
    expect(full.rows, hasLength(250));
    expect(calls, ['start', 'latest', 'latest', 'status', 'retry']);
  });

  test('접수 응답 유실 후 같은 첨부는 같은 접수 키를 사용한다', () async {
    final input = files(1);
    final keys = <Object?>[];
    final transport = service((req) async {
      final packet = jsonDecode(req.body) as Json;
      expect(packet['job_op'], 'start');
      keys.add(packet['key']);
      if (keys.length == 1) throw http.ClientException('simulated loss');
      return http.Response('not-json', 202);
    });
    final unconfirmed = isA<SummaryFailure>()
        .having((e) => e.message, 'recovery', contains('첨부를 그대로'))
        .having((e) => e.jobId, 'not confirmed', isNull);
    await expectLater(transport.durableSummary(input), throwsA(unconfirmed));
    await expectLater(transport.durableSummary(input), throwsA(unconfirmed));
    expect(keys, hasLength(2));
    expect(keys.first, keys.last);
  });

  test('확인된 409 접수 거절은 응답 유실과 구분하고 다시 전송하지 않는다', () async {
    for (final (body, fragment) in [
      ('{"error":"busy"}', '지금 접수할 수 없어요'),
      ('{"error":"conflict"}', '기존 요청과 일치하지 않아'),
      ('{"error":"unknown"}', '접수 응답을 받지 못했어요'),
      ('not-json', '접수 응답을 받지 못했어요'),
    ]) {
      var calls = 0;
      final transport = service((request) async {
        expect((jsonDecode(request.body) as Json)['job_op'], 'start');
        calls++;
        return http.Response(body, 409);
      });
      await expectLater(
        transport.durableSummary(files(1)),
        throwsA(
          isA<SummaryFailure>()
              .having((e) => e.message, 'classified', contains(fragment))
              .having((e) => e.jobId, 'no other job selected', isNull),
        ),
      );
      expect(calls, 1);
    }
  });

  test('접수 확인 뒤 연결이 끊기면 다른 최신 작업 대신 같은 ID를 조회한다', () async {
    const id = '10000000-0000-4000-8000-000000000001';
    final calls = <String>[];
    final transport = service((req) async {
      final packet = jsonDecode(req.body) as Json;
      calls.add(packet['job_op'] as String);
      if (packet['job_op'] == 'start') {
        return http.Response(
          jsonEncode({
            'id': id,
            'state': 'running',
            'completed': 0,
            'total': 1,
            'source_ids': ['b1-1'],
          }),
          202,
        );
      }
      expect(packet['id'], id);
      throw http.ClientException('simulated poll loss');
    });
    final pending = isA<SummaryFailure>()
        .having((e) => e.message, 'recovery', contains('같은 작업'))
        .having((e) => e.jobId, 'confirmed job', id);
    await expectLater(transport.durableSummary(files(1)), throwsA(pending));
    await expectLater(
      transport.durableSummary([], retryJobId: id),
      throwsA(pending),
    );
    expect(calls, ['start', 'status', 'status']);
  });

  test('로그인 단계에서 끊기면 사진 요청도 이어보기 안내도 발생하지 않는다', () async {
    var calls = 0;
    final transport = ProjectSummaryTransport(
      project: Uri.https('project.invalid'),
      publishableKey: 'fixture',
      accessToken: () async => throw http.ClientException('session connection'),
      clientFactory: () => MockClient((_) async {
        calls++;
        return http.Response('{}', 500);
      }),
    );
    await expectLater(
      transport.durableSummary(files(1)),
      throwsA(
        isA<SummaryFailure>()
            .having((e) => e.message, 'preflight', contains('보내지 못했어요'))
            .having(
              (e) => e.message,
              'no resume advice',
              isNot(contains('이전 분석')),
            ),
      ),
    );
    expect(calls, 0);
  });

  test('권한 거절을 일반 상태 오류와 구분한다', () async {
    final transport = service((_) async => http.Response('{}', 401));
    await expectLater(
      transport.durableSummary(files(1)),
      throwsA(
        isA<SummaryFailure>()
            .having((e) => e.authenticationFailed, 'auth', true)
            .having((e) => e.jobId, 'not queued', isNull),
      ),
    );
  });

  test('서버 완료 작업 다시 열기는 같은 세션 기록과 발주 후보에 중복 추가하지 않는다', () async {
    final verified = await OrderSummary.parse(example, ['b1-1']);
    final reopened = await OrderSummary.parse(example, ['b1-1']);
    verified.jobId = reopened.jobId = 'fixture-job-id';
    final history = SummaryHistory();
    final first = DateTime(2026, 12, 16);
    history.record(first, verified, first);
    history.record(first.add(const Duration(days: 1)), reopened, first);
    expect(history.containsJob(reopened), true);
    expect(history.results.values.expand((list) => list), hasLength(1));
    expect(
      history.results.values.expand((list) => list.single.rows),
      hasLength(3),
    );
  });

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

  test('10장 × 30품목은 5개 한도 안에서 300행을 한 번만 반환한다', () async {
    final counts = <int>[];
    final input = files(10);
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
          if (index == 7) {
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
        if (bytes.last == 7) throw StateError('simulated unsupported OCR');
        return [
          {'address': '4-${bytes.last}', 'x': 350, 'y': 650},
        ];
      },
    );
    final accepted = await OrderSummary.parse(
      await transport.extract(input),
      expected,
    );
    expect(counts, [3, 3, 2, 2]);
    expect(accepted.rows, hasLength(300));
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

  {
    const count = 10;
    test('$count장 느린 그룹: 가상 시간, 검증된 사진은 재전송하지 않는다', () async {
      final input = files(count);
      final expected = input.map((f) => f.id).toList();
      const plannedCount = 4;
      const firstSize = 3;
      const slow = 120;
      const fast = 25;
      var clock = 0;
      var peak = 0;
      var retry = false;
      final progress = <(int, int)>[];
      final starts = <(int, List<String>)>[];
      final queue =
          <({int at, List<String> group, Completer<http.Response> response})>[];
      final transport = service((req) {
        final group = ids(req);
        final release = Completer<http.Response>();
        starts.add((clock, group));
        queue.add((
          at: clock + (group.first == 'b1-1' && !retry ? slow : fast),
          group: group,
          response: release,
        ));
        if (queue.length > peak) peak = queue.length;
        return release.future;
      });
      Future<void> settleUntil(bool Function() done) async {
        for (var i = 0; i < 100 && !done(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        expect(done(), true, reason: '모의 이벤트 슬롯이 갱신되지 않았어요.');
      }

      void releaseNext() {
        clock = queue.map((entry) => entry.at).reduce((x, y) => x < y ? x : y);
        final due = queue.where((entry) => entry.at == clock).toList();
        queue.removeWhere((entry) => entry.at == clock);
        for (final item in due) {
          item.response.complete(
            !retry && item.group.first == 'b1-1'
                ? http.Response(
                    '{"error":"timeout","deadline_spent":true}',
                    504,
                  )
                : response(item.group),
          );
        }
      }

      final outcome = transport.extractWithProgress(
        input,
        onProgress: (n) => progress.add((clock, n)),
      );
      final failed = expectLater(
        outcome,
        throwsA(
          isA<SummaryFailure>().having(
            (e) => e.completedFiles,
            '검증 완료',
            count - firstSize,
          ),
        ),
      );
      await settleUntil(() => starts.length == 2);
      for (var next = 3; next <= plannedCount; next++) {
        releaseNext();
        await settleUntil(() => starts.length == next);
      }
      releaseNext();
      await settleUntil(() => progress.last.$2 == count - firstSize);
      expect(clock, (plannedCount - 1) * fast);
      expect(progress[1], (fast, firstSize));
      releaseNext();
      await failed;
      expect(clock, slow);
      expect(starts.length, plannedCount, reason: '한도 소진 그룹은 자동 재전송 금지');
      expect(peak, 2);
      retry = true;
      final result = transport.extract(input);
      await settleUntil(() => starts.length == plannedCount + 1);
      expect(starts.last.$2, expected.take(firstSize));
      releaseNext();
      final full = await OrderSummary.parse(await result, expected);
      expect(full.rows, hasLength(count * 25));
      expect(full.rows.map((row) => row['source_id']), [
        for (final id in expected) ...List<String>.filled(25, id),
      ]);
      // Previous two-at-a-time wave only saw the fast sibling before the
      // first timeout and stopped there: same timings, immediate manual retry.
      final baseline = slow + ((plannedCount - 1 + 1) ~/ 2) * fast;
      expect(baseline, 170);
      expect(clock, 145);
    });
  }

  test('느린 로컬 Vision은 전송을 막지 않고 시간에는 수치만 남긴다', () async {
    final scanning = Completer<List<Json>>();
    final observed = <Map<String, int>>[];
    var posts = 0;
    final transport = ProjectSummaryTransport(
      project: Uri.https('project.invalid'),
      publishableKey: 'fixture',
      accessToken: () async => 'fixture-token',
      clientFactory: () => MockClient((req) async {
        posts++;
        expect(req.method, 'POST');
        expect(req.body.contains('"ocr"'), false);
        final r = response(ids(req));
        return http.Response.bytes(
          r.bodyBytes,
          r.statusCode,
          headers: {
            'server-timing':
                'auth;dur=15, input;dur=7, model_ttfb;dur=50, '
                'model_body;dur=10, check;dur=3, total;dur=85, filename;desc="sensitive"',
          },
        );
      }),
      photoScanner: (_) => scanning.future,
      onTimings: observed.add,
    );
    await transport.extract(files(1));
    scanning.complete([]);
    expect(posts, 1);
    expect(observed.single['edge_auth_ms'], 15);
    expect(observed.single['edge_input_ms'], 7);
    expect(observed.single['edge_model_ttfb_ms'], 50);
    expect(observed.single['client_validate_ms'], isNotNull);
    expect(observed.single['local_ocr_ms'], greaterThanOrEqualTo(400));
    expect(observed.single.containsKey('filename'), false);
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

  test('10장 시 실패한 첫 2개 이하 묶음 이후에 자동 분할하지 않는다', () async {
    var calls = 0;
    final transport = service((_) async {
      calls++;
      return http.Response('{"error":"incomplete"}', 502);
    });
    await expectLater(
      transport.extract(files(10)),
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
    final input = files(10);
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
        if (group.first == 'b1-9' && failTail) {
          return http.Response('{"error":"rate_limited"}', 429);
        }
        return response(group);
      }),
    );
    final partial = isA<SummaryFailure>().having(
      (e) => e.completedFiles,
      'completedFiles',
      8,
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
    final changed = files(10); // Same IDs, but not the same attachment objects.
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
