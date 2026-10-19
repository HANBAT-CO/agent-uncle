import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_flow_test.dart' show drainClose, settle, tapButton;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;

Future<void> patchRequestRecord(
  Fixture fixture,
  String requestId,
  Data Function(Data current) update,
) async {
  await fixture.store.write(fixture.uncle, 'patch-$requestId-${newId()}', (
    state,
  ) {
    final current = Map<String, Object?>.from(
      state.require('requests', requestId),
    );
    state.put('requests', requestId, update(current));
    return requestId;
  });
}

Future<String> createWholesalerRequest(
  Fixture fixture, {
  required List<Data> wholesalers,
  String address = '부산시 해운대구',
  String addressDetail = '302호',
  String receivingShop = '팝업매장',
  String note = '문 앞 전달',
}) async {
  await fixture.session.signIn(fixture.retailer);
  final id = newId();
  await fixture.workspace.saveDraft(id, {
    'uncleId': fixture.uncle,
    'requestType': 'wholesaler',
    'wholesalers': wholesalers,
    'address': address,
    'addressDetail': addressDetail,
    'receivingShop': receivingShop,
    'destinationOverride': true,
    'note': note,
  });
  await fixture.workspace.sendDraft(id, 'send-$id');
  return id;
}

Future<void> pumpDetail(
  WidgetTester tester,
  Fixture fixture,
  String requestId,
) async {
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
    AppScope(services: services, child: branded(RequestDetailPage(requestId))),
  );
  await settle(tester);
}

