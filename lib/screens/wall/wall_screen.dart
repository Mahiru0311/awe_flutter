// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../core/app_feed.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/card_wall.dart';
import '../../shared/glass_surface.dart';
import '../../shared/stream_tabs.dart';
import '../../theme/palette.dart';
import '../live/live_room_screen.dart';
import '../watch/watch_screen.dart';

/// 1:1 复刻 Awe/Wall/WallScreen.swift + FlClash profiles/add.dart：
/// - 多面墙横向分页（LazyHStack + scrollPosition），按 StreamOrder 顺序渲染推荐/关注/同城/直播，
///   滑动面墙时同步当前频道 stream（对齐 iOS `model.start(at:)`）；
/// - 直播面墙渲染 LiveGrid（真实直播卡 + 演示直播间兜底）；
/// - 单行顶部栏：左侧 StreamTabs，右侧无底纯 search + 圆形液态玻璃「...」；
/// - 「...」复用 prism_ui 原生 PopupAnchor + PopupMenu + PopupMenuItem。
class WallScreen extends StatefulWidget {
  const WallScreen({super.key});

  @override
  State<WallScreen> createState() => _WallScreenState();
}

class _WallScreenState extends State<WallScreen> {
  PageController? _pager;
  StreamKind? _lastStream;
  List<StreamKind>? _pagerStreams;
  final ValueNotifier<int> _scrollTopSignal = ValueNotifier<int>(0);

  List<StreamKind> _streamsOf(AppRouter router) => router.shownStreams;

