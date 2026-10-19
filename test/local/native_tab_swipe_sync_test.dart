import 'package:agent_uncle/local/domain/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show settle;
import 'ios_back_navigation_test.dart' show startApp;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('양쪽 역할에서 스와이프 중 같은 네이티브 유리 탭에 선택과 취소를 전달한다', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const capabilities = MethodChannel('tds/liquid_glass/capabilities');
    final channels = <MethodChannel>[];
    final tabIds = <int>[];
    final disposedIds = <int>[];
    final selections = <int>[];
    messenger.setMockMethodCallHandler(capabilities, (_) async => true);
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        final args = call.arguments as Map;
        final id = args['id'] as int;
        final channel = MethodChannel('tds/liquid_glass/$id');
        channels.add(channel);
        messenger.setMockMethodCallHandler(channel, (update) async {
          if (update.method == 'update') {
            final data = update.arguments as Map;
            if (data['kind'] == 'tabs') {
              if (!tabIds.contains(id)) tabIds.add(id);
              selections.add(data['selected'] as int);
            }
          }
          return null;
        });
      } else if (call.method == 'dispose') {
        disposedIds.add(call.arguments as int);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(capabilities, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
    for (final role in AppRole.values) {
      final tabCount = tabIds.length;
      await startApp(tester, role: role);
      final nativeTab = find.descendant(
        of: find.byType(TdsLiquidTabBar),
        matching: find.byType(UiKitView),
      );
      expect(nativeTab, findsOneWidget);
      expect(tabIds, hasLength(tabCount + 1));
      expect(selections.last, 0);
      final tabId = tabIds.last;
      final nativeElement = tester.element(nativeTab);
      final controller = tester
          .widget<PageView>(find.byKey(const ValueKey('home-tab-pages')))
          .controller!;
      final header = tester.getRect(find.byKey(const ValueKey('page-header')));
      final gesture = await tester.startGesture(
        // 네이티브 알림 버튼의 터치 영역을 피해서 본문을 드래그한다.
        Offset(header.width * .65, header.center.dy),
      );
      await gesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      await gesture.moveBy(Offset(-header.width * .6, 0));
      await tester.pump();

      expect(controller.position.isScrollingNotifier.value, isTrue);
      expect(controller.page, inExclusiveRange(.5, 1));
      expect(selections.last, 1);
      expect(tester.element(nativeTab), same(nativeElement));

      await gesture.moveBy(Offset(header.width * .4, 0));
      await tester.pump();
      expect(selections.last, 0);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await settle(tester);
      expect(controller.page, closeTo(0, .001));
      expect(tabIds, hasLength(tabCount + 1));
      expect(disposedIds, isNot(contains(tabId)));
      expect(tester.element(nativeTab), same(nativeElement));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
}
