import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/foreground_notices.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show settle, drainClose;
import 'workspace_test.dart' show Fixture;

Record notice(
  String id, {
  String owner = 'retailer',
  bool read = false,
  String kind = 'request',
  String created = '2026-10-16T12:00:00Z',
}) => Record(id, {
  'ownerId': owner,
  'read': read,
  'kind': kind,
  'createdAt': created,
});

void main() {
  const account = Account('retailer', {});

  test('최초 알림·읽음·다른 계정·꺼둔 종류는 표시하지 않고 새 알림은 한 번만 표시한다', () {
    final feed = ForegroundNoticeFeed();
    final old = notice('old');
    expect(feed.update(account, [old], true), isEmpty);
    final fresh = notice('fresh');
    expect(feed.update(account, [fresh, old], true).map((n) => n.id), [
      'fresh',
    ]);
    expect(feed.update(account, [fresh, old], true), isEmpty);
    expect(
      feed.update(account, [
        notice('read', read: true),
        notice('other', owner: 'other'),
      ], true),
      isEmpty,
    );
    expect(
      feed.update(
        const Account('retailer', {
          'notificationSettings': {'chat': false},
        }),
        [notice('chat', kind: 'chat')],
        true,
      ),
      isEmpty,
    );
    expect(
      feed.update(const Account('other', {}), [
        notice('other-new', owner: 'other'),
      ], true),
      isEmpty,
    );
    expect(feed.update(account, [fresh, old], true), isEmpty);
  });

  test('백그라운드에서 받은 알림과 복귀 뒤 늦게 동기화된 과거 알림을 재생하지 않는다', () {
    final feed = ForegroundNoticeFeed();
    feed.update(account, [], true);
    expect(feed.update(account, [notice('background')], false), isEmpty);
    feed.resume(DateTime.parse('2026-10-16T12:01:00Z'));
    expect(
      feed.update(account, [notice('delayed'), notice('background')], true),
      isEmpty,
    );
    expect(
      feed
          .update(account, [
            notice('live', created: '2026-10-16T12:01:01Z'),
          ], true)
          .single
          .id,
      'live',
    );
  });

  for (final blocked in [false, true]) {
    testWidgets('실시간 상단 알림을 누르면 초안을 저장하고 요청으로 이동한다: 저장 실패 $blocked', (
      tester,
    ) async {
      final f = Fixture();
      late String requestId;
      await tester.runAsync(() async {
        await f.start();
        await f.session.finishOnboarding();
        requestId = await f.request();
      });
      final app = AppServices(
        session: f.session,
        workspace: f.workspace,
        attachments: f.attachments,
      );
      await tester.pumpWidget(AgentUncleApp(services: app));
      await settle(tester);
      expect(find.byType(TdsPointToast), findsNothing);
      var saves = 0;
      final guard = TabSaveScope.of(tester.element(find.byType(Dashboard)))!;
      guard.save = () async {
        saves++;
        if (blocked) throw const AppFailure('초안 저장 실패');
      };
      final noticeId = newId();
      await tester.runAsync(
        () => f.store.write(f.uncle, '', (s) {
          s.put('notices', noticeId, {
            'ownerId': f.retailer,
            'kind': 'request',
            'targetId': requestId,
            'requestId': requestId,
            'title': '요청을 수락했어요',
            'read': false,
            'createdAt': DateTime.now().toIso8601String(),
          });
          return '';
        }),
      );
      await settle(tester);
      final toast = find.byType(TdsPointToast);
      expect(toast, findsOneWidget);
      final text = tester.widget<TdsPointToast>(toast).text;
      expect(text, contains('사입 업체님이 사입 요청을 수락했어요'));
      await tester.tap(find.text(text));
      await settle(tester);
      expect(saves, greaterThan(0));
      if (blocked) {
        expect(find.byType(RequestDetailPage), findsNothing);
        expect(find.text('알림을 열지 못했어요'), findsOneWidget);
        expect(
          f.workspace
              .records('notices')
              .firstWhere((n) => n.id == noticeId)
              .b('read'),
          isFalse,
        );
      } else {
        expect(find.byType(RequestDetailPage), findsOneWidget);
        expect(
          f.workspace
              .records('notices')
              .firstWhere((n) => n.id == noticeId)
              .b('read'),
          isTrue,
        );
        expect(f.session.pendingDestination, isNull);
      }
      expect(tester.takeException(), isNull);
      guard.save = null;
      await tester.pumpWidget(const SizedBox());
      app.dispose();
      await drainClose(tester, f.store.close());
    });
  }

  testWidgets('연속 알림은 차례로 표시하고 복귀 시 과거 알림은 숨긴다', (tester) async {
    final f = Fixture();
    await tester.runAsync(() async {
      await f.start();
      await f.session.finishOnboarding();
    });
    final app = AppServices(
      session: f.session,
      workspace: f.workspace,
      attachments: f.attachments,
    );
    await tester.pumpWidget(AgentUncleApp(services: app));
    await settle(tester);
    await tester.runAsync(
      () => f.store.write(f.uncle, '', (s) {
        for (final id in ['first', 'second']) {
          s.put('notices', id, {
            'ownerId': f.retailer,
            'kind': 'chat',
            'targetId': f.uncle,
            'title': id,
            'read': false,
            'createdAt': DateTime.now().toIso8601String(),
          });
        }
        return '';
      }),
    );
    await settle(tester);
    expect(
      tester.widget<TdsPointToast>(find.byType(TdsPointToast)).text,
      endsWith('first'),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(
      tester.widget<TdsPointToast>(find.byType(TdsPointToast)).text,
      endsWith('second'),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.byType(TdsPointToast), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    app.dispose();
    await drainClose(tester, f.store.close());
  });
}
