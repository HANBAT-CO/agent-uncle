import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const text = '소매처: 봄날상점\r\n뉴\t3층\t007\t드루와\n감사합니다!';
const id = 'b1-1';

ProjectSummaryTransport _transport(
  Future<http.Response> Function(http.Request) handler, {
  PhotoScanner? scanner,
}) => ProjectSummaryTransport(
  project: Uri.https('fixture.invalid'),
  publishableKey: 'fixture',
  accessToken: () async => 'session',
  photoScanner: scanner ?? (_) async => [],
  clientFactory: () => MockClient(handler),
  enableJobs: true,
  jobPollInterval: Duration.zero,
);

Json _result(List<String> ids) => {
  'version': contractVersion,
  'sources': [
    for (final source in ids)
      {
        'id': source,
        'notes': ['합성 입력'],
      },
  ],
  'rows': [],
};

http.Response _ok(Json value) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('직접 입력은 입력창에서만 받고 줄바꿈과 탭을 유지한다', () async {
    final file = OrderFile.fromText(text, id);
    expect(file.id, id);
    expect(file.name, '붙여넣은 주문.txt');
    expect(file.mime, 'text/plain');
    expect(file.error, isNull);
    expect(utf8.decode(file.bytes!), text);
    expect(OrderFile.fromText('한' * maxOrderTextLength, id).bytes, isNotNull);
    for (final invalid in [
      ' \r\n',
      '가\u0000',
      '한' * (maxOrderTextLength + 1),
    ]) {
      final rejected = OrderFile.fromText(invalid, id);
      expect(rejected.bytes, isNull);
      expect(rejected.error, isNotNull);
    }
    await expectLater(
      pickOrderFiles(OrderInputSource.text, 1, 1000),
      throwsA(isA<SummaryFailure>()),
    );
  });

  test('잘못된 텍스트·혼합 합산 한도·출처 충돌은 두 전송 경로에서 요청을 차단한다', () async {
    var calls = 0;
    final client = _transport((_) async {
      calls++;
      return _ok({});
    });
    final valid = OrderFile.fromText(text, id);
    final image = Uint8List(maxFileBytes);
    for (final group in [
      [OrderFile.fromText(' ', id)],
      [
        OrderFile(id, '주문.txt', 'text/plain', Uint8List.fromList([255])),
      ],
      [valid, valid],
      [
        valid,
        OrderFile('p1', '1.png', 'image/png', image),
        OrderFile('p2', '2.png', 'image/png', image),
      ],
    ]) {
      await expectLater(client.extract(group), throwsA(isA<SummaryFailure>()));
      await expectLater(
        client.durableSummary(group),
        throwsA(isA<SummaryFailure>()),
      );
    }
    expect(calls, 0);
  });

  test('혼합 첨부의 원본 순서와 텍스트를 보존하고 사진에만 OCR을 요청한다', () async {
    var scans = 0;
    final attachments = [
      OrderFile.fromText(text, id),
      OrderFile('photo', 'p.png', 'image/png', Uint8List.fromList([1, 2, 3])),
      OrderFile(
        'excel',
        'e.xlsx',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        Uint8List.fromList([80, 75, 3, 4]),
      ),
    ];
    final ids = attachments.map((a) => a.id).toList();
    final uploads = <Json>[];
    final client = _transport(
      (request) async {
        uploads.add(jsonDecode(request.body) as Json);
        return _ok(_result(ids));
      },
      scanner: (_) async {
        scans++;
        return [];
      },
    );
    final result = await client.extract(attachments);
    expect(scans, 1);
    expect(result, _result(ids));
    expect(uploads.single['files'], [
      for (final file in attachments)
        {'id': file.id, 'mime': file.mime, 'data': base64Encode(file.bytes!)},
    ]);
  });

  test('이전 서버가 텍스트를 거절하면 다른 형식으로 몰래 재전송하지 않는다', () async {
    var calls = 0;
    final client = _transport((request) async {
      calls++;
      return http.Response('{"error":"input"}', 400);
    });
    final unsupported = throwsA(
      isA<SummaryFailure>().having(
        (error) => error.message,
        '오류 안내',
        contains('텍스트 지원'),
      ),
    );
    final files = [OrderFile.fromText(text, id)];
    await expectLater(client.extract(files), unsupported);
    await expectLater(client.durableSummary(files), unsupported);
    expect(calls, 2);
  });

  test('비동기 접수는 원문을 한 번만 보내고 확인·재개 요청은 작업 ID만 쓴다', () async {
    final requests = <Json>[];
    const job = '11111111-1111-4111-8111-111111111111';
    final client = _transport((request) async {
      final body = jsonDecode(request.body) as Json;
      requests.add(body);
      final queued = body['job_op'] == 'start';
      return _ok({
        'id': job,
        'state': queued ? 'queued' : 'complete',
        'completed': queued ? 0 : 1,
        'total': 1,
        'source_ids': [id],
        'retryable': false,
        if (!queued) 'result': _result([id]),
      });
    });
    final result = await client.durableSummary([OrderFile.fromText(text, id)]);
    expect(result.jobId, job);
    await client.durableSummary([], retryJobId: job);
    expect(requests.first['groups'], [
      [
        {
          'id': id,
          'mime': 'text/plain',
          'data': base64Encode(utf8.encode(text)),
        },
      ],
    ]);
    expect(requests.skip(1), [
      {'job_op': 'status', 'id': job},
      {'job_op': 'status', 'id': job},
    ]);
  });
}
