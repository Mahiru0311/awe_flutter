// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 1:1 复刻 Awe/Feed/WatchScreen.swift + PostPanel.swift：
/// - 不再使用脱离 GlassBar 的不透明底部弹窗路由（SnapSheetRoute），
///   而是直接挂在 WatchScreen 的同一个 AweGlassHost Stack 中；
/// - 打开时直接从底部 GlassBar（bottom: bottomPad + 14, left/right: 14, h: 54, r: 27）
///   原地液态玻璃弹簧长高至 62% 屏高（r: 32），并共享单次离屏捕获实时折射背后视频；
/// - 拖动手柄上拉可展开到 90%，下拉回缩回 GlassBar 收起；点击上方暗幕同样收起。
class PostPanelOverlay extends StatefulWidget {
  const PostPanelOverlay({
    super.key,
    required this.visible,
    required this.post,
    required this.bottomPad,
    required this.onClose,
  });

  final bool visible;
  final Post post;
  final double bottomPad;
  final VoidCallback onClose;

  @override
  State<PostPanelOverlay> createState() => _PostPanelOverlayState();
}

class _PostPanelOverlayState extends State<PostPanelOverlay>
    with SingleTickerProviderStateMixin {
  /// 0 = 折叠回 GlassBar，1 = 62% 半屏停靠，2 = 90% 展开（通过 _fraction 插值）
  double _targetFraction = 0.62;
  double? _dragFraction;

  late final AnimationController _openCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    reverseDuration: const Duration(milliseconds: 280),
  );

  @override
  void initState() {
    super.initState();
    if (widget.visible) {
      _openCtrl.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(PostPanelOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _targetFraction = 0.62;
      _dragFraction = null;
      _openCtrl.forward();
    } else if (!widget.visible && oldWidget.visible) {
      _dragFraction = null;
      _openCtrl.reverse();
    }
  }

  @override
  void dispose() {
    _openCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    final darkScheme = ColorScheme.of(context);
    final closedBottom = widget.bottomPad + 14;
    const closedHeight = 54.0;
    const closedRadius = 27.0;
    const openRadius = 32.0;

    return AnimatedBuilder(
      animation: _openCtrl,
      builder: (context, _) {
        final rawT = _openCtrl.value;
        if (rawT <= 0.001 && !widget.visible) {
          return const SizedBox.shrink();
        }
        final curvedT = widget.visible
            ? AweMotion.springCurve(AweMotion.travel).transform(rawT)
            : Curves.easeInCubic.transform(rawT);
        final t = curvedT.clamp(0.0, 1.08);
        final alpha = rawT.clamp(0.0, 1.0);

        final activeFraction = (_dragFraction ?? _targetFraction).clamp(0.20, 0.92);
        final openHeight = (screenH * activeFraction).clamp(closedHeight, screenH - 48);
        final height = closedHeight + (openHeight - closedHeight) * t;
        final bottom = closedBottom * (1.0 - alpha.clamp(0.0, 1.0)) +
            (widget.bottomPad + 8) * alpha.clamp(0.0, 1.0);
        final radius = closedRadius + (openRadius - closedRadius) * alpha;
        final hInset = 14.0 - 6.0 * alpha;

        return Stack(
          fit: StackFit.expand,
          children: [
            // 轻暗幕（对齐 WatchScreen.swift:204 quietSheet(dim: 0.28)），保持背后视频通透可见
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                child: ColoredBox(
                  color: Color.fromRGBO(0, 0, 0, 0.28 * alpha),
                ),
              ),
            ),
            // 从底部 GlassBar 原地长出的液态玻璃评论面板
            Positioned(
              left: hInset,
              right: hInset,
              bottom: bottom,
              height: height,
              child: Opacity(
                opacity: alpha,
                child: LiquidGlass(
                  style: LiquidGlassStyle.menu(darkScheme),
                  borderRadius: BorderRadius.circular(radius),
                  steadyFrost: true,
                  child: Column(
                    children: [
                      // 顶部拖拽手柄：上拉展开至 90%，下拉回缩回 GlassBar 收起
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (d) {
                          final delta = -(d.primaryDelta ?? 0) / screenH;
                          setState(() {
                            _dragFraction =
                                ((_dragFraction ?? _targetFraction) + delta)
                                    .clamp(0.18, 0.92);
                          });
                        },
                        onVerticalDragEnd: (d) {
                          final v = d.primaryVelocity ?? 0;
                          final f = _dragFraction ?? _targetFraction;
                          if (v > 650 || f < 0.42) {
                            HapticFeedback.lightImpact();
                            setState(() => _dragFraction = null);
                            widget.onClose();
                          } else if (v < -500 || f > 0.76) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _targetFraction = 0.90;
                              _dragFraction = null;
                            });
                          } else {
                            setState(() {
                              _targetFraction = 0.62;
                              _dragFraction = null;
                            });
                          }
                        },
                        child: SizedBox(
                          height: 28,
                          width: double.infinity,
                          child: Center(
                            child: Container(
                              width: 38,
                              height: 4.5,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.34),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: PostPanelContent(post: widget.post),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class PostPanelContent extends StatelessWidget {
  const PostPanelContent({
    super.key,
    required this.post,
    this.scrollController,
  });

  final Post post;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    const comments = [
      ('林檎', '这个液态玻璃折射太通透了，安卓端用 prism_ui 真的稳。', '12分钟前', '128'),
      ('Kira', '评论区现在直接从底部胶囊原地长出来，和背后视频融在一起。', '38分钟前', '64'),
      ('阿泽', '期待第二步把硬解播放器和缓存接进去！', '1小时前', '41'),
      ('Momo', '手势跟手程度比普通底部弹窗强太多了。', '2小时前', '29'),
    ];

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: post.author.avatarColor,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                post.author.name.characters.first,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    post.author.name,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${post.publishedLabel} · ${post.place}',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: AweColors.brand,
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Text(
                  '关注',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          post.words,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 15,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '评论 (${comments.length})',
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        for (final c in comments)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    c.$1.characters.first,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            c.$1,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            c.$3,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        c.$2,
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 13.5,
                          height: 1.38,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  c.$4,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
