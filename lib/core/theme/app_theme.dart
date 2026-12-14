import 'package:flutter/services.dart' show SystemChrome, SystemUiOverlayStyle;
import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

/// Keeps the package's layout, colors and AIT accessibility settings intact.
/// Fonts live in the application bundle, not in the reusable TDS package.
class PaperlogyTheme extends TdsThemeData {
  const PaperlogyTheme({super.colorScheme, super.primary, super.platform});

  @override
  TextStyle textStyle({
    TdsTypography typography = TdsTypography.st10,
    TdsFontWeight fontWeight = TdsFontWeight.regular,
    Color? color,
  }) {
    final metrics = super.textStyle(
      typography: typography,
      fontWeight: fontWeight,
      color: color,
    );
    // TextStyle.copyWith retains the source package, which would resolve to
    // packages/tds_mobile_flutter/Paperlogy instead of the app's font asset.
    return TextStyle(
      fontFamily: 'Paperlogy',
      fontSize: metrics.fontSize,
      height: metrics.height,
      fontWeight: metrics.fontWeight,
      color: metrics.color,
      leadingDistribution: metrics.leadingDistribution,
    );
  }

  @override
  PaperlogyTheme copyWith({
    TdsColorPreference? colorScheme,
    Color? primary,
    TdsPlatform? platform,
  }) => PaperlogyTheme(
    colorScheme: colorScheme ?? this.colorScheme,
    primary: primary ?? this.primary,
    platform: platform ?? this.platform,
  );
}

abstract final class AppColors {
  static const primary = Color(0xFF0C483E);
  // Restore the original warm whites and charcoal; green is an accent only.
  static const background = Color(0xFFEDECE3);
  static const surface = Color(0xFFF5F4EF);
  static const charcoal = Color(0xFF101010);
  static const lime = Color(0xFFC6FF3A);
  // Official social provider colors; artwork is preserved in bundled assets.
  static const googleBorder = Color(0xFF909090);
  static const kakaoYellow = Color(0xFFFEE500);
}

/// App branding is resolved here so the TDS reference palette stays reusable.
class AppThemeData extends PaperlogyTheme {
  const AppThemeData({
    super.colorScheme,
    super.primary = AppColors.primary,
    super.platform,
  });

  @override
  Color get primaryButtonBackground => primary;

  @override
  Color get primaryButtonWeakBackground => primary.withValues(alpha: .12);

  @override
  Color get primaryButtonWeakForeground => primary;

  @override
  Color get pressedButtonBackground => primary;

  @override
  Color get pressedButtonForeground => TdsPalette.white;

  @override
  Color get selectedChipBackground => primary;

  @override
  Color get selectedChipForeground => TdsPalette.white;

