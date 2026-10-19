import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_uncle/core/media/native_media_picker.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/chat_message_actions.dart';
import 'package:agent_uncle/local/presentation/social.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'app_flow_test.dart' show drainClose, settle, tapButton;
import 'brand_surfaces_test.dart' show branded;
import 'workspace_test.dart' show Fixture;

class RecordingAttachments implements AttachmentRepository {
  RecordingAttachments(this.delegate);

  final AttachmentRepository delegate;
  final saved = <({String name, Uint8List bytes, String mime})>[];
  void Function()? onSaveComplete;

  @override
  Future<Uint8List> bytes(String id) => delegate.bytes(id);

  @override
  Future<String?> pick({required bool document}) =>
      delegate.pick(document: document);

  @override
  Future<String> save(String name, Uint8List bytes, String mime) async {
    saved.add((name: name, bytes: bytes, mime: mime));
    final id = await delegate.save(name, bytes, mime);
    onSaveComplete?.call();
    return id;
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
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<
    ({Fixture fixture, AppServices services, RecordingAttachments attachments})
  >
  boot(WidgetTester tester) async {
    final fixture = Fixture();
    await tester.runAsync(fixture.start);
    final attachments = RecordingAttachments(fixture.attachments);
    final services = AppServices(
      session: fixture.session,
      workspace: fixture.workspace,
      attachments: attachments,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      services.dispose();
      await drainClose(tester, fixture.store.close());
    });
    return (fixture: fixture, services: services, attachments: attachments);
  }

  Finder messageField() => find.byWidgetPredicate(
    (widget) => widget is TdsTextField && widget.semanticLabel == '메시지',
  );

