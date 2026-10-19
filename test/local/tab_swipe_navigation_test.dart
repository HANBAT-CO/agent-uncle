import 'dart:async';

import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/data/local_workspace.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/order_history.dart';
import 'package:agent_uncle/local/presentation/retailer_orders.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:agent_uncle/local/presentation/uncle_orders.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show settle;
import 'ios_back_navigation_test.dart' show startApp;
import 'workspace_test.dart' show Fixture;

class _DelayedRemindersWorkspace extends LocalWorkspaceRepository {
  _DelayedRemindersWorkspace(Fixture fixture)
    : super(fixture.store, fixture.session);

  final refresh = Completer<void>();

  @override
  Future<void> refreshReminders() => refresh.future;
}

final _pager = find.byKey(const ValueKey('home-tab-pages'));
final _bar = find.byType(TdsLiquidTabBar);

Future<void> swipeTab(WidgetTester tester, {bool forward = true}) async {
  final header = tester.getRect(find.byKey(const ValueKey('page-header')));
  await tester.timedDragFrom(
    Offset(header.width * (forward ? .85 : .15), header.center.dy),
    Offset(header.width * (forward ? -.7 : .7), 0),
    const Duration(milliseconds: 400),
  );
  await settle(tester);
}

void expectTab(WidgetTester tester, AppRole role, int position) {
  expect(tester.widget<TdsLiquidTabBar>(_bar).selectedIndex, position);
  expect(
    tester.widget<HomeTabPage>(find.byType(HomeTabPage)).index,
    role.tabOrder[position].index,
  );
  expect(
    tester.widget<PageView>(_pager).controller!.page,
    closeTo(position, .001),
  );
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('알림 갱신이 늦어도 본문 스와이프와 탭 선택은 즉시 반영한다', (tester) async {
    late _DelayedRemindersWorkspace workspace;
    await startApp(
      tester,
      role: AppRole.uncle,
      workspace: (fixture) => workspace = _DelayedRemindersWorkspace(fixture),
    );
    addTearDown(() {
      if (!workspace.refresh.isCompleted) workspace.refresh.complete();
    });

    await swipeTab(tester);
    expectTab(tester, AppRole.uncle, 1);
    expect(workspace.refresh.isCompleted, isFalse);
    workspace.refresh.complete();
    await settle(tester);
    expectTab(tester, AppRole.uncle, 1);
  });

  testWidgets('저장할 초안이 없으면 탭 터치와 같은 호출에서 페이지를 전환한다', (tester) async {
    await startApp(tester);
    final selection = tester.widget<TdsLiquidTabBar>(_bar).onSelected(2);
    expect(tester.widget<PageView>(_pager).controller!.page, 2);
    expect(await selection, isTrue);
    await settle(tester);
    expectTab(tester, AppRole.retailer, 2);
  });

  for (final role in AppRole.values) {
    testWidgets(
      '$role: 손을 떼기 전에 탭 표시가 바뀌고 되돌리면 원래 선택으로 복귀한다',
      (tester) async {
        await startApp(tester, role: role);
        final barState = tester.element(_bar);
        final controller = tester.widget<PageView>(_pager).controller!;
        final header = tester.getRect(
          find.byKey(const ValueKey('page-header')),
        );
        final gesture = await tester.startGesture(
          Offset(header.width * .9, header.center.dy),
        );
        await gesture.moveBy(const Offset(-30, 0));
        await tester.pump();
        await gesture.moveBy(Offset(-header.width * .6, 0));
        await tester.pump();

        expect(controller.position.isScrollingNotifier.value, isTrue);
        expect(controller.page, inExclusiveRange(.5, 1));
        expect(tester.widget<TdsLiquidTabBar>(_bar).selectedIndex, 1);
        expect(tester.element(_bar), same(barState));

        await gesture.moveBy(Offset(header.width * .4, 0));
        await tester.pump();
        expect(controller.page, inExclusiveRange(0, .5));
        expect(tester.widget<TdsLiquidTabBar>(_bar).selectedIndex, 0);
        await tester.pump(const Duration(milliseconds: 300));
        await gesture.up();
        await settle(tester);
        expectTab(tester, role, 0);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      '$role: 좌우 스와이프는 탭 표시 순서를 따르고 양 끝에서 멈춘다',
      (tester) async {
        await startApp(tester, role: role);
        expectTab(tester, role, 0);
        await swipeTab(tester, forward: false);
        expectTab(tester, role, 0);

        for (var position = 1; position < role.tabOrder.length; position++) {
          await swipeTab(tester);
          expectTab(tester, role, position);
        }
        await swipeTab(tester);
        expectTab(tester, role, role.tabOrder.length - 1);
        for (
          var position = role.tabOrder.length - 2;
          position >= 0;
          position--
        ) {
          await swipeTab(tester, forward: false);
          expectTab(tester, role, position);
        }

        // 먼 탭을 눌러 이동한 뒤에도 스와이프 기준이 맞아야 한다.
        await tester.tap(find.widgetWithText(TdsTextButton, '내 정보'));
        await settle(tester);
        expectTab(tester, role, 4);
        await swipeTab(tester, forward: false);
        expectTab(tester, role, 3);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  testWidgets('짧은 가로 드래그와 세로 스크롤은 현재 탭을 유지한다', (tester) async {
    final f = await startApp(tester);
    // 빈 청구 카드가 작아져도 실제로 스크롤할 수 있는 화면에서 검증한다.
    tester.view.physicalSize = const Size(390, 640);
    await settle(tester);
    final header = tester.getRect(find.byKey(const ValueKey('page-header')));
    await tester.timedDragFrom(
      header.center,
      const Offset(-45, 0),
      const Duration(milliseconds: 650),
    );
    await settle(tester);
    expectTab(tester, AppRole.retailer, 0);

    final body = find.byKey(PageStorageKey('${f.retailer}-tab-2'));
    final vertical = find
        .descendant(of: body, matching: find.byType(Scrollable))
        .first;
    await tester.drag(body, const Offset(0, -300));
    await settle(tester);
    final position = tester.state<ScrollableState>(vertical).position;
    expect(position.pixels, greaterThan(0));
    expectTab(tester, AppRole.retailer, 0);

    final originalOffset = position.pixels;
    await swipeTab(tester);
    await swipeTab(tester);
    await swipeTab(tester, forward: false);
    await swipeTab(tester, forward: false);
    expectTab(tester, AppRole.retailer, 0);
    expect(tester.state<ScrollableState>(vertical).position, same(position));
    expect(position.pixels, closeTo(originalOffset, .01));
  });

  testWidgets('내부 가로 필터 스크롤·검색 입력은 탭을 바꾸지 않고 복귀 후 유지된다', (tester) async {
    await startApp(tester);
    await tester.tap(find.widgetWithText(TdsTextButton, '업무'));
    await settle(tester);
    expectTab(tester, AppRole.retailer, 1);
    final filters = find.byType(OrderHistoryFilters);
    await tester.ensureVisible(filters);
    await settle(tester);
    final horizontal = find.descendant(
      of: filters,
      matching: find.byType(Scrollable),
    );
    final filterPosition = tester.state<ScrollableState>(horizontal).position;
    await tester.drag(filters, const Offset(-220, 0));
    await settle(tester);
    expect(filterPosition.pixels, greaterThan(0));
    expectTab(tester, AppRole.retailer, 1);

    final search = find.descendant(
      of: find.byType(AppSearchField),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(search);
    await tester.enterText(search, '보존할 도매처');
    await settle(tester);
    final section = tester.state<RetailerOrdersSectionState>(
      find.byType(RetailerOrdersSection),
    );
    await swipeTab(tester);
    await tester.tap(find.widgetWithText(TdsTextButton, '내 정보'));
    await settle(tester);
    await tester.tap(find.widgetWithText(TdsTextButton, '업무'));
    await settle(tester);
    expectTab(tester, AppRole.retailer, 1);
    expect(
      tester.state<RetailerOrdersSectionState>(
        find.byType(RetailerOrdersSection),
      ),
      same(section),
    );
    expect(tester.widget<EditableText>(search).controller.text, '보존할 도매처');
    expect(tester.widget<EditableText>(search).focusNode.hasFocus, isFalse);
  });

  for (final saveFails in [false, true]) {
    testWidgets('스와이프 저장 대기 중 중복 전환 방지·저장 결과 반영: 실패=$saveFails', (
      tester,
    ) async {
      await startApp(tester);
      final saving = Completer<void>();
      var saveCalls = 0;
      final guard = TabSaveScope.of(tester.element(find.byType(Dashboard)))!;
      guard.save = () {
        saveCalls++;
        return saving.future;
      };
      await swipeTab(tester);
      expect(saveCalls, 1);
      expect(tester.widget<TdsLiquidTabBar>(_bar).selectedIndex, 0);
      expect(await tester.widget<TdsLiquidTabBar>(_bar).onSelected(4), isFalse);
      expect(saveCalls, 1);

      if (saveFails) {
        saving.completeError(StateError('저장 실패'));
      } else {
        saving.complete();
      }
      await settle(tester);
      expectTab(tester, AppRole.retailer, saveFails ? 0 : 1);
      guard.save = null;
      await swipeTab(tester);
      expectTab(tester, AppRole.retailer, saveFails ? 1 : 2);
    });
  }

  testWidgets('처음 업무 탭에 진입해도 홈에서 선택한 필터가 적용된다', (tester) async {
    await startApp(tester, role: AppRole.uncle);
    final recheck = find.byKey(const ValueKey('uncle-status-recheck'));
    await tester.ensureVisible(recheck);
    await tester.tap(recheck);
    await settle(tester);
    expectTab(tester, AppRole.uncle, 1);
    expect(
      tester
          .state<UncleOrdersSectionState>(find.byType(UncleOrdersSection))
          .filter,
      UncleOrderFilter.recheck,
    );
    await swipeTab(tester);
    await swipeTab(tester, forward: false);
    expect(
      tester
          .state<UncleOrdersSectionState>(find.byType(UncleOrdersSection))
          .filter,
      UncleOrderFilter.recheck,
    );
  });

  testWidgets(
    '상세 화면 중앙의 좌우 드래그는 탭을 바꾸지 않고 복귀 후 다시 전환된다',
    (tester) async {
      final f = await startApp(tester);
      await swipeTab(tester);
      await swipeTab(tester);
      unawaited(
        openPage<void>(
          tester.element(find.byType(ChatList)),
          ChatPage(f.uncle),
        ),
      );
      await settle(tester);
      expect(_bar, findsNothing);
      final route = ModalRoute.of(tester.element(find.byType(ChatPage)))!;
      for (final distance in [-200.0, 200.0]) {
        await tester.timedDragFrom(
          const Offset(195, 300),
          Offset(distance, 0),
          const Duration(milliseconds: 400),
        );
        await settle(tester);
        expect(route.isCurrent, isTrue);
        expect(tester.widget<PageView>(_pager).controller!.page, 2);
      }
      await tester.tap(find.byType(TdsTopNavigationBackButton));
      await settle(tester);
      expectTab(tester, AppRole.retailer, 2);
      await swipeTab(tester);
      expectTab(tester, AppRole.retailer, 3);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