  @override
  Color color(String name) {
    if (isDark) return super.color(name);
    return switch (name) {
      'primary' || 'blue500' => primary,
      'blue50' => const Color(0xFFF2FFE8),
      'blue100' => const Color(0xFFD9E9DC),
      'blue200' => const Color(0xFFB6D7C2),
      'blue300' => const Color(0xFF3E9A57),
      'blue400' => const Color(0xFF2E8C6B),
      'blue600' || 'blue700' || 'tBlueBadgeColor' => primary,
      'blue800' || 'blue900' => const Color(0xFF07231C),
      'tBlueBadgeBackground' => primary.withValues(alpha: .12),
      // 연한 상태 배경 위의 작은 글자도 본문과 같은 대비를 확보한다.
      'tGreenBadgeColor' => primary,
      'tTealBadgeColor' => TdsPalette.teal900,
      'tRedBadgeColor' => TdsPalette.red900,
      'tYellowBadgeColor' => color('grey800'),
      'background' => AppColors.background,
      'floatBackground' ||
      'layeredBackground' ||
      'backgroundLevel01' ||
      'backgroundLevel02' ||
      'cardBgWhite' => AppColors.surface,
      'greyBackground' ||
      'backgroundLevelB01' ||
      'pcScreenBg' => const Color(0xFFE2E1D8),
      'grey50' => const Color(0xFFF3F2EB),
      'grey100' => const Color(0xFFE2E1D8),
      'grey200' || 'hairlineBorder' => const Color(0xFFDCD6D6),
      'grey300' => const Color(0xFFBFBFBF),
      'grey400' => const Color(0xFFA3A3A3),
      'grey500' => const Color(0xFF909090),
      'grey600' => const Color(0xFF575757),
      'grey700' || 'tElephantBadgeColor' => const Color(0xFF484848),
      'grey800' => const Color(0xFF2D2D2D),
      'grey900' || 'black' => AppColors.charcoal,
      'greyOpacity50' ||
      'cardBgGrey' => AppColors.charcoal.withValues(alpha: .02),
      'opacity100' ||
      'greyOpacity100' => AppColors.charcoal.withValues(alpha: .05),
      'greyOpacity200' ||
      'tElephantBadgeBackground' => AppColors.charcoal.withValues(alpha: .10),
      'greyOpacity300' => AppColors.charcoal.withValues(alpha: .18),
      'greyOpacity400' => AppColors.charcoal.withValues(alpha: .31),
      'greyOpacity500' => AppColors.charcoal.withValues(alpha: .46),
      'greyOpacity600' => AppColors.charcoal.withValues(alpha: .58),
      'greyOpacity700' => AppColors.charcoal.withValues(alpha: .70),
      'greyOpacity800' => AppColors.charcoal.withValues(alpha: .80),
      'greyOpacity900' => AppColors.charcoal.withValues(alpha: .91),
      'backgroundDimmed' => AppColors.charcoal.withValues(alpha: .20),
      _ => super.color(name),
    };
  }

  @override
  AppThemeData copyWith({
    TdsColorPreference? colorScheme,
    Color? primary,
    TdsPlatform? platform,
  }) => AppThemeData(
    colorScheme: colorScheme ?? this.colorScheme,
    primary: primary ?? this.primary,
    platform: platform ?? this.platform,
  );
}

/// 가입 입력면만 흰색으로 구분하고 TDS의 포커스·오류 상태는 유지한다.
class ProfileInputThemeData extends AppThemeData {
  const ProfileInputThemeData({
    super.colorScheme,
    super.primary,
    super.platform,
  });

  @override
  Color color(String name) =>
      (name == 'greyOpacity50' || name == 'opacity100') && !isDark
      ? TdsPalette.white
      : super.color(name);

  @override
  ProfileInputThemeData copyWith({
    TdsColorPreference? colorScheme,
    Color? primary,
    TdsPlatform? platform,
  }) => ProfileInputThemeData(
    colorScheme: colorScheme ?? this.colorScheme,
    primary: primary ?? this.primary,
    platform: platform ?? this.platform,
  );
}

class ProfileInputTheme extends StatelessWidget {
  const ProfileInputTheme({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = TdsTheme.of(context);
    return TdsTheme(
      data: ProfileInputThemeData(
        colorScheme: theme.colorScheme,
        primary: theme.primary,
        platform: theme.platform,
      ),
      child: child,
    );
  }
}

/// 버튼 내부의 보조 글자·아이콘도 실제 눌림 상태의 전경색을 따른다.
Color controlForeground(BuildContext context) =>
    DefaultTextStyle.of(context).style.color ??
    TdsTheme.of(context).color('grey900');

/// 테두리가 필요한 필터·작은 액션에만 TDS 칩의 경계를 선명하게 적용한다.
class OutlinedChipThemeData extends AppThemeData {
  const OutlinedChipThemeData({
    super.colorScheme,
    super.primary,
    super.platform,
  });

  @override
  Color color(String name) => switch (name) {
    'greyOpacity50' => super.color('grey500'),
    'greyOpacity100' => super.color('backgroundLevel01'),
    'greyOpacity700' => super.color('grey800'),
    _ => super.color(name),
  };

