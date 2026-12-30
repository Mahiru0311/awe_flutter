// SPDX-License-Identifier: GPL-3.0-only
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../core/app_feed.dart';
import '../../core/comment_media.dart';
import '../../core/native_bridge.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_avatar.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 1:1 复刻 Awe/Feed/PostPanel.swift + CommentsModel.swift + Composer.swift：
/// - 从底部 GlassBar 原地长出到 62% 屏高（r: 32），再用上拉到 90%，全程 prism 弹簧驱动
///   （放慢到 560ms 的 droplet 弹簧：先长出高度、再淡入内容，不是生硬的一帧弹出）；
/// - 评论真实分页（cursor / hasMore 触底加载）、楼中楼展开收起、点赞局部更新计数；
/// - 长按评论交给 prism_ui 的 ContextMenuRegion（与 FlClash 同款 AnchoredPopupRoute +
///   PopupMenu 玻璃菜单，按压点长出），菜单项：复制 / 回复 / 删除；
/// - 底部三件套悬浮液态玻璃输入条：未登录先引导登录，支持 @好友、表情占位、发送后即时插入；
/// - 面板跟键盘抬起（viewInsets）避让。
class PostPanelOverlay extends StatefulWidget {
  const PostPanelOverlay({
    super.key,
    required this.visible,
    required this.post,
    required this.bottomPad,
    required this.onClose,
    required this.liked,
    required this.onToggleLike,
    this.pull,
  });

  final bool visible;
  final Post post;
  final double bottomPad;
  final VoidCallback onClose;
  final bool liked;
  final VoidCallback onToggleLike;

  /// 底部上滑手势的实时进度（0~1），面板跟手长高，松手后弹簧接续展开
  final ValueListenable<double>? pull;

  @override
  State<PostPanelOverlay> createState() => _PostPanelOverlayState();
}

