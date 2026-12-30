// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 1:1 复刻自 prism_ui 的核心弹簧曲线与交互参数
/// 数据来源：prism_ui/lib/motion.dart、liquid_glass.dart、navigation_dock.dart
abstract final class AweMotion {
  /// 来自 prism_ui/lib/motion.dart: dropletSpring
  static final SpringDescription droplet = dropletSpring;

  /// 来自 prism_ui/lib/liquid_glass.dart:16-17 按压高光渐入/渐出时间
  static const Duration glassGlowIn = Duration(milliseconds: 120);
  static const Duration glassGlowOut = Duration(milliseconds: 360);

  /// 来自 navigation_dock.dart: _travelSpring (胶囊位移)
  static final SpringDescription travel =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 400),
        bounce: 0.15,
      );

  /// 评论面板展开/吸附：比 droplet 更慢更软（约 750ms 稳定），避免“一下就弹出来”
  static final SpringDescription panel = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 82,
    ratio: 0.82,
  );

  /// 图集翻页跳转（gallery_view animateToPage）
  static final SpringDescription snappy =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 220),
        bounce: 0.1,
      );

  static Curve springCurve(SpringDescription spring, {double seconds = 0.42}) =>
      SpringCurve(spring, seconds: seconds);

  /// 给透明度 / 颜色插值用的弹簧：保留弹簧手感但不允许越过 0..1，
  /// 避免 FadeTransition / AnimatedOpacity / 玻璃材质插值出现越界断言。
  static Curve clampedSpringCurve(
    SpringDescription spring, {
    double seconds = 0.42,
  }) => _ClampedSpringCurve(SpringCurve(spring, seconds: seconds));

  static double pulse(
    double time, {
    double peak = 0.35,
    double sharpness = 4.0,
  }) => riseAndFall(time, peak, sharpness);
}

class _ClampedSpringCurve extends Curve {
  const _ClampedSpringCurve(this.inner);

  final Curve inner;

  @override
  double transformInternal(double t) =>
      inner.transformInternal(t).clamp(0.0, 1.0);
}

/// 对齐 prism_ui/lib/liquid_glass_capture.dart 的 LiquidGlassFade：
/// 渐隐/显时保持背后实时折射，不要用普通 Opacity 裁断离屏层
class AweGlassFade extends StatelessWidget {
  const AweGlassFade({
    super.key,
    required this.visible,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
  });

