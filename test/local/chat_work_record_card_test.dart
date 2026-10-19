import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_flow_test.dart' show drainClose, settle;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;

void main() {
  testWidgets('업무 기록 카드는 단계와 관련 요청을 한눈에 보여 준다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await fixture.request();
    });
    final services = AppServices(
      session: fixture.session,
      workspace: fixture.workspace,
      attachments: fixture.attachments,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      services.dispose();
      await drainClose(tester, fixture.store.close());
    });

    await tester.pumpWidget(
      AppScope(services: services, child: branded(ChatPage(fixture.uncle))),
    );
    await settle(tester);

    expect(find.text('업무 기록'), findsOneWidget);
    expect(find.text('현재 확인 대기'), findsOneWidget);
    final related = find.byWidgetPredicate(
      (widget) => widget is Item && widget.title == '관련 요청 열기',
    );
    expect(related, findsOneWidget);
    expect(tester.widget<Item>(related).subtitle, contains('셔츠'));
    await tester.ensureVisible(related);
    await tester.tap(related);
    await settle(tester);
    expect(
      tester.widget<RequestDetailPage>(find.byType(RequestDetailPage)).id,
      requestId,
    );
    expect(tester.takeException(), isNull);
  });
}
