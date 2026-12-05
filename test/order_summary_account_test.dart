import 'dart:async';

import 'package:agent_uncle/core/legal/legal_documents.dart';
import 'package:agent_uncle/features/auth/data/summary_account.dart';
import 'package:agent_uncle/features/order_summary/account_settings.dart';
import 'package:agent_uncle/features/order_summary/summary_app.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/features/order_summary/summary_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAccount implements SummaryAccount {
  bool active = true, failDelete = false;
  int deletions = 0;
  String name = '합성 사용자';
  @override
  Future<bool> isActive() async => active;
  @override
  Future<AccountProfile> profile() async => (
    displayName: name,
    email: 'synthetic@example.invalid',
    providers: ['google', 'kakao'],
  );
  @override
  Future<void> saveDisplayName(String name) async {
    this.name = name;
  }

  @override
  Future<void> deleteAccount() async {
    deletions++;
    if (failDelete) {
      active = false;
      throw StateError('synthetic interruption');
    }
  }
}

class NoAnalysis implements SummaryTransport {
  @override
  void cancel() {}
  @override
  Future<Object?> extract(List<OrderFile> files) async =>
      throw StateError('unexpected');
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('설정은 계정 프로필·법적 문서와 로그아웃만 제공하며 다시 로그인할 수 있다', (t) async {
    final fake = FakeAccount();
    var signedIn = true, google = 0, kakao = 0;
    final legal = <String>[];
    const channel = MethodChannel('agent_uncle/legal_documents');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      legal.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await t.pumpWidget(
      StatefulBuilder(
        builder: (_, refresh) {
          if (!signedIn) {
            return MaterialApp(
              home: Scaffold(
                body: SummarySignIn(
                  google: () async {
                    google++;
                    refresh(() => signedIn = true);
                    return true;
                  },
                  kakao: () async {
                    kakao++;
                    return false;
                  },
                ),
              ),
            );
          }
          Future<void> logout() async => refresh(() => signedIn = false);
          return AccountAccess(
            account: fake,
            signOut: logout,
            child: OrderSummaryApp(
              transport: NoAnalysis(),
              account: fake,
              signOut: logout,
            ),
          );
        },
      ),
    );
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }

    await t.pumpAndSettle();
    await tap('취소');
    await t.tap(find.byTooltip('계정'));
    await t.pumpAndSettle();
    await tap('내 설정');
    for (final hidden in [
      '채팅',
      '결제 관리',
      '팀 관리',
      '청구서 발행',
      '사입 진행 확인',
      '정산',
      '전달',
    ]) {
      expect(find.text(hidden), findsNothing);
    }
    await tap('계정 및 프로필');
    expect(find.text('Google · 카카오'), findsOneWidget);
    expect(find.text('synthetic@example.invalid'), findsOneWidget);
    await tap('앱 표시 이름');
    await t.enterText(find.byType(TextFormField), '변경 합성');
    await tap('저장');
    expect(find.text('변경 합성'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    for (final doc in LegalDocument.values) {
      await tap(doc.title);
    }
    expect(legal, LegalDocument.values.map((doc) => doc.url));
    final nav = Navigator.of(t.element(find.text('회원 탈퇴')));
    for (final route in [
      '/chat/room',
      '/requests',
      '/payments',
      '/team',
      '/deliveries',
      '/billing',
      '/notifications',
    ]) {
      unawaited(nav.pushNamed(route));
      await t.pumpAndSettle();
      expect(find.text('주문서 요약으로 돌아가기'), findsOneWidget);
      nav.pop();
      await t.pumpAndSettle();
    }
    await tap('로그아웃');
    await tap('카카오로 로그인');
    expect(kakao, 1);
    expect(find.text('로그인 창을 열 수 없어요.'), findsOneWidget);
    await tap('Google로 로그인');
    expect(google, 1);
    expect(find.text('사입 주문서 가져오기'), findsWidgets);
  });

  testWidgets('탈퇴 확인 전 취소는 요청하지 않고 부분 실패 및 재시작은 재시도 화면에 머문다', (t) async {
    final fake = FakeAccount()..failDelete = true;
    Widget shell() => AccountAccess(
      account: fake,
      signOut: () async {},
      child: MaterialApp(
        home: AccountSettingsPage(account: fake, signOut: () async {}),
      ),
    );
    await t.pumpWidget(shell());
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }

    await tap('회원 탈퇴');
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '회원 탈퇴하기'))
          .onPressed,
      isNull,
    );
    await tap('삭제 범위와 복구 불가 안내를 확인했어요.');
    await tap('회원 탈퇴하기');
    await tap('돌아가기');
    expect(fake.deletions, 0);
    await tap('회원 탈퇴하기');
    await tap('탈퇴 확인');
    expect(fake.deletions, 1);
    expect(find.text('탈퇴 다시 시도'), findsOneWidget);
    expect(find.text('내 설정'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(shell());
    await t.pumpAndSettle();
    expect(find.text('탈퇴 다시 시도'), findsOneWidget);
    await tap('탈퇴 다시 시도');
    await tap('돌아가기');
    expect(fake.deletions, 1);
  });

  testWidgets('시작 시 기존 업무 딥링크를 열어도 요약만 나타난다', (t) async {
    t.binding.platformDispatcher.defaultRouteNameTestValue = '/team/123/chat';
    addTearDown(t.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    await t.pumpWidget(OrderSummaryApp(transport: NoAnalysis()));
    await t.pumpAndSettle();
    expect(find.text('사입 주문서 가져오기'), findsWidgets);
    expect(find.text('채팅'), findsNothing);
  });
}
