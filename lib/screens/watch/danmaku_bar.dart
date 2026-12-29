// SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../shared/awe_animations.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

enum DanmakuColorMode { solid, random, rainbow }

/// 1:1 复刻 Awe/Feed/DanmakuBar.swift：
/// - 淡淡的「弹」字小开关（关闭时斜线缩放出现，保持画面干净不抢镜）
/// - 点击展开玻璃设置面板：开关、行数步进器（— 4 ＋）、颜色模式（纯色/随机/彩虹）
class DanmakuSwitch extends StatefulWidget {
  const DanmakuSwitch({
    super.key,
    required this.isOn,
    required this.onToggle,
    this.lanes = 4,
    this.onLanesChanged,
    this.colorMode = DanmakuColorMode.solid,
    this.onColorModeChanged,
    this.onWrite,
  });

  final bool isOn;
  final ValueChanged<bool> onToggle;
  final int lanes;
  final ValueChanged<int>? onLanesChanged;
  final DanmakuColorMode colorMode;
  final ValueChanged<DanmakuColorMode>? onColorModeChanged;

  /// 打开写弹幕输入条（对应 iOS DanmakuSwitch(write:)）
  final VoidCallback? onWrite;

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
        if (_open)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.85, end: 1.0),
              duration: const Duration(milliseconds: 260),
              curve: AweMotion.springCurve(AweMotion.droplet),
              builder: (context, scale, child) => Transform.scale(
                scale: scale,
                alignment: Alignment.bottomLeft,
                child: child,
              ),
              child: LiquidGlass(
                style: AweGlassStyle.regular(ColorScheme.of(context)),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: 248,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const Text(
                            '弹幕',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Switch(
                            value: widget.isOn,
                            onChanged: (v) {
                              HapticFeedback.selectionClick();
                              widget.onToggle(v);
                            },
                          ),
                        ],
                      ),
                      if (widget.isOn) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Text(
                              '行数',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 13,
                              ),
                            ),
                            const Spacer(),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _stepBtn('−', () {
                                    if (widget.lanes > 1) {
                                      HapticFeedback.selectionClick();
                                      widget.onLanesChanged?.call(widget.lanes - 1);
                                    }
                                  }),
                                  SizedBox(
                                    width: 28,
                                    child: Center(
                                      child: AweNumericText(
                                        '${widget.lanes}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                  _stepBtn('＋', () {
                                    if (widget.lanes < 8) {
                                      HapticFeedback.selectionClick();
                                      widget.onLanesChanged?.call(widget.lanes + 1);
                                    }
                                  }),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Text(
                              '颜色',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 13,
                              ),
                            ),
                            const Spacer(),
                            _swatch(
                              label: '白',
                              selected:
                                  widget.colorMode == DanmakuColorMode.solid,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              onTap: () => widget.onColorModeChanged
                                  ?.call(DanmakuColorMode.solid),
                            ),
                            const SizedBox(width: 10),
                            _swatch(
                              label: '随机',
                              selected:
                                  widget.colorMode == DanmakuColorMode.random,
                              decoration: const BoxDecoration(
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
                              onTap: () => widget.onColorModeChanged
                                  ?.call(DanmakuColorMode.random),
                            ),
                            const SizedBox(width: 10),
                            _swatch(
                              label: '彩虹',
                              selected:
                                  widget.colorMode == DanmakuColorMode.rainbow,
                              decoration: const BoxDecoration(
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
                              onTap: () => widget.onColorModeChanged
                                  ?.call(DanmakuColorMode.rainbow),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        // 「弹」字小开关 + 「发」写弹幕（DanmakuBar.swift）
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() => _open = !_open);
              },
              child: SizedBox(
                width: 36,
                height: 32,
                child: Center(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: 22,
                        height: 18,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: Colors.white
                                .withValues(alpha: widget.isOn ? 0.65 : 0.40),
                            width: 1,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '弹',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white
                                .withValues(alpha: widget.isOn ? 0.72 : 0.42),
                          ),
                        ),
                      ),
                      // 关闭时斜线缩放出现
                      AnimatedScale(
                        scale: widget.isOn ? 0.0 : 1.0,
                        duration: const Duration(milliseconds: 200),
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
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onWrite,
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

  Widget _stepBtn(String symbol, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 32,
        height: 28,
        child: Center(
          child: Text(
            symbol,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  Widget _swatch({
    required String label,
    required bool selected,
    required BoxDecoration decoration,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        width: 24,
        height: 24,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? AweColors.brand : Colors.transparent,
            width: 1.6,
          ),
        ),
        child: DecoratedBox(decoration: decoration),
      ),
    );
  }
}
