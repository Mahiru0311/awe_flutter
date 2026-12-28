// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../core/app_feed.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_avatar.dart';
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
                child: CustomPaint(
                  foregroundPainter: _GlassRimPainter(
                    rim: LiquidGlassRim.menu(darkScheme),
                    radius: radius,
                  ),
                  child: LiquidGlass(
                    style: LiquidGlassStyle.menu(darkScheme),
                    borderRadius: BorderRadius.circular(radius),
                    steadyFrost: true,
                    child: Stack(
                      children: [
                        // 评论区全高滚动，直接穿过底部悬浮的三件套液态玻璃之下
                        Positioned.fill(
                          child: PostPanelContent(
                            post: widget.post,
                            liked: widget.liked,
                            onToggleLike: widget.onToggleLike,
                          ),
                        ),
                        // 顶部拖拽手柄：上拉展开到 90%，下拉回缩回 GlassBar 收起
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: GestureDetector(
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
                        ),
                        // 1:1 复刻 Awe/Shared/Composer.swift:47-81：
                        // 底部三件套（图片圆钮 / 说点什么胶囊 / 表情圆钮）各自是独立悬浮液态玻璃，
                        // 直接浮在滚动的评论内容之上，不再是一整层实底！
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 10,
                          child: _CommentInputBar(post: widget.post),
                        ),
                      ],
                    ),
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
  int _likePokes = 0;
  int _starPokes = 0;
  final Set<String> _likedComments = {};
  List<CommentItem> _comments = const [];
  bool _loadingComments = false;
  String? _commentsError;
  String? _loadedPostId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureCommentsLoaded();
  }

  @override
  void didUpdateWidget(PostPanelContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id) {
      _loadedPostId = null;
      _comments = const [];
      _commentsError = null;
      _ensureCommentsLoaded();
    }
  }

  Future<void> _ensureCommentsLoaded() async {
    final post = widget.post;
    if (!post.isReal || _loadedPostId == post.id || _loadingComments) return;
    _loadedPostId = post.id;
    setState(() {
      _loadingComments = true;
      _commentsError = null;
    });
    try {
      final page = await RouterScope.of(context).bridge.fetchComments(post.id);
      if (!mounted || widget.post.id != post.id) return;
      setState(() {
        _comments = page.items;
        _loadingComments = false;
      });
    } catch (e) {
      if (!mounted || widget.post.id != post.id) return;
      setState(() {
        _commentsError = '$e';
        _loadingComments = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final post = widget.post;
    final collected = router.isCollected(post);

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 76),
      children: [
        // 作者头部行
        Row(
          children: [
            AweAvatar(author: post.author, size: 40),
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
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.lightImpact();
                router.toggleFollow(post.author);
              },
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: router.isFollowed(post.author)
                      ? Colors.white.withValues(alpha: 0.10)
                      : AweColors.brand,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
                  child: Text(
                    router.isFollowed(post.author) ? '已关注' : '关注',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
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
              label: post.collectsLabel,
              active: collected,
              activeColor: const Color(0xFFFBBF24),
              bounceValue: _starPokes,
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() => _starPokes++);
                router.toggleCollect(post);
              },
            ),
            const SizedBox(width: 24),
            _ActionItem(
              glyph: AweGlyphs.share,
              label: post.sharesLabel,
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
          '${post.commentsLabel} 条评论',
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        if (_loadingComments)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                '正在加载真实评论…',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
            ),
          )
        else if (_commentsError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
            child: Column(
              children: [
                Text(
                  '评论加载失败：$_commentsError',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                ),
                const SizedBox(height: 10),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    _loadedPostId = null;
                    _ensureCommentsLoaded();
                  },
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                      child: Text(
                        '重试',
                        style: TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (_comments.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                post.isReal ? '暂无评论' : '等待接入真实作品',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
            ),
          )
        else
          for (final c in _comments)
            _CommentRow(
              name: c.name,
              avatarUrl: c.avatarUrl,
              text: c.text,
              meta: c.meta,
              likes: c.likesLabel,
              replyCount: c.replies,
              liked: c.userDigged || _likedComments.contains(c.id),
              onLike: () async {
                HapticFeedback.selectionClick();
                final willLike = !(c.userDigged || _likedComments.contains(c.id));
                setState(() {
                  if (willLike) {
                    _likedComments.add(c.id);
                  } else {
                    _likedComments.remove(c.id);
                  }
                });
                if (!post.isReal) return;
                try {
                  final res = await router.bridge.diggComment(post.id, c.id, like: willLike);
                  if (res.needsLogin) {
                    if (mounted) {
                      setState(() {
                        if (willLike) {
                          _likedComments.remove(c.id);
                        } else {
                          _likedComments.add(c.id);
                        }
                      });
                    }
                    router.showNotice('请先登录抖音');
                    router.open(AppRoute.login);
                  } else if (!res.isOk) {
                    if (mounted) {
                      setState(() {
                        if (willLike) {
                          _likedComments.remove(c.id);
                        } else {
                          _likedComments.add(c.id);
                        }
                      });
                    }
                    router.showNotice(res.message.isEmpty ? '评论点赞失败' : res.message);
                  }
                } catch (_) {
                  if (mounted) {
                    setState(() {
                      if (willLike) {
                        _likedComments.remove(c.id);
                      } else {
                        _likedComments.add(c.id);
                      }
                    });
                  }
                }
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
    this.avatarUrl,
    required this.text,
    required this.meta,
    required this.likes,
    required this.replyCount,
    required this.liked,
    required this.onLike,
  });

  final String name;
  final String? avatarUrl;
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
          ClipOval(
            child: SizedBox(
              width: 32,
              height: 32,
              child: (avatarUrl != null && avatarUrl!.isNotEmpty)
                  ? Image.network(
                      avatarUrl!,
                      fit: BoxFit.cover,
                      headers: AppFeed.mediaHeaders,
                      errorBuilder: (_, __, ___) => _commentInitial(name),
                    )
                  : _commentInitial(name),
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

Widget _commentInitial(String name) => Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        name.isNotEmpty ? name.characters.first : 'U',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

class _GlassRimPainter extends CustomPainter {
  const _GlassRimPainter({required this.rim, required this.radius});

  final LiquidGlassRim rim;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    rim.paintLine(canvas, Offset.zero & size, radius);
  }

  @override
  bool shouldRepaint(_GlassRimPainter oldDelegate) =>
      oldDelegate.rim != rim || oldDelegate.radius != radius;
}

/// 1:1 复刻 Awe/Shared/Composer.swift:47-81 + iOS 图三：
/// 底部三件套（图片圆钮 / 「说点什么」胶囊含 @ / 表情圆钮）全部采用独立 LiquidGlass 悬浮在评论之上，
/// 没有任何底部整层实底！
class _CommentInputBar extends StatefulWidget {
  const _CommentInputBar({required this.post});
  final Post post;

  @override
  State<_CommentInputBar> createState() => _CommentInputBarState();
}

class _CommentInputBarState extends State<_CommentInputBar> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onText);
  }

  void _onText() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onText);
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    final router = RouterScope.of(context);
    if (!widget.post.isReal) {
      router.showNotice('请等待真实作品加载完成');
      return;
    }
    setState(() => _sending = true);
    try {
      final res = await router.bridge.publishComment(widget.post.id, text);
      if (!mounted) return;
      if (res.needsLogin) {
        router.showNotice('请先登录抖音');
        router.open(AppRoute.login);
      } else if (res.isOk) {
        _ctrl.clear();
        _focus.unfocus();
        HapticFeedback.lightImpact();
        router.showNotice('评论已发送');
      } else {
        router.showNotice(res.message.isEmpty ? '发送失败' : res.message);
      }
    } catch (e) {
      if (mounted) router.showNotice('发送失败：$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final darkScheme = ColorScheme.of(context);
    final pillStyle = LiquidGlassStyle.pill(darkScheme);
    final hasText = _ctrl.text.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: LiquidGlassGroup(
        child: Row(
          children: [
            LiquidGlass(
              style: pillStyle,
              borderRadius: BorderRadius.circular(22),
              steadyFrost: true,
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: GlyphIcon(
                    AweGlyphs.photo,
                    size: 19,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: LiquidGlass(
                style: pillStyle,
                borderRadius: BorderRadius.circular(22),
                steadyFrost: true,
                child: SizedBox(
                  height: 44,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              if (_ctrl.text.isEmpty)
                                Text(
                                  '说点什么',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.58),
                                    fontSize: 14.5,
                                  ),
                                ),
                              EditableText(
                                controller: _ctrl,
                                focusNode: _focus,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14.5,
                                ),
                                cursorColor: AweColors.brand,
                                backgroundCursorColor: Colors.white,
                                onSubmitted: (_) => _send(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (hasText)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _send,
                            child: GlyphIcon(
                              AweGlyphs.arrowUp,
                              size: 18,
                              color: _sending
                                  ? Colors.white.withValues(alpha: 0.45)
                                  : AweColors.brand,
                            ),
                          )
                        else
                          GlyphIcon(
                            AweGlyphs.at,
                            size: 18,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            LiquidGlass(
              style: pillStyle,
              borderRadius: BorderRadius.circular(22),
              steadyFrost: true,
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: GlyphIcon(
                    AweGlyphs.smile,
                    size: 20,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
