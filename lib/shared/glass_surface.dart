// SPDX-License-Identifier: GPL-3.0-only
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
  static final SpringDescription travel = SpringDescription.withDurationAndBounce(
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
  static final SpringDescription snappy = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 220),
    bounce: 0.1,
  );

  static Curve springCurve(SpringDescription spring, {double seconds = 0.42}) =>
      SpringCurve(spring, seconds: seconds);

  static double pulse(double time, {double peak = 0.35, double sharpness = 4.0}) =>
      riseAndFall(time, peak, sharpness);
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
      curve: Curves.easeOutCubic,
      builder: (context, opacity, child) {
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
    final t = transparency.value.clamp(0.0, 1.0);
    double mix(double solid, double mid, double clear) => t >= 0.5
        ? mid + (clear - mid) * ((t - 0.5) / 0.5)
        : solid + (mid - solid) * (t / 0.5);
    LiquidGlassTuning.instance.configure(
      tint: mix(1.85, 1.0, 0.08),
      haze: mix(1.8, 1.0, 0.08),
      contrast: mix(1.7, 1.0, 0.2),
    );
  }
}

/// Use Prism's own material presets without app-specific shader overrides.
abstract final class AweGlassStyle {
  static LiquidGlassStyle regular(ColorScheme scheme) =>
      LiquidGlassStyle.regular(scheme);

  static LiquidGlassStyle pill(ColorScheme scheme) =>
      LiquidGlassStyle.pill(scheme);
}

/// 对齐 FlClash status_badge.dart:52 的 LiquidGlassStyle.lerp 平滑插值包装
class AweGlassStyleTween extends ImplicitlyAnimatedWidget {
  const AweGlassStyleTween({
    super.key,
    required this.style,
    required this.borderRadius,
    this.pressed = false,
    this.glow,
    this.shadows = const [],
    super.duration = const Duration(milliseconds: 240),
    super.curve = Curves.easeOutCubic,
    required this.child,
  });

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
    _styleTween = visitor(
      _styleTween,
      widget.style,
      (dynamic value) =>
          _LiquidGlassStyleTweenObj(begin: value as LiquidGlassStyle),
    ) as _LiquidGlassStyleTweenObj?;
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
    this.pullPastEdges = false,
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
          child: Center(
            widthFactor: 1.0,
            child: child,
          ),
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
      style: LiquidGlassStyle.banner(scheme),
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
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
    this.pullPastEdges = false,
    this.maxGrowth = 14,
  });

  final Widget Function(
    BuildContext context,
    bool pressed,
    LiquidGlassGlow? glow,
  ) builder;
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