  PageController _ensurePager(AppRouter router) {
    final streams = _streamsOf(router);
    final idx = streams.indexOf(router.stream);
    // 频道列表（排序/显隐）变化时重建 PageController，避免越界
    if (_pager == null ||
        _pagerStreams == null ||
        _pagerStreams!.length != streams.length ||
        _pagerStreams!.join(',') != streams.join(',')) {
      final old = _pager;
      _pagerStreams = [...streams];
      _pager = PageController(initialPage: idx < 0 ? 0 : idx);
      _lastStream = router.stream;
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
    } else if (_lastStream != router.stream) {
      // 顶部 StreamTabs 切换频道 → 横向滚动到对应面墙
      _lastStream = router.stream;
      final target = idx < 0 ? 0 : idx;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final p = _pager;
        if (!mounted || p == null || !p.hasClients) return;
        if ((p.page?.round() ?? target) == target) return;
        p.animateToPage(
          target,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );
      });
    }
    return _pager!;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final router = RouterScope.of(context);
      router.ensureStreamLoaded(router.stream);
    });
  }

  @override
  void dispose() {
    _pager?.dispose();
    _scrollTopSignal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final streams = _streamsOf(router);
    final pager = _ensurePager(router);

    return Surface(
      color: AweColors.page(context),
      child: AweGlassHost(
        child: Stack(
          children: [
            // 多面墙横向分页（每面墙独立滚动 + 独立数据 + 懒加载瀑布流）
            Positioned.fill(
              child: RepaintBoundary(
                child: PageView.builder(
                  controller: pager,
                  scrollDirection: Axis.horizontal,
                  itemCount: streams.length,
                  onPageChanged: (idx) {
                    if (idx < 0 || idx >= streams.length) return;
                    final next = streams[idx];
                    if (next == router.stream) return;
                    _lastStream = next;
                    router.setStream(next);
                  },
                  itemBuilder: (context, idx) {
                    final kind = streams[idx];
                    if (kind == StreamKind.live) {
                      return _LiveWall(
                        key: const ValueKey('wall_live'),
                        bottomInset: bottomPad + 92,
                        topInset: topPad + 58,
                        scrollSignal: _scrollTopSignal,
                      );
                    }
                    return _StreamWall(
                      key: ValueKey('wall_${kind.name}'),
                      kind: kind,
                      topInset: topPad + 58,
                      bottomInset: bottomPad + 92,
                      scrollSignal: _scrollTopSignal,
                    );
                  },
                ),
              ),
            ),

            // 单行顶部栏（对齐 WallScreen.swift + iOS 实机图七/图八）：
            // 左侧 StreamTabs；右侧只保留搜索 + 圆形液态玻璃「…」两个入口，
            // 点「…」用 prism_ui 原生 PopupAnchor + PopupMenu 以弹簧展开「消息 / 我」。
            Positioned(
              top: topPad + 6,
              left: 14,
              right: 12,
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: StreamTabs(
                        onCityTap: () => _pickCity(router),
                        onReselect: () => _scrollTopSignal.value++,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // 搜索图标：无液态玻璃底（WallScreen.swift:43-48）
                  _PlainIconBtn(
                    glyph: AweGlyphs.search,
                    onTap: () => router.open(AppRoute.search),
                  ),
                  const SizedBox(width: 8),
                  PopupAnchor(
                    placement: PopupPlacement.overAnchorEnd,
                    targetBuilder: (open) => _WallMoreButton(
                      onTap: open,
                      badge: router.hideBadges ? 0 : router.allUnread,
                    ),
                    popupBuilder: (_) => PopupMenu(
                      items: [
                        PopupMenuItem(
                          label: '消息',
                          detail: !router.hideBadges && router.allUnread > 0
                              ? '${router.allUnread}'
                              : null,
                          onPressed: () => router.open(AppRoute.messages),
                        ),
                        PopupMenuItem(
                          label: '我',
                          onPressed: () => router.open(AppRoute.me),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 底部「回到刚才的视频」悬浮胶囊（对齐 WallScreen.swift:70-93）
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomPad + 18,
              child: Center(
                child: _ResumePill(
                  visible: router.showResumePill,
                ),
              ),
            ),

          ],
        ),
      ),
    );
  }

  void _pickCity(AppRouter router) {
    final cities = <(String, String)>[
      ('110000', '北京'),
      ('310000', '上海'),
      ('440100', '广州'),
      ('440300', '深圳'),
      ('510100', '成都'),
      ('330100', '杭州'),
    ];
    showFloatingDialog<void>(
      context: context,
      child: AlertDialog(
        title: '选择同城',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final c in cities)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Navigator.of(context).maybePop();
                  router.setNearbyCity(c.$1, c.$2);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(
                      c.$2,
                      style: const TextStyle(fontSize: 15.5),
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

/// 单面内容墙（非直播流）
class _StreamWall extends StatefulWidget {
  const _StreamWall({
    super.key,
    required this.kind,
    required this.topInset,
    required this.bottomInset,
    required this.scrollSignal,
  });

  final StreamKind kind;
  final double topInset;
  final double bottomInset;
  final ValueListenable<int> scrollSignal;

  @override
  State<_StreamWall> createState() => _StreamWallState();
}

class _StreamWallState extends State<_StreamWall> {
  final ScrollController _scroll = ScrollController();
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    widget.scrollSignal.addListener(_onScrollSignal);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final router = RouterScope.of(context, listen: false);
      router.ensureStreamLoaded(widget.kind);
    });
  }

  /// 再次点击当前频道（如「推荐」）→ 平滑回到顶部
  void _onScrollSignal() {
    if (!mounted || !_scroll.hasClients) return;
    final router = RouterScope.of(context, listen: false);
    if (router.stream != widget.kind) return;
    if (_scroll.position.pixels <= 0.5) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 460),
      curve: AweMotion.springCurve(AweMotion.travel, seconds: 0.46),
    );
  }

  void _onScroll() {
    if (!mounted || !_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.maxScrollExtent - pos.pixels < 600) {
      final router = RouterScope.of(context, listen: false);
      if (router.stream == widget.kind) router.loadMoreFeed();
    }
  }

  @override
  void dispose() {
    widget.scrollSignal.removeListener(_onScrollSignal);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _onRefresh() async {
    setState(() => _refreshing = true);
    final router = RouterScope.of(context, listen: false);
    await router.refreshStream(widget.kind, notifyOnSuccess: true);
    if (mounted) {
      setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final posts = router.postsOf(widget.kind);
    final feed = router.feedOf(widget.kind);
    final empty = posts.isEmpty;

    return RefreshScrollView(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(
        12,
        widget.topInset,
        12,
        widget.bottomInset,
      ),
      semanticChildCount: posts.length,
      bounces: true,
      refreshing: _refreshing,
      onRefresh: _onRefresh,
      label: '下拉刷新',
      refreshingLabel: '正在更新…',
      sliver: empty
          ? SliverToBoxAdapter(
              child: _WallEmpty(
                kind: widget.kind,
                loading: feed.loading,
                loggedIn: router.isLoggedIn,
                onLogin: () => router.open(AppRoute.login),
                onRetry: () => router.refreshStream(widget.kind, notifyOnSuccess: true),
                onLive: () => router.setStream(StreamKind.live),
              ),
            )
          : CardWallSliver(
              posts: posts,
              onBeforeOpen: (i) {
                if (router.stream != widget.kind) router.setStream(widget.kind);
                router.setResumeIndex(i);
              },
            ),
    );
  }
}

class _WallEmpty extends StatelessWidget {
  const _WallEmpty({
    required this.kind,
    required this.loading,
    required this.loggedIn,
    required this.onLogin,
    required this.onRetry,
    required this.onLive,
  });

  final StreamKind kind;
  final bool loading;
  final bool loggedIn;
  final VoidCallback onLogin;
  final VoidCallback onRetry;
  final VoidCallback onLive;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    String title;
    String subtitle;
    String? actionLabel;
    VoidCallback? action;
    if (loading) {
      title = '正在加载${kind.title}…';
      subtitle = '正在从抖音拉取内容';
      actionLabel = null;
      action = null;
    } else if (kind == StreamKind.following && !loggedIn) {
      title = '登录后查看关注流';
      subtitle = '关注流需要抖音登录态';
      actionLabel = '去登录';
      action = onLogin;
    } else if (kind == StreamKind.live) {
      title = '还没有直播';
      subtitle = '登录后为你推荐正在直播的房间';
      actionLabel = '去登录';
      action = loggedIn ? onRetry : onLogin;
    } else {
      title = '${kind.title}暂时没有内容';
      subtitle = '下拉刷新，或检查网络后重试';
      actionLabel = '重新加载';
      action = onRetry;
    }
    return Padding(
      padding: const EdgeInsets.only(top: 120),
      child: Column(
        children: [
          Text(
            title,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 18),
          if (actionLabel != null && action != null)
            AweGlassPill(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 22),
              style: AweGlassStyle.regular(scheme),
              onTap: action,
              child: Text(
                actionLabel,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 直播面墙（对齐 iOS LiveGrid）：真实直播卡（推荐流里 isLive）+ 演示直播间兜底
class _LiveWall extends StatefulWidget {
  const _LiveWall({
    super.key,
    required this.topInset,
    required this.bottomInset,
    required this.scrollSignal,
  });

  final double topInset;
  final double bottomInset;
  final ValueListenable<int> scrollSignal;

  @override
  State<_LiveWall> createState() => _LiveWallState();
}

class _LiveWallState extends State<_LiveWall> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.scrollSignal.addListener(_onScrollSignal);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final router = RouterScope.of(context, listen: false);
      // 直播卡寄生在推荐流里，确保推荐流已加载
      router.ensureStreamLoaded(StreamKind.recommended);
    });
  }

  void _onScrollSignal() {
    if (!mounted || !_scroll.hasClients) return;
    final router = RouterScope.of(context, listen: false);
    if (router.stream != StreamKind.live) return;
    if (_scroll.position.pixels <= 0.5) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 460),
      curve: AweMotion.springCurve(AweMotion.travel, seconds: 0.46),
    );
  }

  @override
  void dispose() {
    widget.scrollSignal.removeListener(_onScrollSignal);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final livePosts = router
        .postsOf(StreamKind.recommended)
        .where((p) => p.isLive)
        .toList();

    return ListView(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(
        12,
        widget.topInset,
        12,
        widget.bottomInset,
      ),
      children: [
        if (livePosts.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
            child: Text(
              '正在直播',
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final p in livePosts)
                _LiveCard(
                  title: p.words.isEmpty ? '${p.author.name} 正在直播' : p.words,
                  host: p.author.name,
                  coverUrl: p.coverUrl,
                  online: p.likesLabel,
                  onTap: () => router.open(AppRoute.live),
                ),
            ],
          ),
          const SizedBox(height: 22),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
          child: Text(
            livePosts.isEmpty ? '推荐直播间' : '更多直播',
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final room in demoLiveRooms)
              _LiveCard(
                title: room.title,
                host: room.hostName,
                gradient: room.gradient,
                online: '${room.onlineCount} 在线',
                onTap: () => router.open(AppRoute.live),
              ),
          ],
        ),
      ],
    );
  }
}

class _LiveCard extends StatelessWidget {
  const _LiveCard({
    required this.title,
    required this.host,
    required this.onTap,
    this.coverUrl,
    this.gradient,
    this.online = '',
  });

  final String title;
  final String host;
  final String? coverUrl;
  final List<Color>? gradient;
  final String online;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).width - 34) / 2;
    return SizedBox(
      width: width < 150 ? 150 : width,
      child: ElasticPress(
        maxGrowth: 6,
        child: GestureDetector(
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 200,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (coverUrl != null && coverUrl!.isNotEmpty)
                    Image.network(
                      coverUrl!,
                      cacheWidth: 540,
                      fit: BoxFit.cover,
                      headers: AppFeed.mediaHeaders,
                      errorBuilder: (_, __, ___) => DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: gradient ??
                                const [Color(0xFF1E1B4B), Color(0xFF0F172A)],
                          ),
                        ),
                      ),
                    )
                  else
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: gradient ??
                              const [Color(0xFF1E1B4B), Color(0xFF0F172A)],
                        ),
                      ),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          const Color(0x00000000),
                          const Color(0xCC000000).withValues(alpha: 0.78),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xCCFF2D55),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        child: Text(
                          '直播中',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 10,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            height: 1.28,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                host,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.78),
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                            if (online.isNotEmpty)
                              Text(
                                online,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.78),
                                  fontSize: 11,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部「回到刚才的视频」悬浮胶囊（对齐 WallScreen.swift:70-93）
