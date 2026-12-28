// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 1:1 复刻 Awe/Feed/WatchScreen.swift + PostPanel.swift + iOS 实机图三：
/// - 挂载在 WatchScreen 同一个 AweGlassHost Stack 中，直接从底部 GlassBar（h: 54, r: 27）
///   原地使用 AweMotion.travel 弹簧长高到 62% 屏高（r: 32）；
/// - 改用 LiquidGlassFade 代替普通 Opacity，避免裁断 liquid_glass.frag 实时折射；
/// - 完整复刻 iOS 评论区结构：作者行 + 正文 + 点赞/收藏/分享/... 动作条 +
///   评论数与点赞心形 + 底部固定玻璃输入条（图片 / 说点什么 / @ / 表情）。
class PostPanelOverlay extends StatefulWidget {
  const PostPanelOverlay({
    super.key,
    required this.visible,
    required this.post,
    required this.bottomPad,
    required this.onClose,
    required this.liked,
    required this.onToggleLike,
  });

  final bool visible;
  final Post post;
  final double bottomPad;
  final VoidCallback onClose;
  final bool liked;
  final VoidCallback onToggleLike;

  @override
  State<PostPanelOverlay> createState() => _PostPanelOverlayState();
}

class _PostPanelOverlayState extends State<PostPanelOverlay>
    with SingleTickerProviderStateMixin {
  double _targetFraction = 0.64;
  double? _dragFraction;

  late final AnimationController _openCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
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
      _targetFraction = 0.64;
      _dragFraction = null;
      _openCtrl.forward(from: 0.0);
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
        final t = curvedT.clamp(0.0, 1.06);
        // 立刻显形，确保肉眼清晰看到从底部 GlassBar 长高的液态形变
        final panelAlpha = (rawT * 3.8).clamp(0.0, 1.0);
        final dimAlpha = rawT.clamp(0.0, 1.0);

        final activeFraction = (_dragFraction ?? _targetFraction).clamp(0.22, 0.92);
        final openHeight = (screenH * activeFraction).clamp(closedHeight, screenH - 48);
        final height = closedHeight + (openHeight - closedHeight) * t;
        final bottom = closedBottom * (1.0 - dimAlpha) +
            (widget.bottomPad + 8) * dimAlpha;
        final radius = closedRadius + (openRadius - closedRadius) * dimAlpha;
        final hInset = 14.0 - 6.0 * dimAlpha;

        return Stack(
          fit: StackFit.expand,
          children: [
            // 轻暗幕（对齐 WatchScreen.swift:204 quietSheet(dim: 0.28)）
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                child: ColoredBox(
                  color: Color.fromRGBO(0, 0, 0, 0.28 * dimAlpha),
                ),
              ),
            ),
            // 从底部 GlassBar 原地长出的液态玻璃评论面板（使用 LiquidGlassFade 保留折射）
            Positioned(
              left: hInset,
              right: hInset,
              bottom: bottom,
              height: height,
              child: LiquidGlassFade(
                opacity: AlwaysStoppedAnimation(panelAlpha),
                child: LiquidGlass(
                  style: LiquidGlassStyle.menu(darkScheme),
                  borderRadius: BorderRadius.circular(radius),
                  steadyFrost: true,
                  child: Column(
                    children: [
                      // 顶部拖拽手柄：上拉展开到 90%，下拉回缩回 GlassBar 收起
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
                              _targetFraction = 0.64;
                              _dragFraction = null;
                            });
                          }
                        },
                        child: SizedBox(
                          height: 26,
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
                        child: PostPanelContent(
                          post: widget.post,
                          liked: widget.liked,
                          onToggleLike: widget.onToggleLike,
                        ),
                      ),
                      // 底部固定玻璃输入栏（1:1 对齐 iOS 图三）
                      _CommentInputBar(bottomPad: 10),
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

class PostPanelContent extends StatefulWidget {
  const PostPanelContent({
    super.key,
    required this.post,
    this.scrollController,
    this.liked = false,
    this.onToggleLike,
  });

  final Post post;
  final ScrollController? scrollController;
  final bool liked;
  final VoidCallback? onToggleLike;

  @override
  State<PostPanelContent> createState() => _PostPanelContentState();
}

class _PostPanelContentState extends State<PostPanelContent> {
  bool _bookmarked = false;
  int _likePokes = 0;
  int _starPokes = 0;
  final Set<int> _likedComments = {};

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final post = widget.post;
    const comments = [
      ('林檎', '这个液态玻璃折射太通透了，安卓端用 prism_ui 真的稳。', '3天前 · 湖北', '2235', 7),
      ('Kira', '评论区现在直接从底部胶囊原地长出来，和背后视频融在一起。', '2天前 · 广东', '164', 0),
      ('阿泽', '期待第二步把硬解播放器和缓存接进去！', '1天前 · 上海', '41', 2),
      ('Momo', '手势跟手程度比普通底部弹窗强太多了。', '5小时前 · 东京', '29', 0),
    ];

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      children: [
        // 作者头部行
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
            const SizedBox(width: 11),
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
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 15, vertical: 7),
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
        const SizedBox(height: 12),
        Text(
          post.words,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 15,
            height: 1.44,
          ),
        ),
        const SizedBox(height: 14),
        // 1:1 iOS 图三动作行：点赞 / 收藏 / 分享 / ...
        Row(
          children: [
            _ActionItem(
              glyph: AweGlyphs.heart,
              label: post.likesLabel,
              active: widget.liked,
              activeColor: AweColors.brand,
              bounceValue: _likePokes,
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() => _likePokes++);
                widget.onToggleLike?.call();
              },
            ),
            const SizedBox(width: 24),
            _ActionItem(
              glyph: AweGlyphs.star,
              label: '1.3万',
              active: _bookmarked,
              activeColor: const Color(0xFFFBBF24),
              bounceValue: _starPokes,
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _bookmarked = !_bookmarked;
                  _starPokes++;
                });
              },
            ),
            const SizedBox(width: 24),
            _ActionItem(
              glyph: AweGlyphs.share,
              label: '1万',
              onTap: () => HapticFeedback.selectionClick(),
            ),
            const Spacer(),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => HapticFeedback.selectionClick(),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: GlyphIcon(
                  AweGlyphs.more,
                  size: 20,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          '464 条评论',
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        for (int i = 0; i < comments.length; i++)
          _CommentRow(
            name: comments[i].$1,
            text: comments[i].$2,
            meta: comments[i].$3,
            likes: comments[i].$4,
            replyCount: comments[i].$5,
            liked: _likedComments.contains(i),
            onLike: () {
              HapticFeedback.selectionClick();
              setState(() {
                if (_likedComments.contains(i)) {
                  _likedComments.remove(i);
                } else {
                  _likedComments.add(i);
                }
              });
            },
          ),
      ],
    );
  }
}

