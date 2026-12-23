import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../document_reader_test.dart' show syntheticOrderBook;
import '../local/workspace_test.dart' show Fixture;
import '../local/app_flow_test.dart' show drainWork;

/// 파일 선택기에서 돌아온 XLSX 바이트부터 실제 앱의 경로를 따른다.
Future<void> runOrderScenario(
  WidgetTester t, {
  Future<void> Function(String)? shot,
  XFile? workbook,
}) async {
  final f = Fixture();
  await t.runAsync(() async {
    await f.start();
    await f.session.finishOnboarding();
    await f.session.signIn(f.uncle);
  });
  final picked = <OrderInputSource>[];
  final app = AppServices(
    session: f.session,
    workspace: f.workspace,
    attachments: f.attachments,
    orderPicker: (source, _, _) async {
      // iOS에서는 콜백이 프레임 도중 실행될 수 있어 검증은 다음 프레임에서 한다.
      picked.add(source);
      return [
        workbook ??
            XFile.fromData(
              syntheticOrderBook(),
              name: '업무.xlsx',
              path: '업무.xlsx',
            ),
      ];
    },
  );
  Future<void> settle() async {
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await t.pumpAndSettle();
  }

  Future<void> wait(Finder target) async {
    for (int i = 0; i < 40 && target.evaluate().isEmpty; i++) {
      await settle();
    }
    expect(
      target,
      findsWidgets,
      reason: t
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data)
          .whereType<String>()
          .join(' · '),
    );
  }

  Future<void> tap(Finder target) async {
    await wait(target);
    await t.ensureVisible(target.first);
    await settle();
    await t.tap(target.first);
    await settle();
  }

  Future<void> enter(String label, String input) async {
    final target = find.descendant(
      of: find.byWidgetPredicate((w) => w is Field && w.label == label),
      matching: find.byType(EditableText),
    );
    await t.ensureVisible(target);
    await t.enterText(target, input);
    await settle();
  }

  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> hit(String label) => tap(find.text(label));
  try {
    await t.pumpWidget(AgentUncleApp(services: app));
    await settle();
    await shot?.call('01-home');
    await tap(key('order-local-screen'));
    await shot?.call('02-import');
    await tap(key('import-text'));
    await enter('주문 내용', '소매처: 가을점\n디오트 3층 1-10 드루와\n뉴 2층 K07 봄날\n감사합니다');
    await shot?.call('03-text');
    await hit('이 기기에서 정리');
    await wait(key('capture-row-1'));
    expect(find.text('확인 필요 1'), findsOneWidget);
    expect(find.text('일반 주문 1건 검토'), findsOneWidget);
    await shot?.call('04-list');
    await hit('확인 필요 1');
    expect(key('capture-row-1'), findsNothing);
    await tap(key('capture-row-0'));
    await enter('시장(상가)', '청평화');
    await enter('도매처명', '수정상회');
    await enter('호수', '나27');
    await enter('소매처명 (선택)', '겨울점');
    await shot?.call('05-edit');
    await hit('이번 주문만 확인');
    await wait(find.textContaining('수정상회 · 확인함'));
    expect(find.textContaining('청평화 3층 나27 · 겨울점'), findsOneWidget);
    await tap(find.widgetWithText(TdsTextButton, '추가'));
    await wait(key('import-workbook'));
    expect(t.widget<Item>(key('import-workbook')).onTap, isNotNull);
    await t.tap(find.text('엑셀 파일').hitTestable());
    for (var i = 0; i < 40 && picked.isEmpty; i++) {
      await settle();
    }
    expect(picked, [OrderInputSource.workbook]);
    await wait(find.text('일반 주문 2건 검토'));
    await t.scrollUntilVisible(
      key('capture-row-2'),
      100,
      scrollable: find
          .descendant(
            of: key('local-orders'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await settle();
    expect(find.textContaining('누죤 2층 007 · 가을마켓'), findsOneWidget);
    await hit('일반 주문 2건 검토');
    expect(find.textContaining('수정상회'), findsNothing);
    await tap(key('local-batch-1'));
    expect(find.text('1건 일괄 확인'), findsOneWidget);
    await tap(key('local-batch-1'));
    await shot?.call('06-bulk');
    await hit('2건 일괄 확인');
    expect(find.text('확인한 3건 복사'), findsOneWidget);
    await shot?.call('07-final');
    await tap(find.byType(TdsTopNavigationBackButton));
    await tap(key('order-local-screen'));
    expect(find.text('확인한 3건 복사'), findsOneWidget);
    expect(f.workspace.records('requests'), isEmpty);
    expect(f.workspace.records('drafts'), isEmpty);
    expect(t.takeException(), isNull);
    await drainWork(t, f.session.signIn(f.retailer));
    await settle();
    expect(find.textContaining('수정상회'), findsNothing);
    expect(find.text('확인한 3건 복사'), findsNothing);
  } finally {
    await t.pumpWidget(const SizedBox());
    app.dispose();
    await drainWork(t, f.store.close());
  }
}
