// SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../shared/awe_animations.dart';
import '../../shared/glass_surface.dart';

enum DanmakuColorMode { solid, random, rainbow }

/// 弹幕单色可选的预设色板（RGB，不带 alpha）
const List<int> danmakuPresetColors = [
  0xFFFFFF,
  0xFE2C55,
  0xFFD166,
  0x4CC9F0,
  0x06D6A0,
  0xC084FC,
  0xFF9F43,
  0x94A3B8,
];

DanmakuColorMode danmakuColorModeFromName(String name) {
  return switch (name) {
    'random' => DanmakuColorMode.random,
    'rainbow' => DanmakuColorMode.rainbow,
    _ => DanmakuColorMode.solid,
  };
}

/// 行数步进器：— 4 ＋（对应 iOS LaneStepper）
class DanmakuLaneStepper extends StatelessWidget {
  const DanmakuLaneStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 1,
    this.max = 10,
    this.height = 28,
    this.buttonWidth = 32,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final int min;
  final int max;
  final double height;
  final double buttonWidth;

  @override
  Widget build(BuildContext context) {
    Widget key(String symbol, bool enabled, VoidCallback onTap) {
      return PressRegion(
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                onTap();
              }
            : null,
        shape: const StadiumBorder(),
        overlay: PressRegion.pressOverlay,
        child: SizedBox(
          width: buttonWidth,
          height: height,
          child: Center(
            child: Text(
              symbol,
              style: TextStyle(
                color: Colors.white.withValues(alpha: enabled ? 0.95 : 0.3),
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          key('−', value > min, () => onChanged(value - 1)),
          SizedBox(
            width: 28,
            child: Center(
              child: AweNumericText(
                '$value',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          key('＋', value < max, () => onChanged(value + 1)),
        ],
      ),
    );
  }
}

/// 取色器：单色预设 + 随机（一条一色）/ 彩虹（渐变）
/// 对应 iOS DanmakuColors（ColorPicker + random + rainbow）
class DanmakuColorPicker extends StatelessWidget {
  const DanmakuColorPicker({
    super.key,
    required this.colorMode,
    required this.solidColor,
    required this.onModeChanged,
    required this.onColorChanged,
    this.swatchSize = 22,
    this.spacing = 8,
  });

  final DanmakuColorMode colorMode;
  final int solidColor;
  final ValueChanged<DanmakuColorMode> onModeChanged;
  final ValueChanged<int> onColorChanged;
  final double swatchSize;
  final double spacing;

  Widget _dot({
    required BuildContext context,
    required bool selected,
    required VoidCallback onTap,
    required Widget child,
    String? semantic,
  }) {
    final ink = ColorScheme.of(context).onSurface;
    return Semantics(
      label: semantic,
      button: true,
      selected: selected,
      child: PressRegion(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        shape: const CircleBorder(),
        overlay: PressRegion.pressOverlay,
        child: Container(
          width: swatchSize + 6,
          height: swatchSize + 6,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? ink : Colors.transparent,
              width: 1.8,
            ),
          ),
          child: SizedBox(width: swatchSize, height: swatchSize, child: child),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = ColorScheme.of(context).onSurface;
    return Wrap(
      spacing: spacing,
      runSpacing: spacing,
      alignment: WrapAlignment.end,
      children: [
        for (final c in danmakuPresetColors)
          _dot(
            context: context,
            selected: colorMode == DanmakuColorMode.solid && solidColor == c,
            semantic: '弹幕颜色',
            onTap: () => onColorChanged(c),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color(0xFF000000 | c),
                shape: BoxShape.circle,
                border: Border.all(
                  color: ink.withValues(alpha: 0.22),
                  width: 1,
                ),
              ),
            ),
          ),
        _dot(
          context: context,
          selected: colorMode == DanmakuColorMode.random,
          semantic: '随机颜色',
          onTap: () => onModeChanged(DanmakuColorMode.random),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: SweepGradient(
                colors: [
                  Color(0xFFEF4444),
                  Color(0xFFF59E0B),
                  Color(0xFF10B981),
                  Color(0xFF3B82F6),
                  Color(0xFFA855F7),
                  Color(0xFFEF4444),
                ],
              ),
            ),
          ),
        ),
        _dot(
          context: context,
          selected: colorMode == DanmakuColorMode.rainbow,
          semantic: '彩虹颜色',
          onTap: () => onModeChanged(DanmakuColorMode.rainbow),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [
                  Color(0xFFFE2C55),
                  Color(0xFFF59E0B),
                  Color(0xFF38BDF8),
                  Color(0xFFA855F7),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 1:1 复刻 Awe/Feed/DanmakuBar.swift：
/// - 淡淡的「弹」字小开关（关闭时斜线缩放出现，保持画面干净不抢镜）
/// - 点击展开玻璃设置面板：开关、行数步进器、字号、不透明度、位置、颜色
class DanmakuSwitch extends StatefulWidget {
  const DanmakuSwitch({
    super.key,
    required this.isOn,
    required this.onToggle,
    this.lanes = 4,
    this.onLanesChanged,
    this.colorMode = DanmakuColorMode.solid,
    this.onColorModeChanged,
    this.fontSize = 17,
    this.onFontSizeChanged,
    this.opacity = 0.95,
    this.onOpacityChanged,
    this.vertical = 0,
    this.onVerticalChanged,
    this.solidColor = 0xFFFFFF,
    this.onSolidColorChanged,
    this.onWrite,
    this.onOpenSettings,
  });

  final bool isOn;
  final ValueChanged<bool> onToggle;
  final int lanes;
  final ValueChanged<int>? onLanesChanged;
  final DanmakuColorMode colorMode;
  final ValueChanged<DanmakuColorMode>? onColorModeChanged;
  final double fontSize;
  final ValueChanged<double>? onFontSizeChanged;
  final double opacity;
  final ValueChanged<double>? onOpacityChanged;
  final double vertical;
  final ValueChanged<double>? onVerticalChanged;
  final int solidColor;
  final ValueChanged<int>? onSolidColorChanged;

  /// 打开写弹幕输入条（对应 iOS DanmakuSwitch(write:)）
  final VoidCallback? onWrite;

  /// 外部独立模态层开关回调：传入后点击「弹」交给上层独立弹窗层打开，
  /// 必须关闭弹幕弹窗才能操作底下视频与控件。
  final VoidCallback? onOpenSettings;

  @override
  State<DanmakuSwitch> createState() => _DanmakuSwitchState();
}

class _DanmakuSwitchState extends State<DanmakuSwitch> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.onOpenSettings == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AweGlassReveal(
              visible: _open,
              scaleFrom: 0.86,
              alignment: Alignment.bottomLeft,
              duration: const Duration(milliseconds: 360),
              bounce: 0.22,
              child: DanmakuSettingsPanel(
                isOn: widget.isOn,
                lanes: widget.lanes,
                colorMode: widget.colorMode,
                fontSize: widget.fontSize,
                opacity: widget.opacity,
                vertical: widget.vertical,
                solidColor: widget.solidColor,
                onToggle: widget.onToggle,
                onLanesChanged: widget.onLanesChanged,
                onColorModeChanged: widget.onColorModeChanged,
                onFontSizeChanged: widget.onFontSizeChanged,
                onOpacityChanged: widget.onOpacityChanged,
                onVerticalChanged: widget.onVerticalChanged,
                onSolidColorChanged: widget.onSolidColorChanged,
              ),
            ),
          ),
        // 「弹」字小开关 + 「发」写弹幕（DanmakuBar.swift）
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PressRegion(
              onTap: () {
                HapticFeedback.lightImpact();
                final ext = widget.onOpenSettings;
                if (ext != null) {
                  ext();
                } else {
                  setState(() => _open = !_open);
                }
              },
              shape: AppShape.circle,
              overlay: PressRegion.pressOverlay,
              child: SizedBox(
                width: 36,
                height: 32,
                child: Center(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: AweMotion.springCurve(AweMotion.snappy),
                        width: 22,
                        height: 18,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: Colors.white.withValues(
                              alpha: widget.isOn ? 0.65 : 0.40,
                            ),
                            width: 1,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '弹',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withValues(
                              alpha: widget.isOn ? 0.72 : 0.42,
                            ),
                          ),
                        ),
                      ),
                      // 关闭时斜线缩放出现
                      AnimatedScale(
                        scale: widget.isOn ? 0.0 : 1.0,
                        duration: const Duration(milliseconds: 200),
                        curve: AweMotion.springCurve(AweMotion.snappy),
                        child: Transform.rotate(
                          angle: 52 * math.pi / 180,
                          child: Container(
                            width: 1.2,
                            height: 23,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(1),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.onWrite != null)
              PressRegion(
                onTap: widget.onWrite,
                shape: AppShape.circle,
                overlay: PressRegion.pressOverlay,
                child: SizedBox(
                  width: 36,
                  height: 32,
                  child: Center(
                    child: Container(
                      width: 22,
                      height: 18,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.55),
                          width: 1,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '发',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.62),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _row(String label, Widget trailing) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13,
            ),
          ),
          const Spacer(),
          trailing,
        ],
      ),
    );
  }

  Widget _sliderRow(
    String label, {
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required String valueLabel,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: AweGlassSlider(
              value: value,
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 40,
            child: Text(
              valueLabel,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 独立弹幕设置面板：可挂载在全屏模态层中（阻断底层视频与控件点击）。
class DanmakuSettingsPanel extends StatelessWidget {
  const DanmakuSettingsPanel({
    super.key,
    required this.isOn,
    required this.onToggle,
    this.lanes = 4,
    this.onLanesChanged,
    this.colorMode = DanmakuColorMode.solid,
    this.onColorModeChanged,
    this.fontSize = 17,
    this.onFontSizeChanged,
    this.opacity = 0.95,
    this.onOpacityChanged,
    this.vertical = 0,
    this.onVerticalChanged,
    this.solidColor = 0xFFFFFF,
    this.onSolidColorChanged,
    this.onClose,
  });

  final bool isOn;
  final ValueChanged<bool> onToggle;
  final int lanes;
  final ValueChanged<int>? onLanesChanged;
  final DanmakuColorMode colorMode;
  final ValueChanged<DanmakuColorMode>? onColorModeChanged;
  final double fontSize;
  final ValueChanged<double>? onFontSizeChanged;
  final double opacity;
  final ValueChanged<double>? onOpacityChanged;
  final double vertical;
  final ValueChanged<double>? onVerticalChanged;
  final int solidColor;
  final ValueChanged<int>? onSolidColorChanged;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return LiquidGlass(
      style: AweGlassStyle.regular(ColorScheme.of(context)),
      borderRadius: BorderRadius.circular(22),
      child: Container(
        width: 288,
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Text(
                  '弹幕设置',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Switch(
                  value: isOn,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    onToggle(v);
                  },
                ),
                if (onClose != null) ...[
                  const SizedBox(width: 10),
                  PressRegion(
                    onTap: onClose!,
                    shape: AppShape.circle,
                    overlay: PressRegion.pressOverlay,
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                      alignment: Alignment.center,
                      child: const Text(
                        '×',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (isOn) ...[
              const SizedBox(height: 12),
              _row(
                '行数',
                DanmakuLaneStepper(
                  value: lanes,
                  onChanged: (v) => onLanesChanged?.call(v),
                ),
              ),
              _sliderRow(
                '字号',
                value: fontSize.clamp(14.0, 20.0),
                min: 14,
                max: 20,
                divisions: 6,
                onChanged: (v) => onFontSizeChanged?.call(v),
                valueLabel: '${fontSize.round()}',
              ),
              _sliderRow(
                '不透明度',
                value: opacity.clamp(0.3, 1.0),
                min: 0.3,
                max: 1,
                divisions: 14,
                onChanged: (v) => onOpacityChanged?.call(v),
                valueLabel: '${(opacity * 100).round()}%',
              ),
              _sliderRow(
                '位置',
                value: vertical.clamp(-1.0, 1.0),
                min: -1,
                max: 1,
                divisions: 20,
                onChanged: (v) => onVerticalChanged?.call(v),
                valueLabel: vertical <= -0.05
                    ? '偏上'
                    : vertical >= 0.05
                    ? '偏下'
                    : '居中',
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '颜色',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DanmakuColorPicker(
                      colorMode: colorMode,
                      solidColor: solidColor,
                      onModeChanged: (v) => onColorModeChanged?.call(v),
                      onColorChanged: (v) => onSolidColorChanged?.call(v),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(String label, Widget trailing) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13,
            ),
          ),
          const Spacer(),
          trailing,
        ],
      ),
    );
  }

  Widget _sliderRow(
    String label, {
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required String valueLabel,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: AweGlassSlider(
              value: value,
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 40,
            child: Text(
              valueLabel,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