  final bool visible;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1.0 : 0.0),
      duration: duration,
      curve: AweMotion.clampedSpringCurve(
        AweMotion.snappy,
        seconds: duration.inMilliseconds / 1000,
      ),
      builder: (context, raw, child) {
        final opacity = raw.clamp(0.0, 1.0);
        if (opacity <= 0.001) {
          return IgnorePointer(
            child: LiquidGlassFade(
              opacity: const AlwaysStoppedAnimation(0),
              child: child,
            ),
          );
        }
        return IgnorePointer(
          ignoring: opacity < 0.05,
          child: LiquidGlassFade(
            opacity: AlwaysStoppedAnimation(opacity),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// 对齐 prism_ui `BarItemPresence` 的玻璃进出场：
/// 出现时从 1.2 弹簧缩回 1.0 并淡入，消失时反向弹簧放大淡出（416ms / bounce 0.25），
/// 全程走 [LiquidGlassFade] 保留透过玻璃的实时折射，而不是普通 Opacity 裁断离屏层。
class AweGlassReveal extends StatelessWidget {
  const AweGlassReveal({
    super.key,
    required this.visible,
    required this.child,
    this.alignment = Alignment.center,
    this.scaleFrom = 1.2,
    this.duration = const Duration(milliseconds: 416),
    this.bounce = 0.25,
  });

  final bool visible;
  final Widget child;
  final Alignment alignment;
  final double scaleFrom;
  final Duration duration;
  final double bounce;

  @override
  Widget build(BuildContext context) {
    final curve = AweMotion.springCurve(
      SpringDescription.withDurationAndBounce(
        duration: duration,
        bounce: bounce,
      ),
      seconds: duration.inMilliseconds / 1000,
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1.0 : 0.0),
      duration: duration,
      curve: curve,
      builder: (context, t, child) {
        final shown = t.clamp(0.0, 1.0);
        final scale = scaleFrom - (scaleFrom - 1.0) * t;
        return IgnorePointer(
          ignoring: !visible,
          child: LiquidGlassFade(
            opacity: AlwaysStoppedAnimation(shown),
            child: Transform.scale(
              scale: scale.clamp(0.2, 1.4),
              alignment: alignment,
              child: child,
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// 全局液态玻璃通透度：设置页可拖动 0%（最厚/不透明）~ 100%（最通透），
/// 默认 50% 保持 AweGlassStyle 的原始参数；通过 prism_ui 的 LiquidGlassTuning
/// 直接作用到所有 LiquidGlass 层，无需逐页重建。
abstract final class AweGlassTuning {
  static final ValueNotifier<double> transparency = ValueNotifier<double>(0.5);
  static bool _bound = false;

  static void bind() {
    if (_bound) return;
    _bound = true;
    transparency.addListener(_apply);
    _apply();
  }

  static void setTransparency(double value) {
    final next = value.clamp(0.0, 1.0);
    if (next != transparency.value) {
      transparency.value = next;
    }
  }

  static void _apply() {
    // 以当前最通透效果作为 100%（最右端）基准，向左拖动逐步加重不透明度、
    // 对比度与雾面模糊（haze / hazeBlur / blur），在亮白视频上也能保持清晰可读。
    final t = transparency.value.clamp(0.0, 1.0);
    final solid = 1.0 - t;
    LiquidGlassTuning.instance.configure(
      tint: 1.0 + solid * 1.15,
      haze: 1.0 + solid * 1.10,
      contrast: 1.0 + solid * 0.90,
      hazeFloor: solid * 0.85,
      hazeBlur: solid * 18.0,
      blur: 1.0 + solid * 1.35,
    );
  }
}

/// 全项目唯一液态玻璃材质来源：以视频进度条（GlassBar）的
/// `LiquidGlassStyle.regular(scheme)` 为基准，所有玻璃容器（胶囊/按钮/面板/
/// 横幅/轮盘/档位条/弹幕条）都使用同一套 tint/contrast/saturation/rim/
/// refraction/bevel 参数，形状与圆角按用途保留；通透度由 [AweGlassTuning]
/// 通过 prism 的 `LiquidGlassTuning` 全局统一调节。
abstract final class AweGlassStyle {
  /// Prism 的 regular 光学结构保持不变，只降低固定色膜的覆盖量，并在深色主题
  /// 把底色轻微向中性白提亮。这样折射仍来自实时视频/页面内容，不再被深色
  /// surfaceContainer 色膜压成一块灰黑面板。
  static LiquidGlassStyle regular(ColorScheme scheme) {
    final base = LiquidGlassStyle.regular(scheme);
    final dark = scheme.brightness == Brightness.dark;
    // 加入中性微灰衬底与清晰边缘高光，避免在纯白视频画面上白底白字完全隐形。
    final tint = dark
        ? Color.lerp(base.tint, const Color(0xFF141820), 0.65)!
            .withValues(alpha: 0.26)
        : const Color(0xFFE9EDF3).withValues(alpha: 0.30);
    return base.copyWith(
      tint: tint,
      contrast: base.contrast * 0.28,
      saturation: dark ? 2.20 : 1.90,
      brightness: dark ? 1.06 : 1.02,
      rim: 0.42,
      rimAdded: 0.52,
      hairline: 0.28,
    );
  }

  /// FlClash 底栏使用 Prism 的 pill 光学路径（haze + 柔化采样），而非 regular。
  /// 保留 Prism 的 hazeBlur / refraction / bevel，只减轻 tint，使视频纹理更明显。
  static LiquidGlassStyle pill(ColorScheme scheme) {
    final base = LiquidGlassStyle.pill(scheme);
    final dark = scheme.brightness == Brightness.dark;
    final tint = dark
        ? Color.lerp(base.tint, const Color(0xFFFFFFFF), 0.84)!
            .withValues(alpha: 0.225)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.235);
    return base.copyWith(
      tint: tint,
      contrast: base.contrast * 0.18,
      // FlClash uses Prism's pill optical path. On moving video, a slightly
      // lighter haze preserves the sampled picture and keeps the dock airy.
      haze: 0.50,
      hazeBlur: 15.6,
      saturation: dark ? 1.96 : 2.05,
      brightness: dark ? 1.18 : 1.10,
      rim: 0.39,
      rimAdded: 0.47,
    );
  }
}

/// 对齐 FlClash status_badge.dart:52 的 LiquidGlassStyle.lerp 平滑插值包装
class AweGlassStyleTween extends ImplicitlyAnimatedWidget {
  AweGlassStyleTween({
    super.key,
    required this.style,
    required this.borderRadius,
    this.pressed = false,
    this.glow,
    this.shadows = const [],
    required this.child,
  }) : super(
         duration: const Duration(milliseconds: 240),
         curve: _glassPressCurve,
       );

  static final Curve _glassPressCurve = AweMotion.clampedSpringCurve(
    AweMotion.snappy,
    seconds: 0.24,
  );

  final LiquidGlassStyle style;
  final BorderRadius borderRadius;
  final bool pressed;
  final LiquidGlassGlow? glow;
  final List<BoxShadow> shadows;
  final Widget child;

  @override
  ImplicitlyAnimatedWidgetState<AweGlassStyleTween> createState() =>
      _AweGlassStyleTweenState();
}

class _AweGlassStyleTweenState
    extends AnimatedWidgetBaseState<AweGlassStyleTween> {
  _LiquidGlassStyleTweenObj? _styleTween;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _styleTween =
        visitor(
              _styleTween,
              widget.style,
              (dynamic value) =>
                  _LiquidGlassStyleTweenObj(begin: value as LiquidGlassStyle),
            )
            as _LiquidGlassStyleTweenObj?;
  }

  @override
  Widget build(BuildContext context) {
    final style = _styleTween?.evaluate(animation) ?? widget.style;
    return LiquidGlass(
      style: style,
      borderRadius: widget.borderRadius,
      shadows: widget.shadows,
      pressed: widget.glow == null ? widget.pressed : false,
      glow: widget.glow,
      child: widget.child,
    );
  }
}

class _LiquidGlassStyleTweenObj extends Tween<LiquidGlassStyle> {
  _LiquidGlassStyleTweenObj({super.begin});

  @override
  LiquidGlassStyle lerp(double t) => LiquidGlassStyle.lerp(begin!, end!, t);
}

/// 1:1 封装 prism_ui 的 ElasticPress + LiquidGlass
/// 严格区分两套高光路径（见 prism_ui/lib/liquid_glass.dart:796-827）：
/// - 未传 glow 时走 pressed 触发 _glowIn(120ms)/_glowOut(360ms)
/// - 传了 glow 时走实时触控光晕（pressed 保持 false）
class AweGlassPill extends StatelessWidget {
  const AweGlassPill({
    super.key,
    required this.child,
    this.height = 44,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.borderRadius,
    this.onTap,
    this.elastic = true,
    this.pullPastEdges = true,
    this.maxGrowth = 12,
    this.style,
    this.shadows = const [],
  });

  final Widget child;
  final double? height;
  final EdgeInsetsGeometry padding;
  final BorderRadius? borderRadius;
  final VoidCallback? onTap;
  final bool elastic;
  final bool pullPastEdges;
  final double maxGrowth;
  final LiquidGlassStyle? style;
  final List<BoxShadow> shadows;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final radius = borderRadius ?? BorderRadius.circular((height ?? 44) / 2);

    Widget pane = _PressableGlassPane(
      style: style ?? AweGlassStyle.regular(scheme),
      borderRadius: radius,
      shadows: shadows,
      onTap: onTap,
      child: SizedBox(
        height: height,
        child: Padding(
          padding: padding,
          child: Center(widthFactor: 1.0, child: child),
        ),
      ),
    );

    if (elastic) {
      return ElasticPress(
        pullPastEdges: pullPastEdges,
        maxGrowth: maxGrowth,
        child: pane,
      );
    }
    return pane;
  }
}

class _PressableGlassPane extends StatefulWidget {
  const _PressableGlassPane({
    required this.style,
    required this.borderRadius,
    required this.shadows,
    this.onTap,
    required this.child,
  });

  final LiquidGlassStyle style;
  final BorderRadius borderRadius;
  final List<BoxShadow> shadows;
  final VoidCallback? onTap;
  final Widget child;

  @override
  State<_PressableGlassPane> createState() => _PressableGlassPaneState();
}

class _PressableGlassPaneState extends State<_PressableGlassPane> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final pane = AweGlassStyleTween(
      style: widget.style,
      borderRadius: widget.borderRadius,
      shadows: widget.shadows,
      pressed: _pressed,
      child: widget.child,
    );
    if (widget.onTap == null) return pane;
    return PressRegion(
      onTap: widget.onTap,
      onPressChange: (pressed) {
        if (_pressed != pressed && mounted) {
          setState(() => _pressed = pressed);
        }
      },
      child: pane,
    );
  }
}

/// 1:1 封装 prism_ui 的 LiquidGlass.regular（仅用于 GlassBar、SearchField 等原版确有玻璃的容器）
class AweGlassSurface extends StatelessWidget {
  const AweGlassSurface({
    super.key,
    required this.child,
    required this.borderRadius,
    this.pressed = false,
    this.glow,
    this.shadows = const [],
    this.tintColor,
    this.styleOverride,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool pressed;
  final LiquidGlassGlow? glow;
  final List<BoxShadow> shadows;
  final Color? tintColor;
  final LiquidGlassStyle? styleOverride;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return AweGlassStyleTween(
      style: styleOverride ?? AweGlassStyle.regular(scheme),
      borderRadius: borderRadius,
      shadows: shadows,
      pressed: pressed,
      glow: glow,
      child: child,
    );
  }
}

/// 1:1 封装 prism_ui 的 LiquidGlass.banner（全局顶部 Toast）
class AweGlassBanner extends StatelessWidget {
  const AweGlassBanner({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return LiquidGlass(
      style: AweGlassStyle.regular(scheme),
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding:
            padding ?? const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: child,
      ),
    );
  }
}

/// Prism-owned press state and elastic response for a glass control.
class AweElasticControl extends StatefulWidget {
  const AweElasticControl({
    super.key,
    required this.builder,
    this.onTap,
    this.pullPastEdges = true,
    this.maxGrowth = 14,
  });

  final Widget Function(
    BuildContext context,
    bool pressed,
    LiquidGlassGlow? glow,
  )
  builder;
  final VoidCallback? onTap;
  final bool pullPastEdges;
  final double maxGrowth;

  @override
  State<AweElasticControl> createState() => _AweElasticControlState();
}

class _AweElasticControlState extends State<AweElasticControl> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return ElasticPress(
      pullPastEdges: widget.pullPastEdges,
      maxGrowth: widget.maxGrowth,
      child: PressRegion(
        onTap: widget.onTap ?? () {},
        onPressChange: (pressed) {
          if (_pressed != pressed && mounted) {
            setState(() => _pressed = pressed);
          }
        },
        child: Builder(
          builder: (context) => widget.builder(context, _pressed, null),
        ),
      ),
    );
  }
}

/// 液态玻璃拖动条：轨道与按压抬起的透镜滑块均使用 prism_ui LiquidGlass，
/// 替代纯平面 Slider，保持全应用视觉材质统一。
class AweGlassSlider extends StatefulWidget {
  const AweGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.height = 34.0,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final double height;

  @override
  State<AweGlassSlider> createState() => _AweGlassSliderState();
}

class _AweGlassSliderState extends State<AweGlassSlider> {
  bool _dragging = false;
  double? _dragValue;
  int? _lastDivision;

  bool get _enabled => widget.onChanged != null;
  double get _range => widget.max - widget.min;

  double get _normalized {
    if (_range <= 0) return 0;
    return (((_dragValue ?? widget.value) - widget.min) / _range).clamp(0.0, 1.0);
  }

  double _snap(double rawFraction) {
    final clamped = rawFraction.clamp(0.0, 1.0);
    final div = widget.divisions;
    final frac = div == null ? clamped : (clamped * div).round() / div;
    if (div != null) {
      final idx = (clamped * div).round();
      if (_lastDivision != null && _lastDivision != idx) {
        HapticFeedback.selectionClick();
      }
      _lastDivision = idx;
    }
    return widget.min + frac * _range;
  }

  void _updateAt(Offset local, double width, double thumbW) {
    final usable = (width - thumbW).clamp(1.0, double.infinity);
    final frac = (local.dx - thumbW * 0.5) / usable;
    final next = _snap(frac);
    setState(() => _dragValue = next);
    widget.onChanged?.call(next);
  }

  void _endDrag() {
    final finalVal = _dragValue;
    setState(() {
      _dragging = false;
      _dragValue = null;
      _lastDivision = null;
    });
    if (finalVal != null) widget.onChangeEnd?.call(finalVal);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final dark = scheme.brightness == Brightness.dark;
    final norm = _normalized;
    final accent = scheme.primary;
    return Opacity(
      opacity: _enabled ? 1.0 : 0.45,
      child: SizedBox(
        height: widget.height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 120.0;
            const double trackH = 12.0;
            final double thumbW = _dragging ? 34.0 : 28.0;
            final double thumbH = _dragging ? 24.0 : 20.0;
            final double baseThumbW = 28.0;
            final usable = (width - baseThumbW).clamp(1.0, double.infinity);
            final centerX = baseThumbW * 0.5 + norm * usable;
            final activeW = centerX.clamp(trackH, width);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: _enabled
                  ? (d) {
                      setState(() => _dragging = true);
                      _updateAt(d.localPosition, width, baseThumbW);
                    }
                  : null,
              onHorizontalDragUpdate: _enabled
                  ? (d) => _updateAt(d.localPosition, width, baseThumbW)
                  : null,
              onHorizontalDragEnd: _enabled ? (_) => _endDrag() : null,
              onHorizontalDragCancel: _enabled ? _endDrag : null,
              onTapDown: _enabled
                  ? (d) {
                      setState(() => _dragging = true);
                      _updateAt(d.localPosition, width, baseThumbW);
                    }
                  : null,
              onTapUp: _enabled ? (_) => _endDrag() : null,
              onTapCancel: _enabled ? _endDrag : null,
              child: Stack(
                alignment: Alignment.centerLeft,
                clipBehavior: Clip.none,
                children: [
                  // 液态玻璃轨道
                  LiquidGlass(
                    style: AweGlassStyle.regular(scheme),
                    borderRadius: BorderRadius.circular(trackH),
                    child: SizedBox(
                      width: width,
                      height: trackH,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: activeW,
                          height: trackH,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(trackH),
                            color: accent.withValues(alpha: dark ? 0.62 : 0.72),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 按压抬起的液态玻璃滑块胶囊
                  Positioned(
                    left: (centerX - thumbW * 0.5).clamp(-3.0, width - thumbW + 3.0),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: thumbW,
                      height: thumbH,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(thumbH),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF000000).withValues(alpha: _dragging ? 0.28 : 0.18),
                            blurRadius: _dragging ? 10 : 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: LiquidGlass(
                        style: AweGlassStyle.regular(scheme).copyWith(
                          tint: (dark ? const Color(0xFFFFFFFF) : const Color(0xFFFFFFFF))
                              .withValues(alpha: _dragging ? 0.36 : 0.58),
                          rim: 0.55,
                          rimAdded: 0.62,
                        ),
                        borderRadius: BorderRadius.circular(thumbH),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
