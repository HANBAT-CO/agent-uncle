import 'package:agent_uncle/core/theme/app_theme.dart';
import 'package:agent_uncle/local/presentation/billing.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/order_history.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

Widget _app(Widget child) => WidgetsApp(
  color: AppColors.background,
  builder: (context, navigator) =>
      TdsMobileProvider(theme: const AppThemeData(), child: navigator!),
  home: Center(child: child),
  pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
    settings: settings,
    pageBuilder: (context, a, b) => builder(context),
  ),
);

Color? _ink(WidgetTester tester, Finder control) => tester
    .widget<RichText>(
      find.descendant(of: control, matching: find.byType(RichText)),
    )
    .text
    .style
    ?.color;

bool _hasGreenSurface(WidgetTester tester, Finder control) {
  final boxes = find.descendant(
    of: control,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is ColoredBox && widget.color == AppColors.primary ||
          widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color == AppColors.primary,
    ),
  );
  return boxes.evaluate().isNotEmpty;
}

void main() {
  testWidgets('버튼의 눌림색은 해제·취소 후 복원되고 클릭은 한 번만 실행된다', (tester) async {
    var taps = 0;
    for (final textButton in [false, true]) {
      await tester.pumpWidget(
        _app(
          textButton
              ? TdsTextButton(
                  size: TdsTextButtonSize.medium,
                  onPressed: () => taps++,
                  child: const Text('확인'),
                )
              : TdsButton(
                  variant: TdsButtonVariant.weak,
                  onPressed: () => taps++,
                  child: const Text('확인'),
                ),
        ),
      );
      final control = find.byType(textButton ? TdsTextButton : TdsButton);
      final normalInk = _ink(tester, control);
      var gesture = await tester.startGesture(tester.getCenter(control));
      await tester.pumpAndSettle();
      expect(_ink(tester, control), TdsPalette.white);
      expect(_hasGreenSurface(tester, control), isTrue);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(_ink(tester, control), normalInk);
      expect(_hasGreenSurface(tester, control), isFalse);
      final before = taps;
      gesture = await tester.startGesture(tester.getCenter(control));
      await tester.pumpAndSettle();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, before + 1);
      expect(_ink(tester, control), normalInk);
    }
    expect(taps, 2);
  });

  testWidgets('선택칩은 선택 후 초록 배경·흰 글자를 유지하고 다시 누르면 해제된다', (tester) async {
    var selected = false;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => TdsChip(
            children: [
              TdsChipItem(
                text: '동대문',
                selected: selected,
                onPressed: () => setState(() => selected = !selected),
              ),
            ],
          ),
        ),
      ),
    );
    final control = find.byType(TdsChipItem);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(selected, isTrue);
    expect(_ink(tester, control), TdsPalette.white);
    expect(_hasGreenSurface(tester, control), isTrue);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(selected, isFalse);
    expect(_hasGreenSurface(tester, control), isFalse);
  });

  test('선택·눌림 상태의 글자 대비는 4.5:1 이상이다', () {
    const theme = AppThemeData();
    for (final pair in [
      (theme.pressedButtonForeground, theme.pressedButtonBackground),
      (theme.selectedChipForeground, theme.selectedChipBackground),
    ]) {
      final contrast =
          (pair.$1.computeLuminance() + .05) /
          (pair.$2.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
  });

  test('작은 상태 배지는 실제 앱 배경 위에서도 4.5:1 이상 대비를 유지한다', () {
    const theme = AppThemeData();
    for (final name in ['Blue', 'Green', 'Teal', 'Red', 'Yellow', 'Elephant']) {
      for (final surface in [AppColors.background, AppColors.surface]) {
        final background = Color.alphaBlend(
          theme.color('t${name}BadgeBackground'),
          surface,
        );
        final ink = theme.color('t${name}BadgeColor').computeLuminance();
        final fill = background.computeLuminance();
        final contrast = (fill + .05) / (ink + .05);
        expect(contrast, greaterThanOrEqualTo(4.5), reason: name);
      }
    }
  });

  testWidgets('청구·업무 필터의 작은 숫자도 눌림 글자색을 따른다', (tester) async {
    for (final billing in [true, false]) {
      await tester.pumpWidget(
        _app(
          billing
              ? BillingHistoryFilters(
                  items: const [(label: '송금 전 청구서', count: 12)],
                  selectedIndex: 0,
                  onChanged: (_) {},
                )
              : OrderHistoryFilters(
                  items: const [(label: '전체 내역', count: 12)],
                  selectedIndex: 0,
                  onChanged: (_) {},
                ),
        ),
      );
      final control = find.byType(TdsChipItem);
      final gesture = await tester.startGesture(tester.getCenter(control));
      await tester.pumpAndSettle();
      final text = tester.widgetList<RichText>(
        find.descendant(of: control, matching: find.byType(RichText)),
      );
      expect(text.length, 2);
      expect(
        text.map((t) => t.text.style!.color),
        everyElement(TdsPalette.white),
      );
      expect(_hasGreenSurface(tester, control), isTrue);
      await gesture.cancel();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('아이콘이 있는 보조 버튼은 눌림 중 아이콘도 흰색이다', (tester) async {
    await tester.pumpWidget(
      _app(ActionButton('새 사입 요청', weak: true, icon: 'plus', onPressed: () {})),
    );
    final control = find.byType(TdsButton);
    final normal = tester.widget<FigmaIcon>(find.byType(FigmaIcon)).color;
    final gesture = await tester.startGesture(tester.getCenter(control));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FigmaIcon>(find.byType(FigmaIcon)).color,
      TdsPalette.white,
    );
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.widget<FigmaIcon>(find.byType(FigmaIcon)).color, normal);
  });

  testWidgets('위험 버튼과 비활성 버튼은 초록색 눌림 상태로 바뀌지 않는다', (tester) async {
    var taps = 0;
    for (final danger in [false, true]) {
      await tester.pumpWidget(
        _app(
          TdsButton(
            disabled: !danger,
            color: danger ? TdsButtonColor.danger : TdsButtonColor.dark,
            onPressed: () => taps++,
            child: const Text('삭제'),
          ),
        ),
      );
      final control = find.byType(TdsButton);
      final normalInk = _ink(tester, control);
      final gesture = await tester.startGesture(tester.getCenter(control));
      await tester.pumpAndSettle();
      expect(_ink(tester, control), normalInk);
      expect(_hasGreenSurface(tester, control), isFalse);
      await gesture.cancel();
      await tester.pumpAndSettle();
    }
    expect(taps, 0);
  });
}