void main() {
  testWidgets('삼촌 pending 도매처 상세는 소매업자 정보가 먼저 보인다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await createWholesalerRequest(
        fixture,
        wholesalers: [
          {
            'wholesaler': '동대문 1',
            'location': 'A동 1층',
            'paymentMode': 'advance',
          },
          {'wholesaler': '남대문 2', 'location': 'B동 2층', 'paymentMode': 'direct'},
        ],
      );
      await fixture.session.signIn(fixture.uncle);
    });

    await pumpDetail(tester, fixture, requestId);

    expect(find.text('소매 매장님의 사입 요청'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('소매업자 정보')).dy,
      lessThan(tester.getTopLeft(find.text('도매처 정보')).dy),
    );
    expect(
      tester.getTopLeft(find.text('도매처 정보')).dy,
      lessThan(tester.getTopLeft(find.text('요청 관리')).dy),
    );
    expect(find.text('소매 매장'), findsOneWidget);
    final retailerSummary = tester.widget<Item>(
      find.byWidgetPredicate((w) => w is Item && w.title == '소매 매장'),
    );
    expect(retailerSummary.subtitle, contains('담당자'));
    expect(
      retailerSummary.subtitle,
      contains(fixture.workspace.profile(fixture.retailer)!.s('phone')),
    );
    expect(find.text('기본 주소'), findsOneWidget);
    expect(find.text('서울시 중구 101호'), findsOneWidget);
    expect(find.text('이번 요청 수령지'), findsOneWidget);
    expect(find.text('부산시 해운대구 302호'), findsOneWidget);
    expect(find.text('수령 상호'), findsOneWidget);
    expect(find.text('팝업매장'), findsOneWidget);
    expect(find.text('요청 시각'), findsOneWidget);
    expect(find.text('동대문 1'), findsOneWidget);
    expect(find.text('A동 1층 · 대납 요청'), findsOneWidget);
    expect(find.text('남대문 2'), findsOneWidget);
    expect(find.text('B동 2층 · 직접 결제'), findsOneWidget);
    expect(find.text('요청 메모'), findsOneWidget);
    expect(find.text('문 앞 전달'), findsOneWidget);
    expect(find.text('채팅 열기'), findsOneWidget);
    expect(find.text('요청 거절'), findsOneWidget);
    expect(find.text('잠금화면에서 진행 보기'), findsNothing);
    expect(find.text('전달·수령 내역'), findsNothing);
    expect(find.text('처리 이력'), findsNothing);
    expect(find.text('상품 전달하기'), findsNothing);
    expect(find.text('현장 지급 기록'), findsNothing);
    expect(find.text('팀 업무 보기'), findsNothing);
    expect(find.text('상품수량배송지 변경 협의'), findsNothing);
    expect(find.text('취소 협의'), findsNothing);
  });

  testWidgets('삼촌 accepted 도매처 상세는 수락 시각 fallback과 액션 세트를 쓴다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    late Record acceptedEvent;
    const futureUpdatedAt = '2031-04-09T18:35:00.000';
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await createWholesalerRequest(
        fixture,
        wholesalers: [
          {
            'wholesaler': '동대문 1',
            'location': 'A동 1층',
            'paymentMode': 'advance',
          },
        ],
        note: '입구 앞 전달',
      );
      await fixture.accept(requestId);
      acceptedEvent = fixture.workspace
          .records('events')
          .where(
            (event) =>
                event.s('requestId') == requestId &&
                event.s('title').startsWith('요청을 수락했어요'),
          )
          .single;
      await patchRequestRecord(
        fixture,
        requestId,
        (current) => {
          ...current,
          'updatedAt': futureUpdatedAt,
          'version': numberOf(current, 'version') + 1,
        },
      );
      await fixture.session.signIn(fixture.uncle);
    });

    await pumpDetail(tester, fixture, requestId);

    expect(find.text('소매 매장님의 사입'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('도매처 정보')).dy,
      lessThan(tester.getTopLeft(find.text('소매업자 정보')).dy),
    );
    expect(
      tester.getTopLeft(find.text('소매업자 정보')).dy,
      lessThan(tester.getTopLeft(find.text('요청 관리')).dy),
    );
    expect(find.text('수락 시각'), findsOneWidget);
    expect(
      find.text(displayTime(acceptedEvent.s('createdAt'))),
      findsOneWidget,
    );
    expect(find.text(displayTime(futureUpdatedAt)), findsNothing);
    expect(find.text('채팅 열기'), findsOneWidget);
    expect(find.text('상품수량배송지 변경 협의'), findsOneWidget);
    expect(find.text('취소 협의'), findsOneWidget);
    expect(find.text('관련 채팅 열기'), findsNothing);
    expect(find.text('확보 수량 정정'), findsNothing);
    expect(find.text('상품 전달하기'), findsNothing);
    expect(find.text('현장 지급 기록'), findsNothing);
    expect(find.text('팀 업무 보기'), findsNothing);
    expect(find.text('전달·수령 내역'), findsNothing);
    expect(find.text('처리 이력'), findsNothing);

    await tapButton(tester, '사입 완료');
    expect(find.text('사입을 모두 마치셨나요?'), findsOneWidget);
  });

  testWidgets('삼촌은 본인 확인 뒤 청구서를 준비하고 양측 확인 뒤 바로 발행할 수 있다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await createWholesalerRequest(
        fixture,
        wholesalers: [
          {
            'wholesaler': '동대문 1',
            'location': 'A동 1층',
            'paymentMode': 'advance',
          },
        ],
      );
      await fixture.accept(requestId);
      await fixture.workspace.workflow('wf.billing.completeOrderPurchase', {
        'requestId': requestId,
        'version': fixture.workspace.request(requestId)!.version,
      }, newId());
    });

    await pumpDetail(tester, fixture, requestId);

    expect(find.text('사입 완료'), findsNothing);
    expect(find.byType(OrderInvoicePage), findsOneWidget);
    expect(find.textContaining('소매업자의 수령 완료를 기다려요.'), findsOneWidget);
    expect(find.widgetWithText(Field, '동대문 1 상품값'), findsOneWidget);
    expect(find.text('요청 관리'), findsNothing);
    expect(find.text('청구서 발행'), findsNothing);

    await tester.runAsync(() async {
      await fixture.session.signIn(fixture.retailer);
      await fixture.workspace.workflow('wf.billing.completeOrderReceipt', {
        'requestId': requestId,
        'version': fixture.workspace.request(requestId)!.version,
      }, newId());
      await fixture.session.signIn(fixture.uncle);
    });
    await settle(tester);

    expect(find.textContaining('소매업자의 수령 완료를 기다려요.'), findsNothing);
    expect(find.text('청구서 작성'), findsWidgets);
    expect(find.text('청구서 확인'), findsOneWidget);
    expect(find.text('입금·정산'), findsNothing);
  });

  testWidgets('소매업자는 본인 수령 확인 뒤 청구서를 기다린다', (tester) async {
    final fixture = Fixture();
    late String requestId;
    await tester.runAsync(() async {
      await fixture.start();
      requestId = await createWholesalerRequest(
        fixture,
        wholesalers: [
          {
            'wholesaler': '동대문 1',
            'location': 'A동 1층',
            'paymentMode': 'advance',
          },
        ],
      );
      await fixture.accept(requestId);
      await fixture.session.signIn(fixture.retailer);
      await fixture.workspace.workflow('wf.billing.completeOrderReceipt', {
        'requestId': requestId,
        'version': fixture.workspace.request(requestId)!.version,
      }, newId());
    });

    await pumpDetail(tester, fixture, requestId);

    expect(find.text('수령 완료'), findsNothing);
    expect(find.text('청구서 대기'), findsOneWidget);
    expect(find.text('수령 확인이 완료됐어요. 사입삼촌의 청구서를 기다려 주세요.'), findsOneWidget);
    expect(find.text('청구서 확인·입금하기'), findsNothing);
  });
}
