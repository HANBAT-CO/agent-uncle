import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

Widget selectionApp(Widget child) => WidgetsApp(
  color: const Color(0xffffffff),
  locale: const Locale('ko'),
  supportedLocales: const [Locale('ko')],
  builder: (context, navigator) => TdsMobileProvider(child: navigator!),
  home: Center(child: child),
  pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
    settings: settings,
    pageBuilder: (c, a, s) => builder(c),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var clipboard = '';
  setUp(() {
    clipboard = '01012345678';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          switch (call.method) {
            case 'Clipboard.hasStrings':
              return {'value': clipboard.isNotEmpty};
            case 'Clipboard.getData':
              return {'text': clipboard};
            case 'Clipboard.setData':
              clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('$platform 길게 눌러 붙여넣기와 기존 전화번호 포맷', (tester) async {
      final changes = <String>[];
      await tester.pumpWidget(
        selectionApp(
          TdsTextField(
            variant: TdsTextFieldVariant.box,
            format: TdsTextFieldFormat.phoneNumber,
            onChanged: changes.add,
          ),
        ),
      );
      await tester.longPress(find.byType(EditableText));
      await tester.pumpAndSettle();
      expect(find.text('붙여넣기'), findsOneWidget);
      await tester.tap(find.text('붙여넣기'));
      await tester.pumpAndSettle();
      final editor = tester.widget<EditableText>(find.byType(EditableText));
      expect(editor.controller.text, '010-1234-5678');
      expect(changes, ['01012345678']);
      expect(editor.controller.selection.extentOffset, 13);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant({platform}));

    testWidgets('$platform 검색창 붙여넣기가 검색 콜백으로 전달됨', (tester) async {
      clipboard = '동대문';
      final changes = <String>[];
      var taps = 0;
      await tester.pumpWidget(
        selectionApp(
          TdsSearchField(onChanged: changes.add, onTap: () => taps++),
        ),
      );
      await tester.tap(find.byType(EditableText));
      await tester.pumpAndSettle();
      expect(taps, 1);
      await tester.longPress(find.byType(EditableText));
      await tester.pumpAndSettle();
      expect(find.text('붙여넣기'), findsOneWidget);
      await tester.tap(find.text('붙여넣기'));
      await tester.pumpAndSettle();
      expect(changes, ['동대문']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant({platform}));

    testWidgets('$platform 읽기 전용·비활성 입력은 붙여넣지 못함', (tester) async {
      for (final disabled in [false, true]) {
        await tester.pumpWidget(
          selectionApp(
            TdsTextField(
              key: ValueKey(disabled),
              variant: TdsTextFieldVariant.box,
              defaultValue: '기존 값',
              readOnly: true,
              disabled: disabled,
            ),
          ),
        );
        await tester.longPress(find.byType(EditableText), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.text('붙여넣기'), findsNothing);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          '기존 값',
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant({platform}));
  }
}