  for (final role in AppRole.values) {
    for (final mine in [true, false]) {
      testWidgets(
        '${role.name} ${mine ? '보낸' : '받은'} 사진을 크게 열어 확대·이동하고 대화로 돌아온다',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(375, 812);
          addTearDown(tester.view.reset);
          final setup = await boot(tester);
          final actor = role == AppRole.retailer
              ? setup.fixture.retailer
              : setup.fixture.uncle;
          final peer = role == AppRole.retailer
              ? setup.fixture.uncle
              : setup.fixture.retailer;
          final bytes = base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGP4DwQACfsD/fteaysAAAAASUVORK5CYII=',
          );
          await tester.runAsync(() async {
            await setup.fixture.session.signIn(mine ? actor : peer);
            final attachment = await setup.fixture.attachments.save(
              'photo.png',
              bytes,
              'image/png',
            );
            await setup.fixture.workspace.sendMessage(
              mine ? peer : actor,
              newId(),
              '',
              [attachment],
            );
            await setup.fixture.session.signIn(actor);
          });
          await tester.pumpWidget(
            AppScope(services: setup.services, child: branded(ChatPage(peer))),
          );
          await settle(tester);
          await tester.enterText(messageField(), '유지할 초안');
          final photoButton = find.byWidgetPredicate(
            (w) => w is TdsTextButton && w.semanticLabel == '사진 크게 보기',
          );
          expect(photoButton, findsOneWidget);
          expect(find.byType(InteractiveViewer), findsNothing);
          if (mine) {
            await tester.longPress(photoButton);
            await settle(tester);
            expect(find.text('메시지 삭제'), findsOneWidget);
            expect(find.text('사진 보기'), findsNothing);
            await tester.tapAt(const Offset(12, 120));
            await settle(tester);
            expect(find.text('메시지 삭제'), findsNothing);
          }
          await tester.tap(photoButton);
          await settle(tester);

          expect(find.text('사진 보기'), findsOneWidget);
          final viewer = find.byType(InteractiveViewer);
          final photo = find.descendant(
            of: viewer,
            matching: find.byType(TdsAssetImage),
          );
          final image = tester.widget<TdsAssetImage>(photo);
          expect(image.bytes, orderedEquals(bytes));
          expect(image.scaleType, TdsAssetScaleType.fit);
          final initialSize =
              tester.getBottomRight(photo) - tester.getTopLeft(photo);
          final center = tester.getCenter(viewer);
          final first = await tester.startGesture(
            center - const Offset(40, 0),
            pointer: 1,
          );
          final second = await tester.startGesture(
            center + const Offset(40, 0),
            pointer: 2,
          );
          await tester.pump();
          for (final distance in [60.0, 90.0, 120.0]) {
            await first.moveTo(center - Offset(distance, 0));
            await second.moveTo(center + Offset(distance, 0));
            await tester.pump(const Duration(milliseconds: 40));
          }
          await first.up();
          await second.up();
          await settle(tester);
          final zoomedSize =
              tester.getBottomRight(photo) - tester.getTopLeft(photo);
          expect(zoomedSize.dx, greaterThan(initialSize.dx * 1.5));
          expect(zoomedSize.dy, greaterThan(initialSize.dy * 1.5));
          final beforeDrag = tester.getTopLeft(photo);
          await tester.drag(viewer, const Offset(-50, -40));
          await settle(tester);
          final afterDrag = tester.getTopLeft(photo);
          expect(afterDrag.dx, lessThan(beforeDrag.dx));
          expect(afterDrag.dy, lessThan(beforeDrag.dy));

          await tester.tap(find.byType(TdsTopNavigationBackButton));
          await settle(tester);
          expect(find.byType(InteractiveViewer), findsNothing);
          expect(photoButton, findsOneWidget);
          expect(
            tester.widget<TdsTextField>(messageField()).controller!.text,
            '유지할 초안',
          );
          expect(setup.fixture.workspace.records('messages'), hasLength(1));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('${role.name} 사진 확인을 취소하거나 뒤로 가면 업로드하지 않는다', (tester) async {
      final setup = await boot(tester);
      final uncle = role == AppRole.uncle;
      if (uncle) {
        await tester.runAsync(
          () => setup.fixture.session.signIn(setup.fixture.uncle),
        );
      }
      final picker = FakeNativeMediaPicker(
        NativeMediaSelection(
          name: 'cancel.png',
          bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
          mime: 'image/png',
        ),
      );
      await tester.pumpWidget(
        AppScope(
          services: setup.services,
          child: branded(
            ChatPage(
              uncle ? setup.fixture.retailer : setup.fixture.uncle,
              mediaPicker: picker,
            ),
          ),
        ),
      );
      await settle(tester);
      await tester.enterText(messageField(), '유지할 초안');
      expect(find.bySemanticsLabel('요청 연결'), findsNothing);
      expect(find.bySemanticsLabel('메시지 전송'), findsOneWidget);
      for (final goBack in [false, true]) {
        await tester.tap(find.bySemanticsLabel('사진 첨부'));
        await settle(tester);
        await tester.tap(find.text('갤러리에서 선택'));
        await settle(tester);
        expect(find.text('사진 확인'), findsOneWidget);
        expect(setup.attachments.saved, isEmpty);
        if (goBack) {
          await tester.tap(find.byType(TdsTopNavigationBackButton));
          await settle(tester);
        } else {
          await tapButton(tester, '취소');
        }
        expect(find.text('사진 확인'), findsNothing);
        expect(setup.attachments.saved, isEmpty);
        expect(setup.fixture.workspace.records('messages'), isEmpty);
        expect(
          tester.widget<TdsTextField>(messageField()).controller!.text,
          '유지할 초안',
        );
      }
      expect(picker.sources, [
        NativeMediaSource.gallery,
        NativeMediaSource.gallery,
      ]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('갤러리 사진은 미리보기 확인 뒤 보내고 입력 중 텍스트를 유지한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final setup = await boot(tester);
    final picker = FakeNativeMediaPicker(
      NativeMediaSelection(
        name: 'sample.png',
        bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
        mime: 'image/png',
      ),
    );

    await tester.pumpWidget(
      AppScope(
        services: setup.services,
        child: branded(ChatPage(setup.fixture.uncle, mediaPicker: picker)),
      ),
    );
    await settle(tester);

    await tester.enterText(messageField(), '입력 중인 초안');

    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is TdsIconButton && widget.semanticLabel == '사진 첨부',
      ),
    );
    await settle(tester);

    expect(find.text('사진 촬영'), findsOneWidget);
    expect(find.text('갤러리에서 선택'), findsOneWidget);

    await tester.tap(find.text('갤러리에서 선택'));
    await settle(tester);

    expect(picker.sources, [NativeMediaSource.gallery]);
    expect(setup.attachments.saved, isEmpty);
    expect(find.text('사진 확인'), findsOneWidget);
    await tapButton(tester, '사진 전송');
    expect(setup.attachments.saved.length, 1);
    expect(setup.attachments.saved.single.name, 'sample.png');
    expect(setup.attachments.saved.single.mime, 'image/png');
    final sent = setup.fixture.workspace
        .records('messages')
        .where((message) => message.list('attachments').isNotEmpty)
        .toList();
    expect(sent, hasLength(1));
    expect(sent.single.s('body'), isEmpty);
    expect(sent.single.list('attachments'), hasLength(1));
    expect(
      tester.widget<TdsTextField>(messageField()).controller!.text,
      '입력 중인 초안',
    );
    final photo = find.descendant(
      of: find.byType(ChatMessageActions),
      matching: find.byType(TdsAssetImage),
    );
    expect(photo, findsOneWidget);
    expect(tester.getSize(photo), const Size(196, 196));
    expect(
      tester.getCenter(find.byType(ChatMessageActions)).dx,
      greaterThan(390 / 2),
    );
    expect(find.text('sample.png'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('카메라 사진도 미리보기에서 확인한 뒤 전송한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final setup = await boot(tester);
    final picker = FakeNativeMediaPicker(
      NativeMediaSelection(
        name: 'camera.png',
        bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
        mime: 'image/png',
      ),
    );

    await tester.pumpWidget(
      AppScope(
        services: setup.services,
        child: branded(ChatPage(setup.fixture.uncle, mediaPicker: picker)),
      ),
    );
    await settle(tester);

    await tester.tap(find.bySemanticsLabel('사진 첨부'));
    await settle(tester);
    await tester.tap(find.text('사진 촬영'));
    await settle(tester);

    expect(picker.sources, [NativeMediaSource.camera]);
    expect(setup.attachments.saved, isEmpty);
    expect(find.text('사진 확인'), findsOneWidget);
    await tapButton(tester, '사진 전송');
    expect(
      setup.fixture.workspace
          .records('messages')
          .where((message) => message.list('attachments').isNotEmpty),
      hasLength(1),
    );
    expect(find.text('첨부 삭제'), findsNothing);
    expect(find.bySemanticsLabel('사진 추가, 1장 첨부됨'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('실패한 사진 메시지는 같은 ID로 다시 보내고 사진과 입력 중 텍스트를 보존한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final setup = await boot(tester);
    final picker = FakeNativeMediaPicker(
      NativeMediaSelection(
        name: 'retry.png',
        bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
        mime: 'image/png',
      ),
    );

    await tester.pumpWidget(
      AppScope(
        services: setup.services,
        child: branded(ChatPage(setup.fixture.uncle, mediaPicker: picker)),
      ),
    );
    await settle(tester);

    await tester.enterText(messageField(), '보내지 않은 초안');
    setup.attachments.onSaveComplete = () {
      setup.fixture.store.failNextWrite = true;
      setup.attachments.onSaveComplete = null;
    };
    await tester.tap(find.bySemanticsLabel('사진 첨부'));
    await settle(tester);
    await tester.tap(find.text('갤러리에서 선택'));
    await settle(tester);

    await tapButton(tester, '사진 전송');
    final failed = setup.fixture.workspace
        .records('messages')
        .singleWhere((message) => message.s('status') == 'failed');
    final failedId = failed.id;
    final attachmentId = failed.list('attachments').single;
    expect(failed.s('body'), isEmpty);
    expect(
      tester.widget<TdsTextField>(messageField()).controller!.text,
      '보내지 않은 초안',
    );
    expect(find.text('메시지 다시 보내기'), findsOneWidget);

    await tester.tap(find.text('메시지 다시 보내기'));
    await settle(tester);

    final retried = setup.fixture.workspace
        .records('messages')
        .where((message) => message.id == failedId)
        .toList();
    expect(retried, hasLength(1));
    expect(retried.single.s('status'), 'sent');
    expect(retried.single.list('attachments'), [attachmentId]);
    expect(retried.single.s('body'), isEmpty);
    expect(
      tester.widget<TdsTextField>(messageField()).controller!.text,
      '보내지 않은 초안',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('채팅 본문은 320px 큰 글자에서도 본문과 메타 타이포그래피를 유지한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 844);
    addTearDown(tester.view.reset);
    final setup = await boot(tester);
    const body = '긴 본문 메시지입니다. 줄바꿈이 자연스럽게 유지되어야 하고 메타 텍스트는 기존 크기를 유지해야 합니다.';
    await tester.runAsync(() async {
      await setup.fixture.workspace.sendMessage(
        setup.fixture.uncle,
        newId(),
        body,
        const [],
      );
    });

    await tester.pumpWidget(
      AppScope(
        services: setup.services,
        child: branded(ChatPage(setup.fixture.uncle), scale: 180),
      ),
    );
    await settle(tester);

    final messageText = tester.widget<TdsText>(
      find.byWidgetPredicate(
        (widget) => widget is TdsText && widget.data == body,
      ),
    );
    final metaText = tester.widget<TdsText>(
      find.byWidgetPredicate(
        (widget) =>
            widget is TdsText &&
            (widget.data.contains('읽음') || widget.data.contains('안 읽음')),
      ),
    );

    expect(messageText.typography, TdsTypography.t5);
    expect(metaText.typography, TdsTypography.t7);
    expect(find.text(body), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
