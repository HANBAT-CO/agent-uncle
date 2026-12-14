import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';
import '../../core/theme/app_theme.dart';
import 'common.dart';

typedef CountEntry = ({String label, int count, VoidCallback open, Key? key});

/// 탭 전환과 각 상태별 필터는 원래 대시보드의 콜백을 유지한다.
class DashboardCounts extends StatelessWidget {
  const DashboardCounts({
    super.key,
    required this.title,
    required this.entries,
    required this.recheck,
    required this.openAll,
  });
  final String title;
  final List<CountEntry> entries;
  final CountEntry recheck;
  final VoidCallback openAll;
  static const panel = BoxDecoration(
    color: Color(0xffffffff),
    borderRadius: BorderRadius.all(Radius.circular(12)),
  );
  Widget count(CountEntry e, {bool warning = false}) => TdsText(
    e.count.toString(),
    textAlign: TextAlign.right,
    typography: TdsTypography.t2,
    fontWeight: TdsFontWeight.bold,
    color: warning ? const Color(0xffb12c2c) : AppColors.charcoal,
  );
  Widget label(CountEntry e, {bool warning = false}) => Builder(
    builder: (context) => TdsTheme(
      data: _MetricLabelTheme(
        platform: TdsTheme.of(context).platform,
        warning: warning,
      ),
      child: TdsChip(
        kind: TdsChipKind.action,
        margin: TdsChipMargin.none,
        children: [TdsChipItem(text: e.label, inert: true)],
      ),
    ),
  );
  Widget tile(CountEntry e, double width) => SizedBox(
    width: width,
    child: TdsListRow(
      key: e.key,
      semanticLabel: e.label,
      onPressed: e.open,
      horizontalPadding: TdsListHorizontalPadding.small,
      verticalPadding: TdsListRowVerticalPadding.small,
      contents: SizedBox(
        height: 80,
        child: OverflowBox(
          minWidth: width - 3,
          maxWidth: width - 3,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: FittedBox(fit: BoxFit.scaleDown, child: label(e)),
              ),
              const SizedBox(height: 6),
              Flexible(
                child: FittedBox(fit: BoxFit.scaleDown, child: count(e)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TdsTextButton(
          size: TdsTextButtonSize.small,
          onPressed: openAll,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 15),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontFamily: 'Paperlogy',
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppColors.charcoal,
                    ),
                  ),
                ),
                const FigmaIcon('arrow', size: 20),
              ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: panel,
          child: LayoutBuilder(
            builder: (context, c) {
              final columns =
                  c.maxWidth < 272 ||
                      MediaQuery.textScalerOf(context).scale(16) > 21
                  ? 2
                  : 4;
              final w = (c.maxWidth - (columns - 1)) / columns;
              return Column(
                children: [
                  for (int i = 0; i < entries.length; i += columns)
                    Row(
                      children: [
                        for (
                          int j = i;
                          j < i + columns && j < entries.length;
                          j++
                        ) ...[
                          if (j > i)
                            const SizedBox(
                              height: 80,
                              width: 1,
                              child: ColoredBox(color: Color(0xffdcd6d6)),
                            ),
                          tile(entries[j], w),
                        ],
                      ],
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        DecoratedBox(
          decoration: panel,
          child: TdsListRow(
            key: recheck.key,
            semanticLabel: recheck.label,
            onPressed: recheck.open,
            verticalPadding: TdsListRowVerticalPadding.small,
            horizontalPadding: TdsListHorizontalPadding.small,
            left: const FigmaIcon('alert', size: 20),
            contents: Align(
              alignment: Alignment.centerLeft,
              child: label(recheck, warning: true),
            ),
            right: count(recheck, warning: true),
          ),
        ),
        const SizedBox(height: 16),
        const TdsBorder(),
        const SizedBox(height: 10),
      ],
    ),
  );
}

class _MetricLabelTheme extends AppThemeData {
  const _MetricLabelTheme({required super.platform, required this.warning});
  final bool warning;
  @override
  Color color(String name) => switch (name) {
    'greyOpacity100' || 'greyOpacity50' => const Color(0x00000000),
    'greyOpacity700' =>
      warning ? const Color(0xffb12c2c) : const Color(0xff575757),
    _ => super.color(name),
  };
}