class _PostPanelOverlayState extends State<PostPanelOverlay>
    with TickerProviderStateMixin {
  static const double _shortFraction = 0.62;
  static const double _tallFraction = 0.90;
  static const double _closedHeight = 54.0;
  static const double _closedRadius = 27.0;
  static const double _openRadius = 32.0;

  double _targetFraction = _shortFraction;
  double? _dragFraction;

  /// 输入条发送成功后，通知评论列表插入本地评论并刷新总数
  final GlobalKey<_PostPanelContentState> _contentKey =
      GlobalKey<_PostPanelContentState>();

  /// 跟手拖拽进度与展开起点（从手指当前位置继续，不跳回 54 高）
  double _pull = 0;
  double _openFrom = 0;

  /// 展开采用慢速软弹簧；收起也保留完整几何行程，避免内容先消失、面板最后一截突然缩回。
  late final AnimationController _openCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 780),
    reverseDuration: const Duration(milliseconds: 620),
  );

  /// 松开拖拽后吸附到最近档位（0.62 / 0.90）的弹簧
  late final AnimationController _snapCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );
  double _snapFrom = _shortFraction;
  double _snapTo = _shortFraction;

  @override
  void initState() {
    super.initState();
    _snapCtrl.value = 1.0;
    _pull = widget.pull?.value ?? 0;
    if (widget.visible) _openCtrl.value = 1.0;
    widget.pull?.addListener(_onPull);
  }

  void _onPull() {
    final v = widget.pull?.value ?? 0;
    if (v == _pull) return;
    if (!widget.visible && mounted) {
      setState(() => _pull = v);
    } else {
      _pull = v;
    }
  }

  @override
  void didUpdateWidget(PostPanelOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pull != oldWidget.pull) {
      oldWidget.pull?.removeListener(_onPull);
      widget.pull?.addListener(_onPull);
    }
    if (widget.visible && !oldWidget.visible) {
      // 从手指松开的实时高度接续展开，避免跳回底部重新长
      _openFrom = _pull.clamp(0.0, 0.86);
      _pull = 0;
      _targetFraction = _shortFraction;
      _dragFraction = null;
      _snapFrom = _shortFraction;
      _snapTo = _shortFraction;
      _snapCtrl.value = 1.0;
      _openCtrl.forward(from: 0.0);
    } else if (!widget.visible && oldWidget.visible) {
      // 拖到一半松手关闭时，从当前高度继续收回去，同时清零上拉进度防止关闭后弹回半屏
      _pull = 0;
      _openFrom = 0;
      _snapCtrl.stop();
      final dragging = _dragFraction;
      if (dragging != null) {
        _targetFraction = dragging;
        _snapFrom = dragging;
        _snapTo = dragging;
        _snapCtrl.value = 1.0;
      }
      _dragFraction = null;
      if (_openCtrl.value > 0.001) {
        _openCtrl.reverse();
      } else {
        _openCtrl.value = 0.0;
      }
    }
  }

  @override
  void dispose() {
    widget.pull?.removeListener(_onPull);
    _openCtrl.dispose();
    _snapCtrl.dispose();
    super.dispose();
  }

  double _currentFraction() {
    final drag = _dragFraction;
    if (drag != null) return drag.clamp(0.22, 0.94);
    final t = AweMotion.springCurve(
      AweMotion.panel,
      seconds: 0.52,
    ).transform(_snapCtrl.value);
    return (_snapFrom + (_snapTo - _snapFrom) * t).clamp(0.22, 0.94);
  }

  void _settleTo(double target) {
    final current = _currentFraction();
    if ((current - target).abs() < 0.002) {
      _dragFraction = null;
      _targetFraction = target;
      return;
    }
    _snapFrom = current;
    _snapTo = target;
    _targetFraction = target;
    _dragFraction = null;
    _snapCtrl.forward(from: 0.0);
  }

  void _onGrabberDragStart(DragStartDetails _) {
    _snapCtrl.stop();
    setState(() => _dragFraction = _currentFraction());
  }

  void _onGrabberDragUpdate(DragUpdateDetails d) {
    final screenH = MediaQuery.sizeOf(context).height;
    final delta = -(d.primaryDelta ?? 0) / screenH;
    final next = ((_dragFraction ?? _targetFraction) + delta).clamp(0.22, 0.94);
    setState(() => _dragFraction = next);
  }

  void _onGrabberDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final f = _currentFraction();
    if (v > 650 || f < 0.42) {
      HapticFeedback.lightImpact();
      _snapCtrl.stop();
      widget.onClose();
    } else if (v < -500 || f > 0.76) {
      HapticFeedback.selectionClick();
      setState(() => _settleTo(_tallFraction));
    } else {
      setState(() => _settleTo(_shortFraction));
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    final kb = MediaQuery.viewInsetsOf(context).bottom;

    // 动画期间只重建面板外壳；评论列表 / 输入条 / 手柄复用同一批 widget 实例，
    // 不随每一帧弹簧重建（避免展开掉帧）
    final panelContent = PostPanelContent(
      key: _contentKey,
      post: widget.post,
      liked: widget.liked,
      onToggleLike: widget.onToggleLike,
    );
    final grabber = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: _onGrabberDragStart,
      onVerticalDragUpdate: _onGrabberDragUpdate,
      onVerticalDragEnd: _onGrabberDragEnd,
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
    );
    final inputBar = _CommentInputBar(
      post: widget.post,
      onSent: (text, imageUrls) {
        _contentKey.currentState?._insertOwnComment(text, imageUrls: imageUrls);
      },
    );

    return AnimatedBuilder(
      animation: Listenable.merge([_openCtrl, _snapCtrl]),
      builder: (context, _) {
        final rawT = _openCtrl.value;
        final dragging =
            !widget.visible &&
            _openCtrl.status == AnimationStatus.dismissed &&
            (widget.pull?.value ?? 0) > 0.02 &&
            _pull > 0.02;
        if (rawT <= 0.001 && !widget.visible && !dragging) {
          return const SizedBox.shrink();
        }
        final closing = !widget.visible && rawT > 0.001;
        double progress;
        if (dragging) {
          // 手指上滑：面板高度实时跟随手指
          progress = _pull.clamp(0.0, 1.0);
        } else if (closing) {
          // rawT 在 reverse 时从 1 递减；对称曲线让整个收起过程持续可见，
          // 不会像 easeOutCubic(rawT) 那样长时间停留在大尺寸后突然塌回底栏。
          progress = Curves.easeInOutCubic.transform(rawT);
        } else {
          // 慢弹簧展开：约 0.75s 到位并轻微回弹
          final s = AweMotion.springCurve(
            AweMotion.panel,
            seconds: 0.78,
          ).transform(rawT);
          progress = (_openFrom + (1.0 - _openFrom) * s).clamp(0.0, 1.06);
        }
        final dimAlpha = progress.clamp(0.0, 1.0);
        // 展开时先长面板再显示内容；收起时反向处理：内容保持可见，
        // 直到面板接近底栏时才淡出，避免评论文字在几何动画之前提前消失。
        final panelAlpha = closing
            ? (progress / 0.27).clamp(0.0, 1.0)
            : ((progress - 0.03) / 0.26).clamp(0.0, 1.0);
        final contentIn = closing
            ? Curves.easeInCubic.transform((progress / 0.36).clamp(0.0, 1.0))
            : Curves.easeOutCubic.transform(
                ((progress - 0.32) / 0.55).clamp(0.0, 1.0),
              );

        final fraction = _currentFraction();
        final availH = (screenH - kb).clamp(160.0, screenH);
        final openHeight = (availH * fraction).clamp(
          _closedHeight,
          availH - 40,
        );
        final screenW = MediaQuery.sizeOf(context).width;
        // 起点就是底部 GlassBar 的屏幕矩形，终点是展开后的评论面板矩形
        final closedBounds = widget.bottomPad + 14 + kb;
        final closedRect = Rect.fromLTRB(
          14,
          screenH - closedBounds - _closedHeight,
          screenW - 14,
          screenH - closedBounds,
        );
        final openBounds = widget.bottomPad + 8 + kb;
        final openRect = Rect.fromLTRB(
          8,
          screenH - openBounds - openHeight,
          screenW - 8,
          screenH - openBounds,
        );
        // 对齐 ZoomOriginPageRoute：四边同时插值（底边锚定 GlassBar，
        // 顶边一路上升撑满面板），配合同步缩放的内部版式，展开有「原地长出」的
        // 弹簧放大感，而不是单纯拉伸高度。
        final posT = progress.clamp(0.0, 1.0);
        final rect = Rect.lerp(closedRect, openRect, posT)!;
        final radius = _closedRadius + (_openRadius - _closedRadius) * dimAlpha;
        // hold + steadyFrost：整段展开/回弹只捕获一次背景，不再每帧重算模糊
        final holdRect = Rect.fromLTWH(
          0,
          -(openRect.height - rect.height),
          openRect.width,
          openRect.height,
        ).inflate(28);

        return Stack(
          fit: StackFit.expand,
          children: [
            // 轻暗幕（对齐 WatchScreen.swift quietSheet(dim: 0.28)）
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                child: ColoredBox(
                  color: Color.fromRGBO(0, 0, 0, 0.28 * dimAlpha),
                ),
              ),
            ),
            // 从底部 GlassBar 原地放大长出的液态玻璃评论面板
            Positioned.fromRect(
              rect: rect,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(radius),
                clipBehavior: Clip.antiAlias,
                child: LiquidGlassFade(
                  opacity: AlwaysStoppedAnimation(panelAlpha),
                  child: LiquidGlass(
                    style: AweGlassStyle.regular(ColorScheme.of(context)),
                    borderRadius: BorderRadius.circular(radius),
                    hold: holdRect,
                    steadyFrost: true,
                    child: FittedBox(
                      fit: BoxFit.fill,
                      alignment: Alignment.bottomCenter,
                      child: SizedBox(
                        width: openRect.width,
                        height: openRect.height,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned.fill(
                              child: IgnorePointer(
                                ignoring: contentIn < 0.15,
                                child: Opacity(
                                  opacity: contentIn,
                                  child: Transform.translate(
                                    offset: Offset(0, (1 - contentIn) * 14),
                                    child: panelContent,
                                  ),
                                ),
                              ),
                            ),
                            // 顶部拖拽手柄：上拉展开到 90%，下拉回缩回 GlassBar 收起
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: 44,
                              child: Opacity(
                                opacity: contentIn.clamp(0.0, 1.0),
                                child: grabber,
                              ),
                            ),
                            // 底部三件套悬浮液态玻璃输入条
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 10,
                              child: Opacity(
                                opacity: contentIn.clamp(0.0, 1.0),
                                child: inputBar,
                              ),
                            ),
                          ],
                        ),
                      ),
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
  final Map<String, List<CommentItem>> _replies = {};
  final Set<String> _expanded = {};
  final Set<String> _loadingReplies = {};

  List<CommentItem> _comments = [];
  bool _loadingComments = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _cursor = 0;
  int _total = 0;
  String? _commentsError;
  String? _loadedPostId;
  ScrollController? _ownScroll;

  ScrollController get _scroll {
    if (widget.scrollController != null) return widget.scrollController!;
    return _ownScroll ??= ScrollController()..addListener(_onScroll);
  }

  @override
  void initState() {
    super.initState();
    if (widget.scrollController != null) {
      widget.scrollController!.addListener(_onScroll);
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _ensureCommentsLoaded(),
    );
  }

  @override
  void dispose() {
    widget.scrollController?.removeListener(_onScroll);
    _ownScroll?.removeListener(_onScroll);
    _ownScroll?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(PostPanelContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id) {
      _loadedPostId = null;
      _comments = [];
      _commentsError = null;
      _hasMore = false;
      _cursor = 0;
      _total = 0;
      _replies.clear();
      _expanded.clear();
      _likedComments.clear();
      _loadingReplies.clear();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _ensureCommentsLoaded(),
      );
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 240) {
      _loadMore();
    }
  }

  Future<void> _ensureCommentsLoaded() async {
    if (!mounted) return;
    final post = widget.post;
    if (!post.isReal || _loadedPostId == post.id || _loadingComments) return;
    _loadedPostId = post.id;
    setState(() {
      _loadingComments = true;
      _commentsError = null;
    });
    try {
      final page = await RouterScope.of(
        context,
        listen: false,
      ).bridge.fetchComments(post.id);
      if (!mounted || widget.post.id != post.id) return;
      setState(() {
        _comments = page.items;
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _total = page.total > 0 ? page.total : page.items.length;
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

  Future<void> _loadMore() async {
    final post = widget.post;
    if (!post.isReal || _loadingMore || !_hasMore || _loadingComments) return;
    setState(() => _loadingMore = true);
    try {
      final page = await RouterScope.of(
        context,
        listen: false,
      ).bridge.fetchComments(post.id, cursor: _cursor);
      if (!mounted || widget.post.id != post.id) return;
      final existing = _comments.map((c) => c.id).toSet();
      final fresh = page.items.where((c) => existing.add(c.id)).toList();
      final nextCursor = (page.cursor > _cursor)
          ? page.cursor
          : (page.items.isNotEmpty ? _cursor + page.items.length : page.cursor);
      setState(() {
        _comments = [..._comments, ...fresh];
        _cursor = nextCursor;
        _hasMore = page.hasMore && (fresh.isNotEmpty || nextCursor > _cursor || page.items.isNotEmpty);
        if (page.total > 0) _total = page.total;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _toggleCommentLike(CommentItem c) async {
    final post = widget.post;
    final wasLiked = c.userDigged || _likedComments.contains(c.id);
    final willLike = !wasLiked;
    void apply(bool liked, int delta) {
      setState(() {
        if (liked) {
          _likedComments.add(c.id);
        } else {
          _likedComments.remove(c.id);
        }
        final i = _comments.indexWhere((e) => e.id == c.id);
        if (i >= 0) {
          _comments[i] = _comments[i].copyWith(
            userDigged: liked,
            digg: (_comments[i].digg + delta).clamp(0, 1 << 30),
          );
        }
      });
    }

    apply(willLike, willLike ? 1 : -1);
    if (!post.isReal) return;
    final router = RouterScope.of(context, listen: false);
    try {
      final res = await router.bridge.diggComment(
        post.id,
        c.id,
        like: willLike,
      );
      if (!mounted) return;
      if (res.needsLogin) {
        apply(wasLiked, willLike ? -1 : 1);
        router.showNotice('请先登录抖音');
        router.open(AppRoute.login);
      } else if (!res.isOk) {
        apply(wasLiked, willLike ? -1 : 1);
        router.showNotice(res.message.isEmpty ? '评论点赞失败' : res.message);
      }
    } catch (_) {
      if (mounted) apply(wasLiked, willLike ? -1 : 1);
    }
  }

  Future<void> _toggleReplies(CommentItem c) async {
    if (_expanded.contains(c.id)) {
      setState(() => _expanded.remove(c.id));
      return;
    }
    setState(() => _expanded.add(c.id));
    if (_replies.containsKey(c.id) || _loadingReplies.contains(c.id)) return;
    final post = widget.post;
    if (!post.isReal) return;
    _loadingReplies.add(c.id);
    try {
      final page = await RouterScope.of(
        context,
        listen: false,
      ).bridge.fetchCommentReplies(post.id, c.id);
      if (!mounted) return;
      setState(() => _replies[c.id] = page.items);
    } catch (_) {
      if (mounted) {
        setState(() => _replies[c.id] = const []);
      }
    } finally {
      _loadingReplies.remove(c.id);
      if (mounted) setState(() {});
    }
  }

  /// 长按评论菜单：交给 prism_ui ContextMenuRegion（与 FlClash 同款 LongPress →
  /// AnchoredPopupRoute + PopupMenu 玻璃菜单，在按压点以弹簧展开），对齐 iOS
  /// PostPanel.swift `.contextMenu`：拷贝 / 回复 / 删除。
  List<PopupMenuItem> _commentMenuItems(CommentItem c) {
    final router = RouterScope.of(context, listen: false);
    return [
      PopupMenuItem(
        label: '拷贝',
        onPressed: () {
          Clipboard.setData(ClipboardData(text: c.text));
          router.showNotice('已复制评论');
        },
      ),
      PopupMenuItem(
        label: '回复',
        onPressed: () {
          if (!router.isLoggedIn) {
            router.showNotice('请先登录抖音');
            router.open(AppRoute.login);
          }
        },
      ),
      PopupMenuItem(
        label: '删除',
        danger: true,
        onPressed: () async {
          if (!router.isLoggedIn) {
            router.showNotice('请先登录抖音');
            router.open(AppRoute.login);
            return;
          }
          try {
            final res = await router.bridge.deleteComment(c.id);
            if (!mounted) return;
            if (res.needsLogin) {
              router.showNotice('请先登录抖音');
              router.open(AppRoute.login);
            } else if (res.isOk) {
              setState(() {
                _comments.removeWhere((e) => e.id == c.id);
                _total = mathMax(0, _total - 1);
              });
              router.showNotice('评论已删除');
            } else {
              router.showNotice(res.message.isEmpty ? '删除失败' : res.message);
            }
          } catch (e) {
            router.showNotice('删除失败：$e');
          }
        },
      ),
    ];
  }

  void _openImageViewer(List<String> urls, int index) {
    showFloatingDialog<void>(
      context: context,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).pop(),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: InteractiveViewer(
            maxScale: 4,
            child: urls[index].startsWith('file://')
                ? Image.file(
                    File(Uri.parse(urls[index]).toFilePath()),
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const SizedBox(
                      width: 220,
                      height: 220,
                      child: Center(
                        child: Text(
                          '图片加载失败',
                          style: TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ),
                  )
                : Image.network(
                    urls[index],
                    cacheWidth: 1080,
                    headers: AppFeed.mediaHeaders,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const SizedBox(
                      width: 220,
                      height: 220,
                      child: Center(
                        child: Text(
                          '图片加载失败',
                          style: TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  void _showShareSheet() {
    final post = widget.post;
    final router = RouterScope.of(context, listen: false);
    final link = 'https://www.douyin.com/video/${post.id}';
    showFloatingDialog<void>(
      context: context,
      child: AlertDialog(
        title: '分享到',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              NativeBridge.shareText(
                '${post.words.isEmpty ? '分享一条抖音作品' : post.words} $link',
              );
            },
            child: const Text('系统分享'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              Clipboard.setData(ClipboardData(text: link));
              router.showNotice('链接已复制');
            },
            child: const Text('复制链接'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              Clipboard.setData(ClipboardData(text: '${post.words} $link'));
              router.showNotice('文案已复制');
            },
            child: const Text('复制文案'),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              post.words.isEmpty ? '分享这条作品' : post.words,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, height: 1.4),
            ),
            const SizedBox(height: 8),
            SelectableText(
              link,
              style: const TextStyle(fontSize: 12, color: Color(0x99FFFFFF)),
            ),
          ],
        ),
      ),
    );
  }

  void _showMoreMenu() {
    final post = widget.post;
    final router = RouterScope.of(context, listen: false);
    showFloatingDialog<void>(
      context: context,
      child: AlertDialog(
        title: '更多',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              router.dislikePost(post);
            },
            child: const Text('不感兴趣'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              Clipboard.setData(
                ClipboardData(text: 'https://www.douyin.com/video/${post.id}'),
              );
              router.showNotice('链接已复制');
            },
            child: const Text('复制链接'),
          ),
        ],
        child: Text(post.author.name, style: const TextStyle(fontSize: 13.5)),
      ),
    );
  }

  void _insertOwnComment(String text, {List<String> imageUrls = const []}) {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    setState(() {
      _comments = [
        CommentItem(
          id: 'local_${nowSec}_${text.hashCode}_${imageUrls.length}',
          text: text,
          name: '我',
          time: nowSec,
          replies: 0,
          imageUrls: imageUrls,
        ),
        ..._comments,
      ];
      _total += 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final post = widget.post;
    final collected = router.isCollected(post);
    final totalLabel = _total > 0 ? '$_total' : post.commentsLabel;

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 320 && _hasMore && !_loadingMore && !_loadingComments) {
          _loadMore();
        }
        return false;
      },
      child: ListView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 28, 16, 84),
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 7,
                  ),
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
          style: TextStyle(color: scheme.onSurface, fontSize: 15, height: 1.44),
        ),
        const SizedBox(height: 14),
        // 动作行：点赞 / 收藏 / 分享 / ...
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
              onTap: () {
                HapticFeedback.selectionClick();
                _showShareSheet();
              },
            ),
            const Spacer(),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                _showMoreMenu();
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Icon(AweGlyphs.more, size: 20, color: Colors.white),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          '$totalLabel 条评论',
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
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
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
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 7,
                      ),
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
        else ...[
          for (final c in _comments)
            _CommentRow(
              comment: c,
              liked: c.userDigged || _likedComments.contains(c.id),
              expanded: _expanded.contains(c.id),
              replies: _replies[c.id],
              loadingReplies: _loadingReplies.contains(c.id),
              onLike: () => _toggleCommentLike(c),
              onToggleReplies: () => _toggleReplies(c),
              onMenuItems: () => _commentMenuItems(c),
              onImageTap: (i) => _openImageViewer(c.imageUrls, i),
              onReply: () {
                if (!router.isLoggedIn) {
                  router.showNotice('请先登录抖音');
                  router.open(AppRoute.login);
                }
              },
            ),
          if (_loadingMore)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  '加载更多评论…',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12.5,
                  ),
                ),
              ),
            )
          else if (_hasMore)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _loadMore,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Text(
                      '上拉或点击加载更多',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.62),
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else if (_comments.length > 6)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Text(
                  '没有更多评论了',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
        ],
      ],
      ),
    );
  }
}

