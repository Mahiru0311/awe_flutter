// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../shared/glass_surface.dart';

/// 轮盘上的一颗（对应 Awe/Feed/VideoWheel.swift WheelPetal）
class WheelPetal {
  const WheelPetal({
    required this.icon,
    required this.title,
    this.value,
    required this.run,
  });

  final IconData icon;
  final String title;
  final String? value;
  final VoidCallback run;
}

/// 对齐 VideoWheel.swift 的几何：四颗离圆心 92dp，圆心 34dp 内为取消区
abstract final class VideoWheel {
  static const double radius = 92;
  static const double dead = 34;
  static const List<Offset> offsets = [
    Offset(0, -radius),
    Offset(radius, 0),
    Offset(0, radius),
    Offset(-radius, 0),
  ];

  /// 手指离哪颗最近；在取消区里返回 null
  static int? pick({required Offset center, required Offset finger}) {
    final dx = finger.dx - center.dx;
    final dy = finger.dy - center.dy;
    if (dx * dx + dy * dy <= dead * dead) return null;
    int? best;
    double bestD = double.infinity;
    for (var i = 0; i < offsets.length; i++) {
      final ddx = dx - offsets[i].dx;
      final ddy = dy - offsets[i].dy;
      final d = ddx * ddx + ddy * ddy;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    return best;
  }
}

/// 长按画面中间冒出来的轮盘：全部使用 prism_ui LiquidGlass 圆形玻璃气泡
class RadialWheel extends StatelessWidget {
  const RadialWheel({
    super.key,
    required this.center,
    required this.petals,
    required this.selected,
  });

  final Offset center;
  final List<WheelPetal> petals;
  final int? selected;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.0, end: 1.0),
        duration: const Duration(milliseconds: 180),
        curve: AweMotion.springCurve(AweMotion.droplet, seconds: 0.3),
        builder: (context, t, child) {
          return LiquidGlassFade(
            opacity: AlwaysStoppedAnimation(t.clamp(0.0, 1.0)),
            child: Transform.translate(
              offset: center,
              child: Transform.scale(scale: 0.86 + 0.14 * t, child: child),
            ),
          );
        },
        child: SizedBox(
          width: 1,
          height: 1,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: -5,
                top: -5,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: const Color(0x40FFFFFF),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              for (
                var i = 0;
                i < petals.length && i < VideoWheel.offsets.length;
                i++
              )
                Positioned(
                  left: VideoWheel.offsets[i].dx - 44,
                  top: VideoWheel.offsets[i].dy - 58,
                  child: _WheelBubble(petal: petals[i], picked: selected == i),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WheelBubble extends StatelessWidget {
  const _WheelBubble({required this.petal, required this.picked});

  final WheelPetal petal;
  final bool picked;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 88,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (petal.value != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                petal.value!,
                style: const TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(color: Color(0x80000000), blurRadius: 2)],
                ),
              ),
            ),
          AnimatedScale(
            scale: picked ? 1.14 : 1.0,
            duration: const Duration(milliseconds: 160),
            curve: AweMotion.springCurve(AweMotion.snappy, seconds: 0.2),
            child: AweGlassSurface(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                width: 58,
                height: 58,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: picked
                        ? const Color(0x2EFFFFFF)
                        : const Color(0x00000000),
                    border: picked
                        ? Border.all(color: const Color(0xB3FFFFFF), width: 1.4)
                        : null,
                  ),
                  child: Center(
                    child: Icon(
                      petal.icon,
                      size: 22,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              petal.title,
              style: const TextStyle(
                color: Color(0xFFFFFFFF),
                fontSize: 11,
                fontWeight: FontWeight.w500,
                shadows: [Shadow(color: Color(0x80000000), blurRadius: 2)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 松手落在清晰度上之后弹出的档位条（对应 QualityPicker.swift）
/// 进出都走 GlassBar/右上角同款玻璃弹簧显隐（AweGlassReveal），不再一帧硬切。
class QualityPicker extends StatelessWidget {
  const QualityPicker({
    super.key,
    required this.levels,
    required this.current,
    required this.onPick,
    required this.onDismiss,
    this.visible = true,
  });

  final List<VideoQuality> levels;
  final VideoQuality? current;
  final ValueChanged<VideoQuality> onPick;
  final VoidCallback onDismiss;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (visible)
            PressRegion(
              onTap: onDismiss,
              child: const ColoredBox(color: Color(0x00000000)),
            ),
          Center(
            child: AweGlassReveal(
              visible: visible,
              scaleFrom: 0.86,
              bounce: 0.22,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final q in levels) ...[
                      if (q != levels.first) const SizedBox(width: 8),
                      PressRegion(
                        onTap: () => onPick(q),
                        child: AweGlassSurface(
                          borderRadius: BorderRadius.circular(21),
                          child: SizedBox(
                            height: 42,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(21),
                                color: q.title == current?.title
                                    ? const Color(0x2EFFFFFF)
                                    : const Color(0x00000000),
                                border: q.title == current?.title
                                    ? Border.all(
                                        color: const Color(0xB3FFFFFF),
                                        width: 1.4,
                                      )
                                    : null,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 15,
                                ),
                                child: Center(
                                  widthFactor: 1.0,
                                  child: Text(
                                    q.title,
                                    style: const TextStyle(
                                      color: Color(0xFFFFFFFF),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
