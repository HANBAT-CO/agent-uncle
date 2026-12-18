import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:agent_uncle/features/order_summary/transformer_review_export.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/features/order_summary/transformer_photo_transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:agent_uncle/features/order_summary/transformer_review_panel.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> wire() =>
    jsonDecode(
          File(
            'test/fixtures/transformer_review_synthetic.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;
Uint8List encode(Object value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

void main() {
  test(
    'pinned Python exporter contract preserves both non-executable lanes',
    () {
      final result = TransformerReviewExport.parse(encode(wire())).positions;
      expect(result.map((r) => r.page), [0, 1]);
      expect(result.map((r) => r.synthetic), [false, true]);
      expect(result.first.boxes.single, (
        left: 11,
        top: 165,
        right: 200,
        bottom: 190,
      ));
      expect(result.last.boxes, hasLength(4));
    },
  );

  test('rejects executable, unknown, malformed and oversized exports', () {
    final mutations = <void Function(Map<String, dynamic>)>[
      (m) => m['execution'] = 'allow',
      (m) => m['rows'] = [],
      (m) => m['version'] = 1.0,
      (m) => m['positions'][0]['confirmation'] = true,
      (m) => m['positions'][0]['approval'] = 0,
      (m) => m['positions'][0]['boxes'] = [
        [11, 165, 11, 190],
      ],
      (m) => m['positions'][0]['page'] = true,
      (m) => m['manual_reviews'][0]['source'] = 'field',
      (m) => m['manual_reviews'][0]['columns'] = [11, 15, 200, 25],
    ];
    for (final change in mutations) {
      final modified = wire();
      change(modified);
      expect(
        () => TransformerReviewExport.parse(encode(modified)),
        throwsFormatException,
      );
    }
    expect(() => TransformerReviewExport.parse([255]), throwsFormatException);
    expect(
      () => TransformerReviewExport.parse(
        List.filled(maxTransformerReviewBytes + 1, 32),
      ),
      throwsFormatException,
    );
  });

  testWidgets('gallery submits locally and shows only review positions', (
    tester,
  ) async {
    final token = '0' * 64;
    final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0]);
    final response = wire()..['manual_reviews'] = [];
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.toString(), 'https://127.0.0.1:18447/v1/review');
      expect(request.followRedirects, isFalse);
      expect(request.headers['authorization'], 'Bearer $token');
      expect(jsonDecode(request.body), {
        'version': 1,
        'photos': [
          {'mime': 'image/png', 'data': base64Encode(bytes)},
        ],
      });
      return http.Response(jsonEncode(response), 200);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransformerReviewPanel(
            pickPhotos: (source, limit, maxBytes) async {
              expect(source, OrderInputSource.photos);
              expect(limit, transformerPhotoLimit);
              expect(maxBytes, transformerPhotoBytes);
              return [
                XFile.fromData(
                  bytes,
                  name: 'test-do-not-send.png',
                  path: 'test-do-not-send.png',
                ),
              ];
            },
            analyze: (photos) => TransformerPhotoTransport.transfer(
              client,
              photos,
              token: token,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('사진으로 Transformer 검토'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('원문 위치 1건 · 요청 미확인'), findsOneWidget);
    expect(find.text('원본 순번 1 · 위치 확인'), findsOneWidget);
    expect(find.text('내부 검토 전용 · 주문 생성 및 확정 없음'), findsOneWidget);
  });

  test('photo transport rejects redirects and out-of-batch results', () async {
    final token = '0' * 64;
    final photo = OrderFile(
      'id',
      'local.png',
      'image/png',
      Uint8List.fromList([1]),
    );
    final redirect = MockClient(
      (_) async => http.Response(
        '',
        302,
        headers: {'location': 'https://example.invalid'},
      ),
    );
    await expectLater(
      TransformerPhotoTransport.transfer(redirect, [photo], token: token),
      throwsA(isA<SummaryFailure>()),
    );
    final wrong = MockClient(
      (_) async => http.Response(jsonEncode(wire()), 200),
    );
    await expectLater(
      TransformerPhotoTransport.transfer(wrong, [photo], token: token),
      throwsA(isA<SummaryFailure>()),
    );
  });

  test('demo emits only a bounded HTTPS Tailnet request', () async {
    final response = wire()..['manual_reviews'] = [];
    final token = '0' * 64;
    final photo = OrderFile(
      'id',
      'not-sent.png',
      'image/png',
      Uint8List.fromList([1]),
    );
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(
        request.url.toString(),
        'https://demo.tail1234.ts.net:8443/v1/review',
      );
      expect(request.followRedirects, isFalse);
      expect(request.headers['authorization'], 'Bearer $token');
      expect(request.body, isNot(contains('not-sent.png')));
      return http.Response(jsonEncode(response), 200);
    });
    for (final bad in [
      'example.com',
      'x.tail123.ts.net.evil.test',
      'x.tail123.ts.net@evil.test',
      'x.tail123.ts.net\n',
    ]) {
      await expectLater(
        TransformerPhotoTransport.transfer(
          client,
          [photo],
          token: token,
          demoHost: bad,
        ),
        throwsA(isA<SummaryFailure>()),
      );
    }
    expect(calls, 0);
    await TransformerPhotoTransport.transfer(
      client,
      [photo],
      token: token,
      demoHost: 'demo.tail1234.ts.net',
      demoPort: 8443,
    );
    expect(calls, 1);
  });

  testWidgets('private demo requires upload consent before opening gallery', (
    tester,
  ) async {
    var picked = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransformerReviewPanel(
            privateServer: true,
            pickPhotos: (_, limit, _) async {
              expect(limit, 2);
              picked++;
              return [];
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('사진으로 Transformer 검토'));
    await tester.pumpAndSettle();
    expect(picked, 0);
    await tester.tap(find.text('사진 선택 취소'));
    await tester.pumpAndSettle();
    expect(picked, 0);
    await tester.tap(find.text('사진으로 Transformer 검토'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인하고 사진 선택'));
    await tester.pumpAndSettle();
    expect(picked, 1);
    expect(find.text('확인하고 사진 선택'), findsNothing);
  });

  testWidgets(
    'release pilot chains Terra once after selecting a justified photo',
    (tester) async {
      final output = wire()..['manual_reviews'] = [];
      final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0]);
      final token = '0' * 64;
      final calls = <String>[];
      final receipt = 'proof.${'a' * 64}';
      var hasProof = false, cancelPicker = true;
      final checked = await tester.runAsync(
        () => OrderSummary.parse(
          {
            'version': contractVersion,
            'sources': [
              {
                'id': '0',
                'notes': ['합성 검토'],
              },
            ],
            'rows': [],
          },
          ['0'],
        ),
      );
      final previewClient = MockClient((_) async {
        calls.add('transformer');
        return http.Response(
          jsonEncode(output),
          200,
          headers: {if (hasProof) 'x-transformer-review-receipt': receipt},
        );
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TransformerReviewPanel(
              privateServer: true,
              automaticTerra: true,
              pickPhotos: (_, _, _) async => cancelPicker
                  ? []
                  : [
                      XFile.fromData(
                        bytes,
                        name: 'synth.png',
                        path: 'synth.png',
                      ),
                    ],
              analyze: (photos) => TransformerPhotoTransport.transfer(
                previewClient,
                photos,
                token: token,
              ),
              terraPreview: (photos, proof) async {
                calls.add('terra');
                expect(photos.single.bytes, bytes);
                expect(proof, receipt);
                return checked!;
              },
            ),
          ),
        ),
      );
      expect(find.textContaining('사진 전체를 OpenAI Terra에도 보내요'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text('동의하고 사진 선택'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      cancelPicker = false;
      await tester.tap(find.text('동의하고 사진 선택'));
      await tester.pumpAndSettle();
      expect(calls, ['transformer']);
      expect(find.textContaining('Terra에 보내지 않았어요'), findsOneWidget);
      hasProof = true;
      await tester.tap(find.text('동의하고 사진 선택'));
      await tester.pumpAndSettle();
      expect(calls, ['transformer', 'transformer', 'terra']);
      expect(find.text('외부 전송 확인'), findsNothing);
      expect(find.text('Terra 검토 0건 · 주문 확정 없음'), findsOneWidget);
    },
  );

  test('release access token is not sent to another Tailnet host', () async {
    final client = MockClient((_) async => throw StateError('must not send'));
    final photo = OrderFile(
      'b1-1',
      'test.png',
      'image/png',
      Uint8List.fromList([1]),
    );
    await expectLater(
      TransformerPhotoTransport.transfer(
        client,
        [photo],
        token: 'header.payload.signature',
        demoHost: 'other.tail123.ts.net',
        demoPort: 8443,
        releaseSession: true,
      ),
      throwsA(isA<SummaryFailure>()),
    );
  });

  testWidgets('Terra requires completed local review and separate consent', (
    tester,
  ) async {
    final blob = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0]);
    final response = wire()..['manual_reviews'] = [];
    final receipt = 'proof.${'a' * 64}';
    final order = <String, Object?>{
      'version': contractVersion,
      'sources': [
        {
          'id': '0',
          'notes': ['합성 검토'],
        },
      ],
      'rows': [
        {
          'source_id': '0',
          'location': '말풍선 1행',
          'market': '누존',
          'vendor': '드루와',
          'address': '4층 614',
          'review': [],
        },
      ],
    };
    final checked = await tester.runAsync(
      () => OrderSummary.parse(order, ['0']),
    );
    final events = <String>[];
    var failLocal = true;
    var failTerra = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransformerReviewPanel(
            pickPhotos: (_, _, _) async => [
              XFile.fromData(blob, name: 'test.png', path: 'test.png'),
            ],
            analyze: (_) async {
              events.add('transformer');
              if (failLocal) throw const SummaryFailure('로컬 실패');
              return TransformerReviewExport.parse(
                encode(response),
                terraReceipt: receipt,
              );
            },
            terraPreview: (images, proof) async {
              events.add('terra');
              expect(images.single.bytes, blob);
              expect(proof, receipt);
              if (failTerra) throw const SummaryFailure('Terra 모의 실패');
              return checked!;
            },
          ),
        ),
      ),
    );
    final photo = find.text('사진으로 Transformer 검토');
    final terra = find.text('Terra 추가 검토');
    final confirm = find.text('외부 전송 확인');
    expect(terra, findsNothing);
    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(events, ['transformer']);
    expect(terra, findsNothing);
    failLocal = false;
    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(terra, findsOneWidget);
    expect(events, ['transformer', 'transformer']);
    await tester.tap(terra);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terra 검토 취소'));
    await tester.pumpAndSettle();
    expect(events, ['transformer', 'transformer']);
    await tester.tap(terra);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(events, ['transformer', 'transformer', 'terra']);
    expect(find.text('Terra 모의 실패'), findsOneWidget);
    expect(terra, findsNothing);
    expect(confirm, findsNothing);
    failTerra = false;
    await tester.tap(photo);
    await tester.pumpAndSettle();
    await tester.tap(terra);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(events, [
      'transformer',
      'transformer',
      'terra',
      'transformer',
      'terra',
    ]);
    expect(find.text('Terra 검토 1건 · 주문 확정 없음'), findsOneWidget);
    expect(find.text('누존 · 드루와 · 4층 614'), findsOneWidget);
    expect(find.textContaining('품목 미확인'), findsNothing);
    expect(terra, findsNothing);
  });

  test(
    'Terra uses separate versioned route and refuses an order response',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final receipt = 'proof.${'a' * 64}';
      final photo = OrderFile(
        'b1-1',
        'do-not-send.png',
        'image/png',
        Uint8List.fromList([1]),
      );
      final base = jsonDecode(
        File('test/fixtures/order_summary_response.json').readAsStringSync(),
      );
      var marked = false, calls = 0;
      final transport = ProjectSummaryTransport(
        project: Uri.parse('https://staging.invalid'),
        publishableKey: 'test-publishable',
        accessToken: () async => 'test-session',
        clientFactory: () => MockClient((request) async {
          calls++;
          expect(request.url.path, '/functions/v1/transformer-terra-review');
          expect(request.followRedirects, false);
          expect(request.headers['x-transformer-review-receipt'], receipt);
          expect(request.headers['authorization'], 'Bearer test-session');
          expect(request.body, isNot(contains(photo.name)));
          expect(jsonDecode(request.body)['version'], 'order-summary.v2');
          return http.Response(
            jsonEncode(
              marked
                  ? {
                      'version': 'transformer-terra-review.v1',
                      'review_only': true,
                      'summary': base,
                    }
                  : base,
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      await expectLater(
        transport.extractTerraReview([photo], receipt),
        throwsA(isA<SummaryFailure>()),
      );
      marked = true;
      final accepted = await transport.extractTerraReview([photo], receipt);
      expect(accepted.rows, isNotEmpty);
      expect(calls, 2);
    },
    skip: !const bool.fromEnvironment('AGENT_UNCLE_TRANSFORMER_TERRA_REVIEW'),
  );

  test(
    'private Terra uses a separate path and requires a review envelope',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final token = '0' * 64;
      final proof = 'proof.${'a' * 64}';
      final photo = OrderFile(
        'b1-1',
        'secret-file-name.jpg',
        'image/jpeg',
        Uint8List.fromList([1, 2, 3]),
      );
      final base = jsonDecode(
        File('test/fixtures/order_summary_response.json').readAsStringSync(),
      );
      var calls = 0, wrapped = false;
      final client = MockClient((request) async {
        calls++;
        expect(
          request.url.toString(),
          'https://demo.tail1234.ts.net:8443/v1/terra-review',
        );
        expect(request.followRedirects, false);
        expect(request.headers['authorization'], 'Bearer $token');
        expect(request.headers['x-transformer-review-receipt'], proof);
        expect(request.headers['x-transformer-terra-confirm'], 'yes');
        expect(request.headers['x-transformer-terra-mode'], 'live');
        expect(request.body, isNot(contains(photo.name)));
        expect(jsonDecode(request.body)['version'], 'order-summary.v2');
        return http.Response(
          jsonEncode(
            wrapped
                ? {
                    'version': 'transformer-terra-review.v1',
                    'review_only': true,
                    'summary': base,
                  }
                : base,
          ),
          200,
          headers: {
            'content-type': 'application/json; charset=utf-8',
            'x-transformer-terra-provider': 'live',
          },
        );
      });
      Future<OrderSummary> send(String receipt) =>
          TransformerPhotoTransport.transferTerra(
            client,
            [photo],
            receipt,
            token: token,
            demoHost: 'demo.tail1234.ts.net',
            demoPort: 8443,
          );
      await expectLater(send('invalid'), throwsA(isA<SummaryFailure>()));
      expect(calls, 0);
      await expectLater(send(proof), throwsA(isA<SummaryFailure>()));
      wrapped = true;
      expect((await send(proof)).rows, isNotEmpty);
      expect(calls, 2);
    },
  );

  testWidgets('opens local export and clears stale data on rejection', (
    tester,
  ) async {
    var current = wire();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransformerReviewPanel(
            pick: () async =>
                XFile.fromData(encode(current), name: 'review.json'),
          ),
        ),
      ),
    );
    final button = find.text('Transformer 검토 결과 열기');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('원문 위치 2건 · 요청 미확인'), findsOneWidget);
    expect(find.text('원본 순번 2 · 합성 검토'), findsOneWidget);
    current = {...current, 'confirmation': true};
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Transformer 검토 파일 형식을 확인해 주세요.'), findsOneWidget);
    expect(find.text('원문 위치 2건 · 요청 미확인'), findsNothing);
  });
}
