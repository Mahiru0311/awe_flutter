// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/router.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/card_wall.dart';
import '../../shared/glass_surface.dart';
import '../../shared/stream_tabs.dart';
import '../../theme/palette.dart';
import '../watch/watch_screen.dart';

/// 1:1 复刻 Awe/Wall/WallScreen.swift + FlClash profiles/add.dart：
/// - 单行顶部栏：左侧 StreamTabs，右侧无底纯 search + 圆形液态玻璃「...」；
/// - 「...」直接使用 prism_ui 原生 PopupAnchor + PopupMenu + PopupMenuItem，
///   完整复用 FlClash 配置页左上角「+」的 iOS 27 液态水滴融化/回缩展开动画！
class WallScreen extends StatefulWidget {
  const WallScreen({super.key});

  @override
  State<WallScreen> createState() => _WallScreenState();
}

class _WallScreenState extends State<WallScreen> {
  final ScrollController _scroll = ScrollController();
  bool _refreshing = false;
  int _dockIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final router = RouterScope.of(context);
      if (!router.usingRealFeed) {
        router.loadRealFeed();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _onRefresh() async {
    setState(() => _refreshing = true);
    await RouterScope.of(context).loadRealFeed(notifyOnSuccess: true);
    if (mounted) {
      setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final dockInset = router.useFloatingDock ? NavigationDock.insetOf(context) : 0.0;

    return Surface(
      color: AweColors.page(context),
      child: AweGlassHost(
        child: Stack(
          children: [
            // RepaintBoundary 隔离重绘
            Positioned.fill(
              child: RepaintBoundary(
                child: RefreshScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(
                    12,
                    topPad + 58,
                    12,
                    bottomPad + 92 + dockInset,
                  ),
                  semanticChildCount: router.posts.length,
                  bounces: true,
                  refreshing: _refreshing,
                  onRefresh: _onRefresh,
                  label: '下拉刷新',
                  refreshingLabel: '正在更新…',
                  sliver: SliverToBoxAdapter(
                    child: CardWall(
                      posts: router.posts,
                      onBeforeOpen: router.setResumeIndex,
                    ),
                  ),
                ),
              ),
            ),

            // 单行顶部栏（对齐 WallScreen.swift + iOS 实机图七/图八）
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
                        onLiveTap: () => router.open(AppRoute.live),
                        onCityTap: () =>
                            router.showNotice('切换城市（待接入 Regions.json）'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // 搜索图标：无液态玻璃底（WallScreen.swift:43-48）
                  _PlainIconBtn(
                    glyph: AweGlyphs.search,
                    onTap: () => router.open(AppRoute.search),
                  ),
                  const SizedBox(width: 4),
                  // 直接复用 FlClash add.dart 同款 prism_ui 原生 PopupAnchor + PopupMenu！
                  // 注意：PopupAnchor._targetEnabled() 只识别 PressSurface 或 PressRegion，
                  // 必须把 PressRegion(onTap: open) 放进 targetBuilder 才能正常触发展开与水滴形变动画。
                  BarItemPresence(
                    child: PopupAnchor(
                      targetBuilder: (open) => PressRegion(
                        shape: const CircleBorder(),
                        onTap: open,
                      child: AweGlassPill(
                        height: 40,
                        padding: EdgeInsets.zero,
                        elastic: false,
                        steadyFrost: true,
                        style: LiquidGlassStyle.regular(scheme),
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: Center(
                            child: GlyphIcon(
                              AweGlyphs.more,
                              size: 20,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                    popupBuilder: (_) => PopupMenu(
                      items: [
                        PopupMenuItem(
                          glyph: AweGlyphs.message,
                          label: '消息',
                          onPressed: () => router.open(AppRoute.messages),
                        ),
                        PopupMenuItem(
                          glyph: AweGlyphs.person,
                          label: '我',
                          onPressed: () => router.open(AppRoute.me),
                        ),
                      ],
                    ),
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
                child: AweGlassFade(
                  visible: router.showResumePill && !router.useFloatingDock,
                  child: Builder(
                    builder: (context) {
                      final post =
                          router.posts[router.lastWatchedIndex % router.posts.length];
                      // 对齐 WallScreen.swift:90 matchedTransitionSource(id: "pill", in: zoom)
                      // 使用 prism_ui 原生 OpenContainer(zoom)：点击从胶囊原地缩放展开到 WatchScreen，返回时缩回胶囊！
                      final pillShape = RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(24),
                      );
                      return ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 240),
                        child: OpenContainer<void>(
                          closedShape: pillShape,
                          transition: OpenContainerTransition.zoom,
                          openBuilder: (context, _) =>
                              WatchScreen(initialIndex: router.lastWatchedIndex),
                          closedBuilder: (context, open) => AweGlassPill(
                            height: 48,
                            padding: const EdgeInsets.fromLTRB(7, 0, 10, 0),
                            pullPastEdges: true,
                            maxGrowth: 12,
                            steadyFrost: true,
                            style: LiquidGlassStyle.regular(scheme),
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
                                    child: GlyphIcon(
                                      post.isGallery
                                          ? AweGlyphs.photos
                                          : AweGlyphs.play,
                                      size: 13,
                                      fill: post.isGallery ? 0 : 1,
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
                ),
              ),
            ),

            // 可选：FlClash 原版悬浮 NavigationDock
            if (router.useFloatingDock)
              PositionedDirectional(
                start: 0,
                end: 0,
                bottom: bottomPad + 6,
                child: NavigationDock(
                  destinations: const [
                    NavigationDockDestination(glyph: AweGlyphs.wall, label: '首页'),
                    NavigationDockDestination(glyph: AweGlyphs.play, label: '视频'),
                    NavigationDockDestination(glyph: AweGlyphs.message, label: '消息'),
                    NavigationDockDestination(glyph: AweGlyphs.person, label: '我'),
                  ],
                  selectedIndex: _dockIndex,
                  onSelected: (index) {
                    setState(() => _dockIndex = index);
                    if (index == 1) router.open(AppRoute.feed);
                    if (index == 2) router.open(AppRoute.messages);
                    if (index == 3) router.open(AppRoute.me);
                  },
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

  final Glyph glyph;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Center(
          child: GlyphIcon(glyph, size: 20, color: scheme.onSurface),
        ),
      ),
    );
  }
}
