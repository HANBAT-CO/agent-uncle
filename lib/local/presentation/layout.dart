import 'package:flutter_svg/flutter_svg.dart';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';
import '../../core/theme/app_theme.dart';

enum FigmaSurfaceStyle { solid, glass }

/// One continuous page canvas, including the header and system safe area.
class HomeBackdrop extends StatelessWidget {
  const HomeBackdrop({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: TdsTheme.of(context).color('background'), child: child);
}

/// 목록 카드와 입력·가입 카드가 너비와 내부 위젯을 공유한다.
class FigmaSurface extends StatelessWidget {
  const FigmaSurface({
    required this.children,
    this.margin = 20,
    this.radius = 12,
    this.tinted = false,
    this.style = FigmaSurfaceStyle.solid,
    this.grouped = false,
    this.padding = const EdgeInsets.symmetric(vertical: 12),
    super.key,
  });
  final List<Widget> children;
  final double margin, radius;
  final bool tinted;
  final FigmaSurfaceStyle style;
  final EdgeInsetsGeometry padding;

  /// Only non-overlapping surfaces in the same BackdropGroup may share input.
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(this.radius);
    final highContrast = MediaQuery.highContrastOf(context);
    final glass = style == FigmaSurfaceStyle.glass && !highContrast;
    final theme = TdsTheme.of(context);
    Widget surface = Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    if (glass) {
      // These two simple borders paint highlights without another compositing
      // layer. Decorations never tint, blur or change the size of the contents.
      surface = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border(
            bottom: BorderSide(
              color: AppColors.charcoal.withValues(alpha: .15),
            ),
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: const Border(
              top: BorderSide(color: Color(0xF2FFFFFF)),
              left: BorderSide(color: Color(0xF2FFFFFF)),
              right: BorderSide(color: Color(0xF2FFFFFF)),
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFFFFFFFF).withValues(alpha: .55),
                AppColors.surface.withValues(alpha: .32),
              ],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.topLeft,
                radius: 1.2,
                colors: [
                  const Color(0xFFFFFFFF).withValues(alpha: .24),
                  const Color(0x00FFFFFF),
                ],
              ),
            ),
            child: surface,
          ),
        ),
      );
      final blur = ImageFilter.blur(sigmaX: 16, sigmaY: 16);
      surface = grouped
          ? BackdropFilter.grouped(filter: blur, child: surface)
          : BackdropFilter(filter: blur, child: surface);
    } else {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          color: theme.color(tinted ? 'white' : 'cardBgWhite'),
          borderRadius: radius,
          border: tinted
              ? Border.all(color: AppColors.primary, width: 2)
              : highContrast
              ? Border.all(color: AppColors.charcoal)
              : null,
        ),
        child: surface,
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: margin, vertical: 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: glass
              ? [
                  BoxShadow(
                    color: AppColors.charcoal.withValues(alpha: .08),
                    offset: const Offset(0, 8),
                    blurRadius: 24,
                  ),
                ]
              : null,
        ),
        child: ClipRRect(borderRadius: radius, child: surface),
      ),
    );
  }
}

/// Original Figma assets and unmodified TDS action icons, bundled for offline
/// use. Source URLs and hashes live in assets/icons/tds_provenance.json.
class FigmaIcon extends StatelessWidget {
  const FigmaIcon(
    this.name, {
    this.selected = false,
    this.size = 24,
    this.color,
    super.key,
  });
  final String name;
  final bool selected;
  final double size;
  final Color? color;
  static const _tdsIcons = {
    'link',
    'pencil',
    'pin',
    'document',
    'refresh',
    'plus',
    'truck',
    'phone',
    'x_circle',
  };
  @override
  Widget build(BuildContext context) {
    final color =
        this.color ??
        TdsTheme.of(context).color(selected ? 'blue600' : 'grey600');
    if (const {
      'bell',
      'alert',
      'arrow',
      'send',
      'camera',
      'search',
      'close',
      'favorite',
      'unfavorite',
      'copy',
      'upload',
    }.contains(name)) {
      return SvgPicture.asset(
        'assets/icons/review_$name.svg',
        width: size,
        height: size,
        fit: BoxFit.contain,
        colorFilter: this.color == null
            ? null
            : ColorFilter.mode(color, BlendMode.srcIn),
        excludeFromSemantics: true,
      );
    }
    if (name == 'chat' || name == 'person') {
      return TdsAssetFrame(
        shape: TdsAssetFrameShape(width: size, height: size, transparent: true),
        content: Icon(
          switch (name) {
            'chat' => Icons.chat_bubble_outline,
            _ => Icons.person_outline,
          },
          size: size,
          color: color,
        ),
      );
    }
    return TdsIconButtonImage(
      src:
          'assets/icons/${_tdsIcons.contains(name) ? 'tds' : 'figma'}_$name.svg',
      color: color,
      size: size,
    );
  }
}

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {this.eyebrow, this.description, super.key});
  final String title;
  final String? eyebrow, description;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (eyebrow != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: TdsText(
            eyebrow!,
            typography: TdsTypography.t7,
            color: TdsTheme.of(context).color('blue600'),
            fontWeight: TdsFontWeight.semibold,
          ),
        ),
      Padding(
        padding: EdgeInsets.fromLTRB(20, eyebrow == null ? 14 : 10, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontFamily: 'Paperlogy',
                fontSize: 24,
                height: 1.24,
                fontWeight: FontWeight.w700,
                color: Color(0xff101010),
              ),
            ),
            if (description != null) ...[
              const SizedBox(height: 8),
              Text(
                description!,
                style: const TextStyle(
                  fontFamily: 'Paperlogy',
                  fontSize: 16,
                  height: 1.36,
                  color: Color(0xff575757),
                ),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}

class QuantityRow extends StatelessWidget {
  const QuantityRow(this.label, this.value, {this.leftRatio = 58, super.key});
  final String label, value;
  final double leftRatio;
  @override
  Widget build(BuildContext context) => TdsTableRow(
    left: Text(label),
    right: Text(value),
    align: TdsTableRowAlign.spaceBetween,
    leftRatio: leftRatio,
    rightFontWeight: TdsFontWeight.semibold,
  );
}