class _ResumePill extends StatelessWidget {
  const _ResumePill({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final current = router.postsOf(router.stream);
    final recommended = router.postsOf(StreamKind.recommended);
    final all = current.isNotEmpty
        ? current
        : (recommended.isNotEmpty ? recommended : demoPosts);
    final resumeIndex = router.lastWatchedIndex.clamp(0, all.length - 1);
    final post = all[resumeIndex];

    return AweGlassFade(
      visible: visible,
      child: Builder(
        builder: (context) {
          final pillShape = RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(24),
          );
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: OpenContainer<void>(
              closedShape: pillShape,
              transition: OpenContainerTransition.zoom,
              openBuilder: (context, _) => WatchScreen(
                initialIndex: resumeIndex,
                overridePosts: all,
              ),
              closedBuilder: (context, open) => AweGlassPill(
                height: 48,
                padding: const EdgeInsets.fromLTRB(7, 0, 10, 0),
                pullPastEdges: true,
                maxGrowth: 12,
                style: AweGlassStyle.regular(scheme),
                onTap: open,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: post.gradient,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '回到刚才的视频',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              height: 1.15,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            post.author.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              height: 1.15,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 26,
                      child: Center(
                        child: Icon(
                          post.isGallery ? AweGlyphs.photos : AweGlyphs.play,
                          size: 13,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 推荐页顶栏「…」圆形液态玻璃入口（对齐 iOS 图八）：点击后由 PopupAnchor
/// 以 AnchoredPopupRoute 弹簧展开「消息 / 我」玻璃菜单（与 FlClash 顶栏菜单同款）。
class _WallMoreButton extends StatelessWidget {
  const _WallMoreButton({required this.onTap, this.badge = 0});

  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return AweGlassPill(
      height: 40,
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(20),
      maxGrowth: 6,
      onTap: onTap,
      style: AweGlassStyle.regular(scheme),
      child: SizedBox(
        width: 40,
        height: 40,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(AweGlyphs.more, size: 20, color: scheme.onSurface),
            if (badge > 0)
              Positioned(
                top: 9,
                right: 9,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: AweColors.brand,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlainIconBtn extends StatelessWidget {
  const _PlainIconBtn({required this.glyph, required this.onTap});
  final IconData glyph;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return PressRegion(
      onTap: onTap,
      shape: AppShape.circle,
      overlay: PressRegion.pressOverlay,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Center(
          child: Icon(glyph, size: 21, color: scheme.onSurface),
        ),
      ),
    );
  }
}