class _ActionItem extends StatelessWidget {
  const _ActionItem({
    required this.glyph,
    required this.label,
    this.active = false,
    this.activeColor,
    this.bounceValue = 0,
    required this.onTap,
  });

  final Glyph glyph;
  final String label;
  final bool active;
  final Color? activeColor;
  final int bounceValue;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? (activeColor ?? AweColors.brand) : Colors.white;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AweSymbolReplace(
            glyph: glyph,
            size: 19,
            fill: active ? 1 : 0,
            bounceValue: bounceValue,
            color: color,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommentRow extends StatelessWidget {
  const _CommentRow({
    required this.name,
    required this.text,
    required this.meta,
    required this.likes,
    required this.replyCount,
    required this.liked,
    required this.onLike,
  });

  final String name;
  final String text;
  final String meta;
  final String likes;
  final int replyCount;
  final bool liked;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              name.characters.first,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 14,
                    height: 1.38,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$meta  回复',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                    fontSize: 11.5,
                  ),
                ),
                if (replyCount > 0) ...[
                  const SizedBox(height: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '展开 $replyCount 条回复',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.65),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 4),
                      GlyphIcon(
                        AweGlyphs.chevronDown,
                        size: 11,
                        color: Colors.white.withValues(alpha: 0.65),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onLike,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlyphIcon(
                    AweGlyphs.heart,
                    size: 16,
                    fill: liked ? 1 : 0,
                    color: liked
                        ? AweColors.brand
                        : Colors.white.withValues(alpha: 0.62),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    likes,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.62),
                      fontSize: 10.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 1:1 复刻 iOS 图三底部固定输入栏：图片圆钮 + 「说点什么」胶囊（含 @）+ 表情圆钮
class _CommentInputBar extends StatelessWidget {
  const _CommentInputBar({required this.bottomPad});

  final double bottomPad;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 6, 12, bottomPad),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const GlyphIcon(
              AweGlyphs.photos,
              size: 18,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                children: [
                  Text(
                    '说点什么',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.56),
                      fontSize: 14,
                    ),
                  ),
                  const Spacer(),
                  GlyphIcon(
                    AweGlyphs.at,
                    size: 17,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const GlyphIcon(
              AweGlyphs.smile,
              size: 19,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
