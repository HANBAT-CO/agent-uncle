import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show drainClose, enter, settle, tapButton;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;

const _rows = <Data>[
  {'wholesaler': '남평화', 'location': '1층 A열', 'paymentMode': 'direct'},
  {'wholesaler': '디오트', 'location': '2층 B열', 'paymentMode': 'advance'},
];

void main() {
  for (final approve in [true, false]) {
    testWidgets('소매업자에게 온 변경 제안을 제일 먼저 검토한다 · 승인 $approve', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(approve ? 360 : 320, 780);
      addTearDown(tester.view.reset);
      final f = Fixture();
      late String id;
      await tester.runAsync(() async {
        await f.start();
        id = await f.wholesalerRequest(wholesalers: [_rows.first]);
        await f.accept(id);
        await f.workspace.propose(
          id,
          'change',
          {
            'requestType': 'wholesaler',
            'wholesalers': [_rows.last],
            'address': '서울시 중구',
            'addressDetail': '101호',
            'reason': '도매처 이전',
          },
          f.workspace.request(id)!.version,
          newId(),
        );
        await f.session.signIn(f.retailer);
      });
      final app = AppServices(
        session: f.session,
        workspace: f.workspace,
        attachments: f.attachments,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        app.dispose();
        await drainClose(tester, f.store.close());
      });
      await tester.pumpWidget(
        AppScope(
          services: app,
          child: branded(RequestDetailPage(id), scale: approve ? 100 : 160),
        ),
      );
      await settle(tester);
      expect(find.text('삼촌이 변경을 요청했어요'), findsOneWidget);
      expect(find.byType(ProposalCard), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(ProposalCard)).dy,
        lessThan(tester.getTopLeft(find.text('삼촌 정보')).dy),
      );
      final reject = find.widgetWithText(TdsButton, '제안 거절');
      final accept = find.widgetWithText(TdsButton, '변경 내용 확정');
      if (approve) {
        expect(accept.hitTestable(), findsOneWidget);
        expect(
          tester.getCenter(reject).dx,
          lessThan(tester.getCenter(accept).dx),
        );
        await tester.tap(find.text('변경 대기중'));
        await settle(tester);
        expect(find.text('변경 내용'), findsOneWidget);
        expect(find.text('디오트'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await settle(tester);
        await tapButton(tester, '변경 내용 확정');
        expect(find.text('협의한 내용을 확정할까요?'), findsOneWidget);
        expect(find.textContaining('2층 B열'), findsOneWidget);
        await tester.tap(find.text('취소').last);
        await settle(tester);
        expect(f.workspace.records('proposals').single.s('status'), 'pending');
        expect(
          requestWholesalers(
            f.workspace.request(id)!.data,
          ).single['wholesaler'],
          '남평화',
        );
        await tapButton(tester, '변경 내용 확정');
        await tester.tap(find.text('확인').last);
        await settle(tester);
      } else {
        await tapButton(tester, '제안 거절');
      }
      expect(
        f.workspace.records('proposals').single.s('status'),
        approve ? 'approved' : 'rejected',
      );
      expect(f.workspace.request(id)!.s('proposalId'), isEmpty);
      expect(
        requestWholesalers(f.workspace.request(id)!.data).single['wholesaler'],
        approve ? '디오트' : '남평화',
      );
      expect(find.text('삼촌이 변경을 요청했어요'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  for (final legacy in [false, true]) {
    for (final kind in ['change', 'cancel']) {
      testWidgets('도매처 협의 제출·승인: 이전 요청 $legacy / $kind', (tester) async {
        final f = Fixture();
        late String id;
        await tester.runAsync(() async {
          await f.start();
          id = legacy
              ? await f.request()
              : await f.wholesalerRequest(wholesalers: _rows);
          await f.accept(id);
          await f.session.signIn(f.retailer);
        });
        final app = AppServices(
          session: f.session,
          workspace: f.workspace,
          attachments: f.attachments,
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          app.dispose();
          await drainClose(tester, f.store.close());
        });
        await tester.pumpWidget(
          AppScope(services: app, child: branded(ProposalPage(id, kind))),
        );
        await settle(tester);
        expect(find.text('상품명'), findsNothing);
        expect(find.text('옵션'), findsNothing);
        if (kind == 'change') {
          for (final choice in tester.widgetList<Choices>(
            find.byType(Choices),
          )) {
            choice.onChanged('직접 결제');
          }
          await settle(tester);
          final nameField = find
              .byWidgetPredicate((w) => w is Field && w.label == '도매처 이름')
              .first;
          tester.widget<Field>(nameField).controller.text = '변경 도매처';
        } else {
          await tester.tap(find.byType(TdsCheckbox).first);
        }
        await enter(tester, '사유·협의할 처리 방법', '도매처 일정 변경');
        await tapButton(tester, '상대방에게 확인 요청');
        final proposal = f.workspace.records('proposals').single;
        final values = mapOf(proposal.data, 'values');
        if (!legacy) {
          expect(values.containsKey('product'), isFalse);
          expect(values.containsKey('quantity'), isFalse);
          expect(values.containsKey('photos'), isFalse);
        }
        await tester.runAsync(() async {
          await f.session.signIn(f.uncle);
          await f.workspace.respondProposal(
            proposal.id,
            true,
            proposal.version,
            newId(),
          );
        });
        final request = f.workspace.request(id)!;
        expect(request.quantity, legacy ? 3 : 1);
        if (kind == 'change') {
          expect(request.s('wholesaler'), '변경 도매처');
          expect(request.s('product'), legacy ? '셔츠' : '');
        } else if (legacy) {
          expect(request.cancelled, 3);
        } else {
          expect(requestWholesalers(request.data).single['wholesaler'], '디오트');
          expect(request.cancelled, 0);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('취소 검토는 서버에 보관한 도매처 이름과 위치를 표시한다', (tester) async {
    final f = Fixture();
    late Record proposal;
    await tester.runAsync(() async {
      await f.start();
      final id = await f.wholesalerRequest(wholesalers: _rows);
      await f.accept(id);
      await f.session.signIn(f.retailer);
      await f.workspace.propose(
        id,
        'cancel',
        {
          'wholesalerIndexes': [1],
          'reason': '오늘 휴무',
        },
        f.workspace.request(id)!.version,
        newId(),
      );
      proposal = f.workspace.records('proposals').single;
    });
    final app = AppServices(
      session: f.session,
      workspace: f.workspace,
      attachments: f.attachments,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      app.dispose();
      await drainClose(tester, f.store.close());
    });
    await tester.pumpWidget(
      AppScope(
        services: app,
        child: branded(
          PageFrame(title: '협의 검토', children: [ProposalCard(proposal)]),
        ),
      ),
    );
    await settle(tester);
    expect(find.textContaining('디오트'), findsOneWidget);
    await tester.tap(find.text('취소 · 상대 확인 대기'));
    await settle(tester);
    expect(find.text('디오트'), findsOneWidget);
    expect(find.textContaining('2층 B열'), findsOneWidget);
    expect(find.text('상품'), findsNothing);
    expect(find.text('수량'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
