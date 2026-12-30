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

  /// iOS systemBlue：设置页等系统按钮/操作使用蓝色（搭配 prism 液态玻璃）
  static const Color blue = Color(0xFF0A84FF);
  static const Color blueLight = Color(0xFF007AFF);

  /// LaunchBackground.colorset
  static const Color launchBackground = Color(0xFF161823);

  static Color page(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? pageDark : pageLight;

  static Color grouped(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? groupedDark
      : groupedLight;

  static Color card(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? cardDark : cardLight;

  static Color ink(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? inkDark : inkLight;

  /// 设置页等系统按钮的蓝色（深色 #0A84FF / 浅色 #007AFF），对齐 iOS systemBlue
  static Color blueOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? blue : blueLight;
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
        // 浅色与深色液态玻璃分开取值：prism_ui 的 LiquidGlassStyle.regular/pill 在深色下以
        // surfaceContainer 提亮 7 个色阶作为玻璃底色，必须用与墨蓝页面同色系的卡片色
        // （Awe iOS card #1D1F2A / #262938 / #313548），否则深色玻璃会发灰、发脏。
        surfaceContainer: AweColors.cardDark,
        surfaceContainerHigh: const Color(0xFF262938),
        surfaceContainerHighest: const Color(0xFF313548),
        onSurfaceVariant: AweColors.inkDark.withValues(alpha: 0.62),
        outlineVariant: AweColors.inkDark.withValues(alpha: 0.12),
      ),
      scaffoldBackgroundColor: AweColors.pageDark,
    );
  }
}
