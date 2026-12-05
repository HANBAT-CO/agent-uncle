import 'dart:async';
import 'dart:convert';
import 'package:agent_uncle/features/auth/data/summary_account.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const owner = '11111111-1111-4111-8111-111111111111';
  final user = {
    'id': owner,
    'aud': 'authenticated',
    'email': 'fixture@example.invalid',
    'app_metadata': {
      'providers': ['kakao', 'google'],
    },
    'user_metadata': {},
    'created_at': '2026-01-01T00:00:00Z',
  };
  late SupabaseClient client;
  late ProjectSummaryAccount account;
  late Future<http.Response> Function(http.Request) handler;
  late String jwt;
  late int cleared, finished;
  http.Response reply(http.Request req, Object value, [int status = 200]) =>
      http.Response.bytes(
        utf8.encode(jsonEncode(value)),
        status,
        headers: {'content-type': 'application/json'},
        request: req,
      );
  setUp(() async {
    cleared = 0;
    finished = 0;
    handler = (req) async => throw StateError('unexpected ${req.url.path}');
    client = SupabaseClient(
      'https://synthetic.invalid',
      'synthetic-public',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((req) => handler(req)),
    );
    final payload = base64Url.encode(
      utf8.encode(
        jsonEncode({
          'sub': owner,
          'exp':
              DateTime.now()
                  .add(const Duration(hours: 1))
                  .millisecondsSinceEpoch ~/
              1000,
        }),
      ),
    );
    jwt = 'e30.$payload.synthetic';
    await client.auth.recoverSession(
      jsonEncode({
        'access_token': jwt,
        'refresh_token': 'synthetic-refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': user,
      }),
    );
    account = ProjectSummaryAccount(
      client,
      owner,
      () async {
        finished++;
      },
      clearDevice: (_, id) async {
        expect(id, owner);
        cleared++;
      },
    );
  });
  tearDown(() => client.dispose());
  test('인증된 본인 계정 조회와 표시 이름만 갱신한다', () async {
    final paths = <String>[];
    handler = (req) async {
      expect(req.url.host, 'synthetic.invalid');
      expect(req.headers['Authorization'], 'Bearer $jwt');
      paths.add(req.url.path);
      switch (req.url.path) {
        case '/rest/v1/rpc/saip_account_active':
          return reply(req, true);
        case '/rest/v1/saip_records':
          expect(req.url.queryParameters['id'], 'eq.$owner');
          expect(req.url.queryParameters['collection'], 'eq.accounts');
          return reply(req, [
            {'nickname': '합성 이름', 'name': null, 'label': null},
          ]);
        case '/auth/v1/user':
          final body = jsonDecode(req.body);
          expect(body['data'], {'summary_display_name': '새 표시 이름'});
          return reply(req, {...user, 'user_metadata': body['data']});
        default:
          throw StateError(req.url.path);
      }
    };
    expect(await account.isActive(), isTrue);
    final profile = await account.profile();
    expect(profile.displayName, '합성 이름');
    expect(profile.providers, ['google', 'kakao']);
    await expectLater(account.saveDisplayName(' '), throwsFormatException);
    await account.saveDisplayName(' 새 표시 이름 ');
    expect((await account.profile()).displayName, '새 표시 이름');
    final other = ProjectSummaryAccount(client, 'other', () async {});
    await expectLater(other.profile(), throwsStateError);
    await expectLater(other.deleteAccount(), throwsStateError);
    expect(paths, [
      '/rest/v1/rpc/saip_account_active',
      '/rest/v1/saip_records',
      '/auth/v1/user',
      '/rest/v1/saip_records',
    ]);
  });
  test('탈퇴는 명시적 완료 응답만 인정하고 중복 요청을 하나로 묶는다', () async {
    var requests = 0;
    final gate = Completer<void>();
    handler = (req) async {
      requests++;
      expect(req.method, 'POST');
      expect(req.url.path, '/functions/v1/delete-account');
      expect(req.headers['Authorization'], 'Bearer $jwt');
      expect(jsonDecode(req.body), {'confirm': true});
      if (requests == 1) return reply(req, {'deleted': false});
      if (requests == 2) return reply(req, {'error': 'synthetic partial'}, 503);
      await gate.future;
      return reply(req, {'deleted': true});
    };
    await expectLater(account.deleteAccount(), throwsStateError);
    await expectLater(
      account.deleteAccount(),
      throwsA(isA<FunctionException>()),
    );
    expect(cleared, 0);
    expect(finished, 0);
    final one = account.deleteAccount(), two = account.deleteAccount();
    expect(identical(one, two), true);
    gate.complete();
    await Future.wait([one, two]);
    expect(requests, 3);
    expect(cleared, 1);
    expect(finished, 1);
  });
}
