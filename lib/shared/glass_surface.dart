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

/// 液态玻璃背景捕获宿主（对应 FlClash home.dart:576 的 LiquidGlassHost）
class AweGlassHost extends StatelessWidget {
  const AweGlassHost({super.key, required this.child, this.forceEnabled});

  final Widget child;
  final bool? forceEnabled;

  @override
  Widget build(BuildContext context) {
    return LiquidGlassHost(
      enabled: forceEnabled ?? LiquidGlassScope.of(context),
      child: child,
    );
  }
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

/// AWE 液态玻璃参数（基于 prism_ui 默认 regular/pill 派生，但更通透、颜色跟随背景）：
/// 之前直接套用 prism 默认值时 contrast 高达 ±0.4、tint 0.48~0.62，会让玻璃在
/// 彩色视频/白底上被“加厚”成不透明黑灰；这里降低 tint 与 contrast、提高饱和度，
/// 让背后的绿色/彩色透进玻璃；浅色（白霜）与深色（中性烟熏，不再带固定蓝调）
/// 分别设计、明确区分。深色 tint 用中性墨黑而不是主题蓝灰，避免视频本身没颜色
/// 时玻璃也反射出固定蓝/绿色。
abstract final class AweGlassStyle {
  static LiquidGlassStyle regular(ColorScheme scheme) {
    final base = LiquidGlassStyle.regular(scheme);
    if (scheme.brightness == Brightness.dark) {
      return base.copyWith(
        tint: const Color(0xFF121317).withValues(alpha: 0.30),
        contrast: -0.05,
        saturation: 1.55,
        brightness: 1.04,
        rim: 0.50,
        rimWidth: 1.3,
        rimTail: 0.25,
        rimFocus: 1,
        rimAdded: 0.46,
      );
    }
    return base.copyWith(
      tint: const Color(0x4DFFFFFF),
      contrast: 0.05,
      saturation: 1.80,
      brightness: 1.02,
      rim: 0.40,
      rimWidth: 1.3,
      rimTail: 0.24,
      hairline: 0.36,
    );
  }

  static LiquidGlassStyle pill(ColorScheme scheme) {
    final base = LiquidGlassStyle.pill(scheme);
    if (scheme.brightness == Brightness.dark) {
      return base.copyWith(
        tint: const Color(0xFF121317).withValues(alpha: 0.26),
        contrast: -0.05,
        haze: 0.44,
        hazeBlur: 11,
        saturation: 1.45,
        brightness: 1.04,
        rim: 0.52,
      );
    }
    return base.copyWith(
      tint: const Color(0x47FFFFFF),
      contrast: 0.05,
      haze: 0.48,
      hazeBlur: 11,
      saturation: 1.80,
      brightness: 1.02,
      hairline: 0.44,
    );
  }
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
      style: style ?? AweGlassStyle.pill(scheme),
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
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap?.call();
      },
      onTapCancel: () => setState(() => _pressed = false),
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

/// 实时触控光晕 + 弹性反馈包装（专用于 GlassBar 等大面积玻璃条）
class AweElasticControl extends StatefulWidget {
  const AweElasticControl({
    super.key,
    required this.builder,
    this.onTap,
    this.pullPastEdges = false,
    this.maxGrowth = 14,
  });

  final Widget Function(BuildContext context, bool pressed, LiquidGlassGlow? glow)
      builder;
  final VoidCallback? onTap;
  final bool pullPastEdges;
  final double maxGrowth;

  @override
  State<AweElasticControl> createState() => _AweElasticControlState();
}

class _AweElasticControlState extends State<AweElasticControl>
    with SingleTickerProviderStateMixin {
  Offset _touchLocal = Offset.zero;
  Offset? _downPos;
  bool _isDown = false;

  late final AnimationController _glowFade = AnimationController(
    vsync: this,
    duration: AweMotion.glassGlowIn,
    reverseDuration: AweMotion.glassGlowOut,
  );

  @override
  void dispose() {
    _glowFade.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent e) {
    _downPos = e.localPosition;
    _touchLocal = e.localPosition;
    _isDown = true;
    _glowFade.forward();
  }

  void _move(PointerMoveEvent e) {
    if (_isDown) {
      setState(() => _touchLocal = e.localPosition);
    }
  }

  void _up(PointerUpEvent e) {
    final start = _downPos;
    _downPos = null;
    _isDown = false;
    _glowFade.reverse();
    if (start != null && (e.localPosition - start).distance < 12) {
      widget.onTap?.call();
    }
  }

  void _cancel(PointerCancelEvent e) {
    _downPos = null;
    _isDown = false;
    _glowFade.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return ElasticPress(
      pullPastEdges: widget.pullPastEdges,
      maxGrowth: widget.maxGrowth,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _cancel,
        child: AnimatedBuilder(
          animation: _glowFade,
          builder: (context, _) {
            final t = Curves.easeOut.transform(_glowFade.value);
            final glow = t > 0.001
                ? LiquidGlassGlow(
                    center: _touchLocal,
                    reach: 34,
                    strength: 0.14 * t,
                    wash: 0.65 * t,
                  )
                : null;
            return widget.builder(context, _isDown, glow);
          },
        ),
      ),
    );
  }
}
