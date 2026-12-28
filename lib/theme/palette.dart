// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 对应 Awe/Shared/Palette.swift 的外观模式（复用 prism_ui.ThemeMode）
enum AweAppearance {
  system('自动', ThemeMode.system),
  light('浅色', ThemeMode.light),
  dark('深色', ThemeMode.dark);

  const AweAppearance(this.title, this.themeMode);
  final String title;
  final ThemeMode themeMode;
}

/// 精确复制自 Awe/Shared/Palette.swift 与 Assets.xcassets 的配色表
/// 浅色是白、深色是墨蓝（不用纯黑）；品牌红为 #FE2C55
abstract final class AweColors {
  static const Color pageLight = Color(0xFFFFFFFF);
  static const Color pageDark = Color(0xFF161823);

  static const Color groupedLight = Color(0xFFF8F8F8);
  static const Color groupedDark = Color(0xFF0E0F1A);

  static const Color cardLight = Color(0xFFFFFFFF);
  static const Color cardDark = Color(0xFF1D1F2A);

  static const Color inkLight = Color(0xFF161823);
  static const Color inkDark = Color(0xFFFFFFFF);

  /// AccentColor.colorset: red 0.996, green 0.173, blue 0.333
  static const Color brand = Color(0xFFFE2C55);

  /// LaunchBackground.colorset
  static const Color launchBackground = Color(0xFF161823);

  static Color page(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? pageDark : pageLight;

  static Color grouped(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? groupedDark : groupedLight;

  static Color card(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? cardDark : cardLight;

  static Color ink(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? inkDark : inkLight;
}

/// 基于 prism_ui.ColorScheme 构建 Awe 1:1 主题，完全不引入 Material
abstract final class AweTheme {
  static ThemeData light() {
    final base = ColorScheme.fromSeed(
      seedColor: AweColors.brand,
      brightness: Brightness.light,
      style: ColorStyle.vivid,
    );
    return ThemeData(
      colorScheme: base.copyWith(
        primary: AweColors.brand,
        onPrimary: Colors.white,
        surface: AweColors.pageLight,
        onSurface: AweColors.inkLight,
        surfaceContainerLowest: AweColors.pageLight,
        surfaceContainerLow: AweColors.groupedLight,
        surfaceContainer: AweColors.cardLight,
        surfaceContainerHigh: const Color(0xFFF2F2F5),
        surfaceContainerHighest: const Color(0xFFE8E9EE),
        onSurfaceVariant: AweColors.inkLight.withValues(alpha: 0.60),
        outlineVariant: AweColors.inkLight.withValues(alpha: 0.10),
      ),
      scaffoldBackgroundColor: AweColors.pageLight,
    );
  }

  static ThemeData dark() {
    final base = ColorScheme.fromSeed(
      seedColor: AweColors.brand,
      brightness: Brightness.dark,
      style: ColorStyle.vivid,
    );
    return ThemeData(
      colorScheme: base.copyWith(
        primary: AweColors.brand,
        onPrimary: Colors.white,
        surface: AweColors.pageDark,
        onSurface: AweColors.inkDark,
        surfaceContainerLowest: AweColors.groupedDark,
        surfaceContainerLow: AweColors.pageDark,
        // 对齐 FlClash / iOS 27 深色液态玻璃：prism_ui 的 _darkGlassTint 基于 surfaceContainer 提亮 7 个色阶，
        // 使用中性深灰可避免玻璃呈现浑浊蓝灰，同时保留页面背景的墨蓝层次。
        surfaceContainer: const Color(0xFF1C1C1E),
        surfaceContainerHigh: const Color(0xFF2C2C2E),
        surfaceContainerHighest: const Color(0xFF3A3A3C),
        onSurfaceVariant: AweColors.inkDark.withValues(alpha: 0.62),
        outlineVariant: AweColors.inkDark.withValues(alpha: 0.12),
      ),
      scaffoldBackgroundColor: AweColors.pageDark,
    );
  }
}
