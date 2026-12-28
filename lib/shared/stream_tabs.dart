// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../app/models.dart';
import '../app/router.dart';
import 'awe_glyphs.dart';
import 'glass_surface.dart';

/// 1:1 复刻 Awe/Shared/StreamTabs.swift + TextTab.swift：
/// 原版是纯文字大字行（当前为正文色，其余压淡），没有任何液态玻璃底！
class StreamTabs extends StatelessWidget {
  const StreamTabs({super.key, this.onCityTap, this.onLiveTap});

  final VoidCallback? onCityTap;
  final VoidCallback? onLiveTap;

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < StreamKind.values.length; i++) ...[
          if (i > 0) const SizedBox(width: 14),
          _TextTab(
            title: StreamKind.values[i].title,
            isOn: router.stream == StreamKind.values[i],
            showCityArrow: StreamKind.values[i] == StreamKind.nearby &&
                router.stream == StreamKind.nearby,
            activeColor: scheme.onSurface,
            inactiveColor: scheme.onSurface.withValues(alpha: 0.34),
            onTap: () {
              final s = StreamKind.values[i];
              HapticFeedback.selectionClick();
              if (s == StreamKind.live && onLiveTap != null) {
                onLiveTap!();
                return;
              }
              if (s == StreamKind.nearby && router.stream == StreamKind.nearby) {
                onCityTap?.call();
                return;
              }
              router.setStream(s);
            },
          ),
        ],
      ],
    );
  }
}

class _TextTab extends StatelessWidget {
  const _TextTab({
    required this.title,
    required this.isOn,
    required this.showCityArrow,
    required this.activeColor,
    required this.inactiveColor,
    required this.onTap,
  });

  final String title;
  final bool isOn;
  final bool showCityArrow;
  final Color activeColor;
  final Color inactiveColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        alignment: Alignment.center,
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: isOn ? activeColor : inactiveColor),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          builder: (context, color, _) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: color,
                  ),
                ),
                if (showCityArrow) ...[
                  const SizedBox(width: 3),
                  GlyphIcon(
                    AweGlyphs.chevronDown,
                    size: 13,
                    color: color,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 1:1 复刻 Awe/Shared/StreamTabs.swift 的 StreamFlash：
/// 只有看视频左右划换流时浮现的这颗胶囊才有 .glassEffect(.regular.tint(.black.opacity(0.15)))
class StreamFlash extends StatelessWidget {
  const StreamFlash({
    super.key,
    required this.stream,
    required this.visible,
    this.onTap,
  });

  final StreamKind stream;
  final bool visible;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    // 对齐 StreamTabs.swift:69-95：y: -8 位移淡入淡出 + 标题切换 + 底部频道指示胶囊点
    return AweGlassFade(
      visible: visible,
      duration: const Duration(milliseconds: 280),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: visible ? 1.0 : 0.0),
        duration: const Duration(milliseconds: 280),
        curve: AweMotion.springCurve(AweMotion.travel),
        builder: (context, t, child) {
          final clamped = t.clamp(0.0, 1.0);
          return Transform.translate(
            offset: Offset(0, -8 * (1 - clamped)),
            child: Transform.scale(
              scale: 0.92 + 0.08 * clamped,
              child: child,
            ),
          );
        },
        child: AweGlassPill(
  steadyFrost: true,
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          style: LiquidGlassStyle.regular(scheme).copyWith(
            tint: const Color(0x26000000),
          ),
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(
                        scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
                        child: child,
                      ),
                    ),
                    child: Text(
                      stream.title,
                      key: ValueKey(stream),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (stream == StreamKind.nearby) ...[
                    const SizedBox(width: 4),
                    const GlyphIcon(
                      AweGlyphs.chevronDown,
                      size: 11,
                      color: Colors.white,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 5),
              // 对齐 StreamTabs.swift:79-81：当前频道 12×3 亮白胶囊，其余 4×3 半透圆点
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < StreamKind.values.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      width: StreamKind.values[i] == stream ? 12 : 4,
                      height: 3,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(
                          alpha: StreamKind.values[i] == stream ? 1.0 : 0.35,
                        ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
