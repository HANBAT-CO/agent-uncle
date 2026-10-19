import 'package:agent_uncle/local/domain/order_payment.dart';
import 'package:agent_uncle/local/presentation/bank_account.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'brand_surfaces_test.dart' show branded;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('Paperlogy')
      ..addFont(rootBundle.load('assets/fonts/Paperlogy-6SemiBold.ttf'));
    await font.load();
  });

  Widget page({double scale = 100}) => branded(
    const PageFrame(
      title: '입금·정산',
      children: [
        FigmaSurface(children: [PlatformBankAccount()]),
      ],
    ),
    scale: scale,
  );

  for (final width in [320.0, 390.0, 430.0]) {
    for (final scale in [100.0, 180.0]) {
      testWidgets('계좌번호 전체가 한 줄로 표시된다: $width px, 글자 $scale%', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 844);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(page(scale: scale));
        await tester.pumpAndSettle();

        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(platformBankAccount),
            matching: find.byType(RichText),
          ),
        );
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: platformBankAccount.length,
          ),
        );
        expect(boxes, isNotEmpty);
        expect(boxes.map((box) => box.top).toSet(), hasLength(1));
        for (final box in boxes) {
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(paragraph.size.width));
        }
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final fails in [false, true]) {
    testWidgets(fails ? '계좌번호 복사 실패를 안내한다' : '계좌번호를 숫자만 복사하고 완료를 안내한다', (
      tester,
    ) async {
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            if (fails) throw PlatformException(code: 'clipboard_unavailable');
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });
      await tester.pumpWidget(page());
      await tester.tap(find.text('복사'));
      await tester.pumpAndSettle();
      expect(clipboard, fails ? isNull : '1002364917884');
      expect(
        find.text(fails ? '복사하지 못했어요. 다시 시도해 주세요.' : '계좌번호를 복사했어요.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  }
}
