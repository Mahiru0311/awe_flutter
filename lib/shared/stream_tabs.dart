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
  const StreamTabs({super.key, this.onCityTap});

  final VoidCallback? onCityTap;

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < StreamKind.values.length; i++) ...[
          if (i > 0) const SizedBox(width: 16),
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
                    fontSize: 22,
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
    return AweGlassFade(
      visible: visible,
      child: AnimatedScale(
        scale: visible ? 1.0 : 0.90,
        duration: const Duration(milliseconds: 300),
        curve: AweMotion.springCurve(AweMotion.droplet),
        child: AweGlassPill(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          style: LiquidGlassStyle.regular(scheme).copyWith(
            tint: const Color(0x26000000),
          ),
          onTap: onTap,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: Text(
                  stream.title,
                  key: ValueKey(stream),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              if (stream == StreamKind.nearby) ...[
                const SizedBox(width: 4),
                const GlyphIcon(
                  AweGlyphs.chevronDown,
                  size: 14,
                  color: Colors.white,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