  @override
  OutlinedChipThemeData copyWith({
    TdsColorPreference? colorScheme,
    Color? primary,
    TdsPlatform? platform,
  }) => OutlinedChipThemeData(
    colorScheme: colorScheme ?? this.colorScheme,
    primary: primary ?? this.primary,
    platform: platform ?? this.platform,
  );
}

class OutlinedChipTheme extends StatelessWidget {
  const OutlinedChipTheme({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = TdsTheme.of(context);
    return TdsTheme(
      data: OutlinedChipThemeData(
        colorScheme: theme.colorScheme,
        primary: theme.primary,
        platform: theme.platform,
      ),
      child: child,
    );
  }
}

/// 홈 상태는 TDS 배지 색상과 기본 칩 서체로 표시한다.
class OrderStatusChipThemeData extends AppThemeData {
  const OrderStatusChipThemeData({
    required this.badgeColor,
    super.colorScheme,
    super.primary,
    super.platform,
  });

  final TdsBadgeColor badgeColor;

  @override
  Color color(String name) {
    final tokens = TdsThemeData(colorScheme: colorScheme);
    final badge =
        '${badgeColor.name[0].toUpperCase()}${badgeColor.name.substring(1)}';
    return switch (name) {
      'greyOpacity50' => tokens.color(
        badgeColor == TdsBadgeColor.elephant
            ? 'grey500'
            : '${badgeColor.name}500',
      ),
      'greyOpacity100' => tokens.color('t${badge}BadgeBackground'),
      'greyOpacity700' => super.color('grey800'),
      _ => super.color(name),
    };
  }

  @override
  TextStyle textStyle({
    TdsTypography typography = TdsTypography.st10,
    TdsFontWeight fontWeight = TdsFontWeight.regular,
    Color? color,
  }) => super.textStyle(
    typography: typography,
    fontWeight: typography == TdsTypography.t6
        ? TdsFontWeight.semibold
        : fontWeight,
    color: color,
  );

  @override
  OrderStatusChipThemeData copyWith({
    TdsColorPreference? colorScheme,
    Color? primary,
    TdsPlatform? platform,
  }) => OrderStatusChipThemeData(
    badgeColor: badgeColor,
    colorScheme: colorScheme ?? this.colorScheme,
    primary: primary ?? this.primary,
    platform: platform ?? this.platform,
  );
}

class OrderStatusChipTheme extends StatelessWidget {
  const OrderStatusChipTheme({
    required this.badgeColor,
    required this.child,
    super.key,
  });

  final TdsBadgeColor badgeColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = TdsTheme.of(context);
    return TdsTheme(
      data: OrderStatusChipThemeData(
        badgeColor: badgeColor,
        colorScheme: theme.colorScheme,
        primary: theme.primary,
        platform: theme.platform,
      ),
      child: child,
    );
  }
}

/// The supplied symbol is kept in its original black and original aspect ratio.
class AppLogo extends StatelessWidget {
  const AppLogo({this.width = 112, this.compact = false, super.key});
  final bool compact;
  static const asset = 'assets/logos/saip_samchun_sc_symbol.svg';
  final double width;

  @override
  Widget build(BuildContext context) => compact
      ? Image(
          image: const AssetImage('assets/images/summary_brand.png'),
          width: width,
          height: width * .64,
          fit: BoxFit.contain,
          semanticLabel: '사입삼춘 로고',
        )
      : TdsAssetImage(
          src: asset,
          alt: '사입삼춘 로고',
          frameShape: TdsAssetFrameShape(
            width: width,
            height: width * 254 / 415,
            transparent: true,
          ),
        );
}

class AppTheme extends StatelessWidget {
  const AppTheme({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final inherited = TdsTheme.of(context);
    final theme = AppThemeData(
      colorScheme: inherited.colorScheme,
      platform: inherited.platform,
    );
    // WidgetsApp에는 AppBar가 없으므로 시스템 글자색도 실제 앱 테마에 맞춘다.
    SystemChrome.setSystemUIOverlayStyle(
      (theme.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(systemNavigationBarColor: theme.color('background')),
    );
    return TdsTheme(
      data: theme,
      child: DefaultTextStyle(style: theme.textStyle(), child: child),
    );
  }
}
