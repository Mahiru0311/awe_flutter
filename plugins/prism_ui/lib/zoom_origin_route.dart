import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/navigator.dart';

/// iOS 27 zoom 转场的「从源胶囊放大 / 缩回胶囊」版本：
/// 用于主播放页（AppRoute.feed）相对首页卡片墙（根路由）的进出场，
/// 对齐 iOS `matchedTransitionSource(id: "pill")` + `navigationTransition(.zoom(sourceID: "pill"))`。
///
/// 与 [CardPageRoute] 共用同一套 CardRouteMixin 弹簧、返回手势与路由语义，
/// 只把转场换成「圆角胶囊 ⇄ 全屏」：
/// - 打开：页面从胶囊矩形按宽比放大到全屏，圆角由胶囊半径收拢到 0；
/// - 关闭（返回键 / 右滑返回 / 首页工具）：反向缩回胶囊位置；
/// - 页面内容在前 65% 行程淡入，底色在前 32% 行程补实，避免起始帧黑闪。
///
/// [instant] 为 true 时首个路由不播打开动画（对齐 iOS 启动时 path 直接为 [.feed]），
/// 但关闭仍会缩回胶囊。
class ZoomOriginPageRoute<T> extends CardPageRoute<T> {
  ZoomOriginPageRoute({
    required super.builder,
    super.settings,
    this.origin,
    this.pillRectOf,
    this.fill,
    this.instant = false,
  });

  /// 推入时的源矩形（点胶囊那一刻量到的胶囊位置）；为空时用 [pillRectOf] 实时解析。
  final Rect? origin;

  /// 实时解析底部「回到刚才的视频」胶囊在屏幕坐标系里的矩形（关闭时缩回它）。
  final Rect? Function()? pillRectOf;

  /// 放大卡片底色，默认与播放页一致的深色。
  final Color? fill;

  /// 是否跳过打开动画（仅首个 feed 路由使用）。
  final bool instant;

  /// 胶囊缩放转场时，底层卡片墙保持原地不动，不做 iOS 卡片推入的横向视差滑动，
  /// 避免进出场时列表页明显「向右滑一下」的附着感。
  @override
  bool get slidesCoveredPage => false;

  /// 返回列表比进入播放页更细腻：稍长的收拢弹簧让页面内容与圆角裁切
  /// 一起走完整行程，不在最后三分之一突然缩掉。
  @override
  SpringDescription get closeSpring =>
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 430),
        bounce: 0.08,
      );

  @override
  double get closeLaunchSpeed => 7.0;

  @override
  TickerFuture didPush() {
    final result = super.didPush();
    if (instant) {
      // value setter 会停掉弹簧并直接落到 1.0，首帧即为完整播放页
      controller!.value = 1.0;
    }
    return result;
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return dragBackDetector(
      _ZoomOriginTransition(
        originOf: () => pillRectOf?.call() ?? origin,
        fill: fill ?? const Color(0xFF0B0C10),
        animation: animation,
        child: child,
      ),
    );
  }
}

class _ZoomOriginTransition extends StatelessWidget {
  const _ZoomOriginTransition({
    required this.originOf,
    required this.animation,
    required this.fill,
    required this.child,
  });

  final Rect? Function() originOf;
  final Animation<double> animation;
  final Color fill;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final screen = Offset.zero & size;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // 胶囊的兜底矩形（与首页底部胶囊同位置：底部居中、高 48、最大宽 240）
    final fallback = Rect.fromCenter(
      center: Offset(size.width / 2, size.height - bottomInset - 18 - 24),
      width: math.min(232.0, size.width * 0.58),
      height: 48,
    );
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, page) {
        final t = animation.value.clamp(0.0, 1.0);
        final origin = originOf() ?? fallback;
        // 整页按矩形逐边收拢/展开：关闭时顶边一路向下落到胶囊顶边、
        // 打开时从胶囊顶边向上撑满全屏（「从上往下缩小、从下往上展开」），
        // 终点与底部胶囊矩形完全重合，不再出现落点偏高/沉到屏幕外的问题。
        final rect = Rect.lerp(origin, screen, t)!;
        final sx = size.width <= 0 ? 1.0 : rect.width / size.width;
        final sy = size.height <= 0 ? 1.0 : rect.height / size.height;
        // 映射整页到 rect：水平锚定 rect 左边、垂直锚定 rect 底边，
        // 所以底边先贴住胶囊底边不动，顶边随 t 升降。
        final dx = rect.left;
        final dy = rect.bottom - size.height * sy;
        final startRadius = math.min(origin.height / 2, 26.0);
        final radius = lerpDouble(startRadius, 0.0, t)!;
        // 内容透明度覆盖完整转场行程。旧逻辑在 t < 0.65 时就归零，
        // pop 时页面内容会先消失，剩余大段只剩空色块缩回列表，视觉上像动画中断。
        final content = Curves.easeInOutCubic.transform(t);
        final plate = Curves.easeOutCubic.transform((t / 0.28).clamp(0.0, 1.0));
        final transform = Matrix4.identity()
          ..translate(dx, dy)
          ..scale(sx, sy, 1.0);
        return ClipPath(
          clipper: _ZoomCardClipper(rect, radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fromRect(
                rect: rect,
                child: ColoredBox(color: fill.withValues(alpha: plate)),
              ),
              Transform(
                transform: transform,
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: Opacity(opacity: content, child: page),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ZoomCardClipper extends CustomClipper<Path> {
  const _ZoomCardClipper(this.rect, this.radius);

  final Rect rect;
  final double radius;

  @override
  Path getClip(Size size) =>
      Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));

  @override
  bool shouldReclip(_ZoomCardClipper oldClipper) =>
      oldClipper.rect != rect || oldClipper.radius != radius;
}
