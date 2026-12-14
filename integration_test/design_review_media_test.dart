import 'dart:async';

import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/core/media/native_media_picker.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/requests.dart';
import 'package:agent_uncle/local/presentation/role_onboarding.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../test/local/workspace_test.dart' show Fixture;
import 'all_pages_capture.dart';

class RecordingAttachments implements AttachmentRepository {
  RecordingAttachments(this.delegate);

  final AttachmentRepository delegate;
  final saved = <({String name, Uint8List bytes, String mime})>[];

  @override
  Future<Uint8List> bytes(String id) => delegate.bytes(id);

  @override
  Future<String?> pick({required bool document}) =>
      delegate.pick(document: document);

  @override
  Future<String> save(String name, Uint8List bytes, String mime) async {
    saved.add((name: name, bytes: bytes, mime: mime));
    return delegate.save(name, bytes, mime);
  }
}

class FakeNativeMediaPicker implements NativeMediaPicker {
  FakeNativeMediaPicker(this.selection);

  final NativeMediaSelection? selection;
  final sources = <NativeMediaSource>[];

  @override
  Future<NativeMediaSelection?> pickImage({
    required NativeMediaSource source,
  }) async {
    sources.add(source);
    return selection;
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final platform = defaultTargetPlatform == TargetPlatform.iOS
      ? 'ios'
      : 'android';
  late ValueNotifier<bool> converted;

  setUp(() {
    converted = ValueNotifier<bool>(false);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (platform == 'android' && !converted.value) {
      await binding.convertFlutterSurfaceToImage();
      converted.value = true;
      await settle(tester);
    }
    expect(tester.takeException(), isNull, reason: name);
    await captureAllPageContent(
      tester,
      binding,
      'design-$platform-media-$name',
    );
  }

  Future<void> openFromHome(WidgetTester tester, Widget page) async {
    unawaited(openPage(tester.element(find.byType(HomeTabPage).first), page));
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    final button = find.byType(TdsTopNavigationBackButton).hitTestable();
    if (button.evaluate().isNotEmpty) {
      await tester.tap(button.first);
    } else {
      await tester.binding.handlePopRoute();
    }
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, String label) async {
    final button = find
        .ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate(
            (w) => w is TdsButton || w is TdsTextButton,
          ),
        )
        .last;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  Future<
    ({Fixture fixture, AppServices services, RecordingAttachments attachments})
  >
  bootFixture(
    WidgetTester tester, {
    required AppRole role,
    Future<void> Function(Fixture fixture)? prepare,
  }) async {
    final fixture = Fixture();
    await tester.runAsync(() async {
      await fixture.start();
      await fixture.session.finishOnboarding();
      await fixture.session.signIn(
        role == AppRole.retailer ? fixture.retailer : fixture.uncle,
      );
      if (prepare != null) await prepare(fixture);
    });
    final attachments = RecordingAttachments(fixture.attachments);
    final services = AppServices(
      session: fixture.session,
      workspace: fixture.workspace,
      attachments: attachments,
    );
    await tester.pumpWidget(AgentUncleApp(services: services));
    await settle(tester);
    return (fixture: fixture, services: services, attachments: attachments);
  }

  Future<void> disposeFixture(
    WidgetTester tester,
    Fixture fixture,
    AppServices services,
  ) async {
    await tester.pumpWidget(const SizedBox());
    services.dispose();
    await fixture.store.close();
  }

  Finder messageField() => find.byWidgetPredicate(
    (widget) => widget is TdsTextField && widget.semanticLabel == '메시지',
  );

  Future<void> captureRoleOnboarding(WidgetTester tester, AppRole role) async {
    final setup = await bootFixture(tester, role: role);
    try {
      await openFromHome(tester, RoleOnboardingPage(role: role));
      await capture(tester, 'role-onboarding-${role.name}-step-1');

      await tapButton(tester, '다음');
      await capture(tester, 'role-onboarding-${role.name}-step-2');

      await tapButton(tester, '다음');
      await capture(tester, 'role-onboarding-${role.name}-step-3');
    } finally {
      await disposeFixture(tester, setup.fixture, setup.services);
    }
  }

  testWidgets('역할별 시작 안내 3단계를 캡처한다', (tester) async {
    await captureRoleOnboarding(tester, AppRole.retailer);
    await captureRoleOnboarding(tester, AppRole.uncle);
  });

  testWidgets('채팅 사진 첨부 소스·미리보기·viewer를 캡처한다', (tester) async {
    final imageBytes = (await rootBundle.load(
      'assets/logos/samchun_app_icon.png',
    )).buffer.asUint8List();
    final setup = await bootFixture(tester, role: AppRole.retailer);
    final picker = FakeNativeMediaPicker(
      NativeMediaSelection(
        name: 'samchun_app_icon.png',
        bytes: imageBytes,
        mime: 'image/png',
      ),
    );
    try {
      await openFromHome(
        tester,
        ChatPage(setup.fixture.uncle, mediaPicker: picker),
      );
      await tester.enterText(messageField(), '유지할 초안');

      await tester.tap(find.bySemanticsLabel('사진 첨부'));
      await settle(tester);
      await capture(tester, 'chat-photo-source-sheet');

      await tester.tap(find.text('갤러리에서 선택'));
      await settle(tester);
      expect(picker.sources, [NativeMediaSource.gallery]);
      expect(setup.attachments.saved, isEmpty);
      await capture(tester, 'chat-photo-preview');

      await tapButton(tester, '취소');
      expect(find.text('사진 확인'), findsNothing);
      expect(setup.attachments.saved, isEmpty);
      expect(
        tester.widget<TdsTextField>(messageField()).controller!.text,
        '유지할 초안',
      );
      expect(
        setup.fixture.workspace
            .records('messages')
            .where((message) => message.list('attachments').isNotEmpty),
        isEmpty,
      );

      await tester.runAsync(() async {
        await setup.fixture.session.signIn(setup.fixture.uncle);
        final attachmentId = await setup.fixture.attachments.save(
          'samchun_app_icon.png',
          imageBytes,
          'image/png',
        );
        await setup.fixture.workspace.sendMessage(
          setup.fixture.retailer,
          newId(),
          '',
          [attachmentId],
        );
        await setup.fixture.session.signIn(setup.fixture.retailer);
      });
      await settle(tester);

      final photoButton = find.byWidgetPredicate(
        (widget) =>
            widget is TdsTextButton && widget.semanticLabel == '사진 크게 보기',
      );
      expect(photoButton, findsOneWidget);
      await tester.tap(photoButton);
      await settle(tester);
      await capture(tester, 'chat-photo-viewer');
      await back(tester);
    } finally {
      await disposeFixture(tester, setup.fixture, setup.services);
    }
  });

  testWidgets('재확인일 선택과 처리 이력 페이지를 캡처한다', (tester) async {
    late String dateRequestId;
    late Record historyEvent;
    final setup = await bootFixture(
      tester,
      role: AppRole.uncle,
      prepare: (fixture) async {
        dateRequestId = await fixture.request();
        await fixture.accept(dateRequestId);

        final historyRequestId = await fixture.request();
        await fixture.accept(historyRequestId);
        await fixture.result(historyRequestId, 2, 1);
        final events =
            fixture.workspace
                .records('events')
                .where((event) => event.s('requestId') == historyRequestId)
                .toList()
              ..sort((a, b) => a.s('createdAt').compareTo(b.s('createdAt')));
        historyEvent = events.last;
      },
    );
    try {
      await openFromHome(tester, RequestActionPage(dateRequestId, 'result'));
      await tester.ensureVisible(find.text('재확인일').first);
      await tester.tap(find.text('재확인일').first);
      await settle(tester);
      await capture(tester, 'request-recheck-date');
      await back(tester);
      await back(tester);

      await openFromHome(tester, EventPage(historyEvent));
      await capture(tester, 'request-event-history');
    } finally {
      await disposeFixture(tester, setup.fixture, setup.services);
    }
  });
}
