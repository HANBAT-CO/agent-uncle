import 'dart:async';

import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show settle;
import 'ios_back_navigation_test.dart' show startApp;
import 'tab_swipe_navigation_test.dart' show expectTab;

const _exitMessage = '한번 더 누르면 사입삼촌이 종료됩니다';
final _bar = find.byType(TdsLiquidTabBar);
const _android = TargetPlatformVariant({TargetPlatform.android});

List<MethodCall> captureExits(WidgetTester tester) {
  final exits = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'SystemNavigator.pop') exits.add(call);
      return null;
    },
  );
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });
  return exits;
}

Future<void> back(WidgetTester tester) async {
  expect(await tester.binding.handlePopRoute(), isTrue);
  await settle(tester);
}

void main() {
  for (final role in AppRole.values) {
    testWidgets('$role: 다른 탭 → 홈 → 종료 안내 → 앱 종료', (tester) async {
      final exits = captureExits(tester);
      await startApp(tester, role: role);

      for (var position = 1; position < role.tabOrder.length; position++) {
        await tester.widget<TdsLiquidTabBar>(_bar).onSelected(position);
        await settle(tester);
        expectTab(tester, role, position);
        await back(tester);
        expectTab(tester, role, 0);
        expect(find.text(_exitMessage), findsNothing);
        expect(exits, isEmpty);
      }

      await back(tester);
      expectTab(tester, role, 0);
      expect(find.text(_exitMessage), findsOneWidget);
      expect(exits, isEmpty);
      await back(tester);
      expect(exits, hasLength(1));
    }, variant: _android);
  }

  testWidgets('홈에서 안내 후 2초가 지나면 다시 두 번 눌러야 종료한다', (tester) async {
    final exits = captureExits(tester);
    await startApp(tester);
    await back(tester);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(find.text(_exitMessage), findsNothing);
    await back(tester);
    expect(exits, isEmpty);
    expect(find.text(_exitMessage), findsOneWidget);
    await back(tester);
    expect(exits, hasLength(1));
  }, variant: _android);

  testWidgets('종료 안내 후 다른 탭으로 이동하면 종료 대기를 초기화한다', (tester) async {
    final exits = captureExits(tester);
    await startApp(tester);
    await back(tester);
    await tester.widget<TdsLiquidTabBar>(_bar).onSelected(2);
    await settle(tester);
    expect(find.text(_exitMessage), findsNothing);
    await back(tester);
    expectTab(tester, AppRole.retailer, 0);
    expect(find.text(_exitMessage), findsNothing);
    await back(tester);
    expect(find.text(_exitMessage), findsOneWidget);
    expect(exits, isEmpty);
    await back(tester);
    expect(exits, hasLength(1));
  }, variant: _android);

  testWidgets('상세에서는 현재 탭으로 돌아오고 다음 뒤로가기에서 홈으로 이동한다', (tester) async {
    final exits = captureExits(tester);
    final f = await startApp(tester);
    await tester.widget<TdsLiquidTabBar>(_bar).onSelected(2);
    await settle(tester);
    unawaited(
      openPage<void>(tester.element(find.byType(ChatList)), ChatPage(f.uncle)),
    );
    await settle(tester);
    expect(find.byType(ChatPage), findsOneWidget);
    await back(tester);
    expect(find.byType(ChatPage), findsNothing);
    expectTab(tester, AppRole.retailer, 2);
    expect(find.text(_exitMessage), findsNothing);
    await back(tester);
    expectTab(tester, AppRole.retailer, 0);
    expect(find.text(_exitMessage), findsNothing);
    expect(exits, isEmpty);
  }, variant: _android);

  testWidgets('종료 안내 후 상세 화면을 열면 종료 대기를 초기화한다', (tester) async {
    final exits = captureExits(tester);
    await startApp(tester);
    await back(tester);
    unawaited(
      openPage<void>(
        tester.element(find.byType(HomeTabPage)),
        const NoticesPage(),
      ),
    );
    await settle(tester);
    expect(find.text(_exitMessage), findsNothing);
    await back(tester);
    expect(find.byType(NoticesPage), findsNothing);
    await back(tester);
    expect(find.text(_exitMessage), findsOneWidget);
    expect(exits, isEmpty);
  }, variant: _android);

  testWidgets('앱을 벗어났다가 돌아오면 종료 대기를 초기화한다', (tester) async {
    final exits = captureExits(tester);
    await startApp(tester);
    await back(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    await back(tester);
    expect(find.text(_exitMessage), findsOneWidget);
    expect(exits, isEmpty);
    await back(tester);
    expect(exits, hasLength(1));
  }, variant: _android);

  testWidgets('홈 복귀 시 저장 중 중복 뒤로가기를 막고 저장 실패 시 현재 탭을 유지한다', (tester) async {
    final exits = captureExits(tester);
    await startApp(tester);
    await tester.widget<TdsLiquidTabBar>(_bar).onSelected(2);
    await settle(tester);
    final guard = TabSaveScope.of(tester.element(find.byType(ChatList)))!;
    final saving = Completer<void>();
    var saves = 0;
    guard.save = () {
      saves++;
      return saving.future;
    };
    await back(tester);
    await back(tester);
    expect(saves, 1);
    expectTab(tester, AppRole.retailer, 2);
    expect(exits, isEmpty);
    saving.completeError(StateError('저장 실패'));
    await settle(tester);
    expectTab(tester, AppRole.retailer, 2);
    expect(find.text(_exitMessage), findsNothing);
    guard.save = null;
    await back(tester);
    expectTab(tester, AppRole.retailer, 0);
    expect(exits, isEmpty);
  }, variant: _android);
}
