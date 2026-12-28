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

  /// 来自 navigation_dock.dart: _pressSpring (弹性按压)
  static final SpringDescription press = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 311,
    ratio: 0.593,
  );

  /// 来自 navigation_dock.dart: _trackSpring (跟手拖拽)
  static final SpringDescription track = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 120),
  );

  /// 来自 navigation_dock.dart: _liftSpring (抬起放大)
  static final SpringDescription lift = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 250),
  );

  /// 来自 navigation_dock.dart: _travelSpring (胶囊位移)
  static final SpringDescription travel = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 400),
    bounce: 0.15,
  );

  /// 来自 page_transition.dart: _pushSpring (路由推入)
  static final SpringDescription push = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 300),
  );

  /// 图集翻页跳转（gallery_view animateToPage）
  static final SpringDescription snappy =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 220),
        bounce: 0.1,
      );

  static const Duration tabDuration = fadeTabDuration; // 220ms
  static const Curve tabCurve = fadeTabCurve;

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

/// 对齐 FlClash status_badge.dart:52 的 LiquidGlassStyle.lerp 平滑插值包装
class AweGlassStyleTween extends ImplicitlyAnimatedWidget {
  const AweGlassStyleTween({
    super.key,
    required this.style,
    required this.borderRadius,
    this.steadyFrost = false,
    this.pressed = false,
    this.glow,
    this.shadows = const [],
    super.duration = const Duration(milliseconds: 240),
    super.curve = Curves.easeOutCubic,
    required this.child,
  });

  final LiquidGlassStyle style;
  final BorderRadius borderRadius;
  final bool steadyFrost;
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
      steadyFrost: widget.steadyFrost,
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
    this.steadyFrost = false,
    this.tintColor,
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
  final bool steadyFrost;
  final Color? tintColor;
  final LiquidGlassStyle? style;
  final List<BoxShadow> shadows;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final radius = borderRadius ?? BorderRadius.circular((height ?? 44) / 2);
    final resolvedStyle = style ??
        (tintColor != null
            ? LiquidGlassStyle.tinted(scheme, tintColor!)
            : LiquidGlassStyle.pill(scheme));

    Widget pane = _PressableGlassPane(
      style: resolvedStyle,
      borderRadius: radius,
      shadows: shadows,
      steadyFrost: steadyFrost,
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
    required this.steadyFrost,
    this.onTap,
    required this.child,
  });

  final LiquidGlassStyle style;
  final BorderRadius borderRadius;
  final List<BoxShadow> shadows;
  final bool steadyFrost;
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
      steadyFrost: widget.steadyFrost,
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
    this.steadyFrost = false,
    this.pressed = false,
    this.glow,
    this.shadows = const [],
    this.tintColor,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool steadyFrost;
  final bool pressed;
  final LiquidGlassGlow? glow;
  final List<BoxShadow> shadows;
  final Color? tintColor;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final style = tintColor != null
        ? LiquidGlassStyle.tinted(scheme, tintColor!)
        : LiquidGlassStyle.regular(scheme);
    return AweGlassStyleTween(
      style: style,
      borderRadius: borderRadius,
      shadows: shadows,
      pressed: pressed,
      glow: glow,
      steadyFrost: steadyFrost,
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

/// 1:1 封装 prism_ui 的 GooSurface（仅用于紧邻且需要按压黏连融合的胶囊按钮组）
class AweGooPillRow extends StatelessWidget {
  const AweGooPillRow({
    super.key,
    required this.children,
    this.spacing = 8,
    this.color,
    this.useGlass = true,
  });

  final List<Widget> children;
  final double spacing;
  final Color? color;
  final bool useGlass;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final glassOn = useGlass && LiquidGlassScope.of(context);
    return GooSurface(
      glass: glassOn ? LiquidGlassStyle.pill(scheme) : null,
      color: color ??
          (scheme.brightness == Brightness.dark
              ? const Color(0x99252836)
              : const Color(0x80FFFFFF)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: spacing),
            // 对齐 prism_ui/lib/button.dart:98 与 goo.dart:86：
            // ElasticPress 必须包裹在 GooPane 外层，GooPane 才能 followPresses 让整块液态玻璃跟着拉伸融合
            ElasticPress(
              maxGrowth: 10,
              child: GooPane(
                child: children[i],
              ),
            ),
          ],
        ],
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