int mathMax(int a, int b) => a > b ? a : b;

class _ActionItem extends StatelessWidget {
  const _ActionItem({
    required this.glyph,
    required this.label,
    this.active = false,
    this.activeColor,
    this.bounceValue = 0,
    required this.onTap,
  });

  final IconData glyph;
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
            glyph: glyph == AweGlyphs.heart ? AweGlyphs.heartOutline : glyph,
            activeGlyph: glyph == AweGlyphs.heart ? AweGlyphs.heart : null,
            active: active,
            size: 19,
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
    required this.comment,
    required this.liked,
    required this.expanded,
    required this.replies,
    required this.loadingReplies,
    required this.onLike,
    required this.onToggleReplies,
    required this.onMenuItems,
    required this.onImageTap,
    required this.onReply,
  });

  final CommentItem comment;
  final bool liked;
  final bool expanded;
  final List<CommentItem>? replies;
  final bool loadingReplies;
  final VoidCallback onLike;
  final VoidCallback onToggleReplies;
  final List<PopupMenuItem> Function() onMenuItems;
  final ValueChanged<int> onImageTap;
  final VoidCallback onReply;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final name = comment.name;
    return ContextMenuRegion(
      menuBuilder: (_) => onMenuItems(),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipOval(
                  child: SizedBox(
                    width: 32,
                    height: 32,
                    child:
                        (comment.avatarUrl != null &&
                            comment.avatarUrl!.isNotEmpty)
                        ? Image.network(
                            comment.avatarUrl!,
                            fit: BoxFit.cover,
                            cacheWidth: 96,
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
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (comment.isAuthor) ...[
                            const SizedBox(width: 6),
                            const _Tag(text: '作者'),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text.rich(
                        TextSpan(
                          children: [
                            if (comment.replyToName != null &&
                                comment.replyToName!.isNotEmpty) ...[
                              TextSpan(
                                text: '回复 @${comment.replyToName} ',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 13.5,
                                ),
                              ),
                            ],
                            TextSpan(text: comment.text),
                          ],
                        ),
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 14,
                          height: 1.38,
                        ),
                      ),
                      if (comment.imageUrls.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            for (
                              var i = 0;
                              i < comment.imageUrls.length && i < 3;
                              i++
                            ) ...[
                              if (i > 0) const SizedBox(width: 6),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => onImageTap(i),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: _commentImageThumb(
                                    comment.imageUrls[i],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: onReply,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                '${comment.meta}  回复',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant.withValues(
                                    alpha: 0.72,
                                  ),
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (comment.replies > 0) ...[
                        const SizedBox(height: 6),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onToggleReplies,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                expanded ? '收起回复' : '展开 ${comment.replies} 条回复',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.65),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                AweGlyphs.chevronDown,
                                size: 11,
                                color: Colors.white.withValues(alpha: 0.65),
                              ),
                            ],
                          ),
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
                        Icon(
                          liked ? AweGlyphs.heart : AweGlyphs.heartOutline,
                          size: 16,
                          color: liked
                              ? AweColors.brand
                              : Colors.white.withValues(alpha: 0.62),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          comment.likesLabel,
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
            if (expanded) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 42),
                child: loadingReplies && replies == null
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          '正在加载回复…',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12.5,
                          ),
                        ),
                      )
                    : replies == null || replies!.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '暂无更多回复',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12.5,
                          ),
                        ),
                      )
                    : Column(
                        children: [
                          for (final r in replies!)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ClipOval(
                                    child: SizedBox(
                                      width: 24,
                                      height: 24,
                                      child:
                                          (r.avatarUrl != null &&
                                              r.avatarUrl!.isNotEmpty)
                                          ? Image.network(
                                              r.avatarUrl!,
                                              fit: BoxFit.cover,
                                              cacheWidth: 72,
                                              headers: AppFeed.mediaHeaders,
                                              errorBuilder: (_, __, ___) =>
                                                  _commentInitial(r.name),
                                            )
                                          : _commentInitial(r.name),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          r.name,
                                          style: TextStyle(
                                            color: scheme.onSurfaceVariant,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(height: 1),
                                        Text.rich(
                                          TextSpan(
                                            children: [
                                              if (r.replyToName != null &&
                                                  r.replyToName!.isNotEmpty)
                                                TextSpan(
                                                  text: '回复 @${r.replyToName} ',
                                                  style: TextStyle(
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              TextSpan(text: r.text),
                                            ],
                                          ),
                                          style: TextStyle(
                                            color: scheme.onSurface,
                                            fontSize: 13.5,
                                            height: 1.36,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          r.meta,
                                          style: TextStyle(
                                            color: scheme.onSurfaceVariant
                                                .withValues(alpha: 0.65),
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AweColors.brand.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Text(
          text,
          style: const TextStyle(
            color: AweColors.brand,
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
          ),
        ),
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

/// 底部三件套（图片圆钮 / 「说点什么」胶囊含 @ / 表情圆钮）各自是独立悬浮液态玻璃
Widget _commentImageThumb(String url) {
  Widget broken() =>
      Container(width: 76, height: 76, color: const Color(0x1AFFFFFF));
  if (url.startsWith('file://')) {
    return Image.file(
      File(Uri.parse(url).toFilePath()),
      width: 76,
      height: 76,
      fit: BoxFit.cover,
      cacheWidth: 228,
      errorBuilder: (_, __, ___) => broken(),
    );
  }
  return Image.network(
    url,
    width: 76,
    height: 76,
    fit: BoxFit.cover,
    cacheWidth: 228,
    headers: AppFeed.mediaHeaders,
    errorBuilder: (_, __, ___) => broken(),
  );
}

class _CommentInputBar extends StatefulWidget {
  const _CommentInputBar({required this.post, this.onSent});

  final Post post;

  /// 发送成功后通知评论列表插入本地评论（文字 + 可选的本地图片 file:// 地址）
  final void Function(String text, List<String> imageUrls)? onSent;

  @override
  State<_CommentInputBar> createState() => _CommentInputBarState();
}

class _CommentInputBarState extends State<_CommentInputBar> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _sending = false;
  bool _picking = false;
  CommentImage? _image;
  bool _showsEmoticons = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onText);
    _focus.addListener(_onFocus);
  }

  void _onText() {
    if (mounted) setState(() {});
  }

  void _onFocus() {
    if (_focus.hasFocus && _showsEmoticons && mounted) {
      setState(() => _showsEmoticons = false);
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onText);
    _focus.removeListener(_onFocus);
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool _ensureLogin(AppRouter router) {
    if (router.isLoggedIn) return true;
    router.showNotice('请先登录抖音');
    router.open(AppRoute.login);
    return false;
  }

  String _friendlyError(Object e) {
    final s = e.toString();
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }

  void _requireLoginOrFocus() {
    final router = RouterScope.of(context, listen: false);
    if (!_ensureLogin(router)) return;
    _focus.requestFocus();
  }

  /// 评论发图：相册选图 → ImageX 三步上传（AWS4 签名）→ 暂存为草稿随评论发送
  Future<void> _pickImage() async {
    if (_picking) return;
    final router = RouterScope.of(context, listen: false);
    if (!_ensureLogin(router)) return;
    if (!widget.post.isReal) {
      router.showNotice('请等待真实作品加载完成');
      return;
    }
    setState(() => _picking = true);
    try {
      final img = await CommentImageUploader.pickAndUpload(
        fetchAuth: router.bridge.fetchCommentUploadAuth,
        uid: router.bridge.selfUid ?? '0',
      );
      if (!mounted) return;
      if (img != null) {
        setState(() => _image = img);
        _focus.requestFocus();
      }
    } catch (e) {
      if (mounted) router.showNotice('发图失败：${_friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _toggleEmoticons() async {
    final router = RouterScope.of(context, listen: false);
    if (!_ensureLogin(router)) return;
    if (_showsEmoticons) {
      setState(() => _showsEmoticons = false);
      _focus.requestFocus();
      return;
    }
    _focus.unfocus();
    setState(() => _showsEmoticons = true);
    await EmoticonService.instance.loadIfNeeded();
    if (!mounted) return;
    setState(() {});
    if (EmoticonService.instance.items.isEmpty) {
      router.showNotice('表情加载失败，请检查网络');
      if (mounted) setState(() => _showsEmoticons = false);
    }
  }

  void _insertEmoticon(String code) {
    final text = _ctrl.text;
    final sel = _ctrl.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    final next = text.replaceRange(start, end, code);
    _ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + code.length),
    );
    _focus.requestFocus();
  }

  void _deleteBackward() {
    final text = _ctrl.text;
    if (text.isEmpty) return;
    final sel = _ctrl.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    if (start != end) {
      final next = text.replaceRange(start, end, '');
      _ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: start),
      );
      return;
    }
    if (start == 0) return;
    final before = text.substring(0, start);
    // 整个表情代码 [xxx] 一次删掉
    final m = RegExp(r'\[[^\[\]\s]{1,8}\]$').firstMatch(before);
    final cut = m != null ? start - m.group(0)!.length : start - 1;
    final next = text.replaceRange(cut, start, '');
    _ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: cut),
    );
  }

  Future<void> _openAtList() async {
    final router = RouterScope.of(context, listen: false);
    if (!_ensureLogin(router)) return;
    try {
      final users = await router.bridge.fetchAtList();
      if (!mounted) return;
      if (users.isEmpty) {
        router.showNotice('暂无可 @ 的好友');
        return;
      }
      showFloatingDialog<void>(
        context: context,
        child: AlertDialog(
          title: '@ 好友',
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
          child: SizedBox(
            width: 260,
            height: 260,
            child: ListView(
              children: [
                for (final u in users)
                  PressRegion(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      final text = _ctrl.text;
                      final sel = _ctrl.selection;
                      final start = sel.isValid
                          ? sel.start.clamp(0, text.length)
                          : text.length;
                      final end = sel.isValid
                          ? sel.end.clamp(0, text.length)
                          : text.length;
                      final prefix =
                          (start > 0 &&
                              !RegExp(
                                r'\s$',
                              ).hasMatch(text.substring(0, start)))
                          ? ' '
                          : '';
                      final insertion = '$prefix@${u.name} ';
                      final next = text.replaceRange(start, end, insertion);
                      _ctrl.value = TextEditingValue(
                        text: next,
                        selection: TextSelection.collapsed(
                          offset: start + insertion.length,
                        ),
                      );
                      _focus.requestFocus();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 10,
                      ),
                      child: Text(
                        u.name,
                        style: const TextStyle(
                          fontSize: 14,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      router.showNotice('加载好友失败：$e');
    }
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    final image = _image;
    if ((text.isEmpty && image == null) || _sending) return;
    final router = RouterScope.of(context, listen: false);
    if (!_ensureLogin(router)) return;
    if (!widget.post.isReal) {
      router.showNotice('请等待真实作品加载完成');
      return;
    }
    setState(() => _sending = true);
    try {
      final res = await router.bridge.publishComment(
        widget.post.id,
        text,
        image: image?.toPublishFields(),
      );
      if (!mounted) return;
      if (res.needsLogin) {
        router.showNotice('请先登录抖音');
        router.open(AppRoute.login);
      } else if (res.isOk) {
        String? localUrl;
        if (image != null) localUrl = await image.ensurePreviewFile();
        if (!mounted) return;
        _ctrl.clear();
        setState(() => _image = null);
        _focus.unfocus();
        HapticFeedback.lightImpact();
        router.showNotice('评论已发送');
        widget.onSent?.call(text, localUrl == null ? const [] : [localUrl]);
      } else {
        router.showNotice(res.message.isEmpty ? '发送失败' : res.message);
      }
    } catch (e) {
      if (mounted) router.showNotice('发送失败：${_friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _emoticonPanel(ColorScheme scheme) {
    final items = EmoticonService.instance.items;
    return LiquidGlass(
      style: AweGlassStyle.regular(scheme),
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(
        height: 200,
        child: Stack(
          children: [
            Positioned.fill(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 54),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 5,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final e = items[i];
                  return PressRegion(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onTap: () => _insertEmoticon(e.code),
                    child: Center(
                      child: Image.file(
                        File(e.path),
                        width: 40,
                        height: 40,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => Text(
                          e.code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 9,
                            color: Color(0xB3FFFFFF),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Positioned(
              right: 10,
              bottom: 10,
              child: PressRegion(
                shape: const CircleBorder(),
                onTap: _deleteBackward,
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Icon(
                      AweGlyphs.deleteBackward,
                      size: 19,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final darkScheme = ColorScheme.of(context);
    final pillStyle = AweGlassStyle.regular(darkScheme);
    final hasText = _ctrl.text.trim().isNotEmpty;
    final loggedIn = router.isLoggedIn;
    final canSend = hasText || _image != null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_image != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 72,
                  height: 72,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.memory(
                          _image!.bytes,
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                          cacheWidth: 216,
                        ),
                      ),
                      Positioned(
                        top: -6,
                        right: -6,
                        child: PressRegion(
                          shape: const CircleBorder(),
                          onTap: () => setState(() => _image = null),
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: const BoxDecoration(
                              color: Color(0xB3000000),
                              shape: BoxShape.circle,
                            ),
                            child: const Center(
                              child: Icon(
                                AweGlyphs.close,
                                size: 13,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          LiquidGlassGroup(
            child: Row(
              children: [
                PressRegion(
                  shape: const CircleBorder(),
                  onTap: _pickImage,
                  child: LiquidGlass(
                    style: pillStyle,
                    borderRadius: BorderRadius.circular(22),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: _picking
                            ? const ActivityIndicator(
                                size: 18,
                                color: Colors.white,
                              )
                            : const Icon(
                                AweGlyphs.photo,
                                size: 19,
                                color: Colors.white,
                              ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: LiquidGlass(
                    style: pillStyle,
                    borderRadius: BorderRadius.circular(22),
                    child: SizedBox(
                      height: 44,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTap: _requireLoginOrFocus,
                                child: Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    if (_ctrl.text.isEmpty)
                                      Text(
                                        _image == null ? '说点什么' : '说点什么…',
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.58,
                                          ),
                                          fontSize: 14.5,
                                        ),
                                      ),
                                    EditableText(
                                      controller: _ctrl,
                                      focusNode: _focus,
                                      readOnly: !loggedIn,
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
                            ),
                            const SizedBox(width: 6),
                            if (canSend)
                              PressRegion(
                                shape: const CircleBorder(),
                                onTap: _send,
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    AweGlyphs.arrowUp,
                                    size: 18,
                                    color: _sending
                                        ? Colors.white.withValues(alpha: 0.45)
                                        : AweColors.brand,
                                  ),
                                ),
                              )
                            else
                              PressRegion(
                                shape: const CircleBorder(),
                                onTap: _openAtList,
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    AweGlyphs.at,
                                    size: 18,
                                    color: Colors.white.withValues(alpha: 0.78),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                PressRegion(
                  shape: const CircleBorder(),
                  onTap: _toggleEmoticons,
                  child: LiquidGlass(
                    style: pillStyle,
                    borderRadius: BorderRadius.circular(22),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Icon(
                          _showsEmoticons
                              ? AweGlyphs.keyboard
                              : AweGlyphs.smile,
                          size: _showsEmoticons ? 21 : 20,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_showsEmoticons) ...[
            const SizedBox(height: 8),
            _emoticonPanel(darkScheme),
          ],
        ],
      ),
    );
  }
}
