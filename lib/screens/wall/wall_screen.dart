// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/card_wall.dart';
import '../../shared/glass_surface.dart';
import '../../shared/stream_tabs.dart';
import '../../theme/palette.dart';

/// 对应 Awe/Wall/WallScreen.swift：
/// - 严格使用 FlClash 原厂 LiquidGlassStyle.pill(scheme)（blur:0, haze:0.72, hazeBlur:15.6, saturation:1.925/2.1, rim:0.35），
///   绝不再用不透明 tint 覆盖折射感！
/// - 滚动体包在 RepaintBoundary + 单次 LiquidGlassHost 内，确保 Android 60/120fps 流畅滚动不掉帧
/// - StreamTabs 为原版纯文字大字行，CardWall 为纯实色卡片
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
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _onRefresh() async {
    setState(() => _refreshing = true);
    await Future<void>.delayed(const Duration(milliseconds: 850));
    if (mounted) {
      setState(() => _refreshing = false);
      RouterScope.of(context).showNotice('已更新推荐内容');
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
      child: Stack(
        children: [
          // 单次离屏纹理捕获 + RepaintBoundary 隔离重绘
          Positioned.fill(
            child: AweGlassHost(
              child: RepaintBoundary(
                child: RefreshScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(
                    12,
                    topPad + 64,
                    12,
                    bottomPad + 92 + dockInset,
                  ),
                  semanticChildCount: demoPosts.length,
                  bounces: true,
                  refreshing: _refreshing,
                  onRefresh: _onRefresh,
                  label: '下拉刷新',
                  refreshingLabel: '正在更新…',
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 原版 StreamTabs：纯文字大字行，无液态玻璃
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
                          child: StreamTabs(
                            onCityTap: () =>
                                router.showNotice('切换城市（待接入 Regions.json）'),
                          ),
                        ),
                        CardWall(
                          posts: demoPosts,
                          onBeforeOpen: router.setResumeIndex,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // 顶部悬浮液态玻璃操作栏：100% 原厂 FlClash LiquidGlassStyle.pill + GooSurface
          Positioned(
            top: topPad + 8,
            left: 14,
            right: 14,
            child: LiquidGlassGroup(
              child: Row(
                children: [
                  AweGlassPill(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    onTap: () => router.open(AppRoute.feed),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: AweColors.brand,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          'Awe',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  AweGooPillRow(
                    spacing: 8,
                    children: [
                      _IconPill(
                        glyph: AweGlyphs.search,
                        onTap: () => router.open(AppRoute.search),
                      ),
                      _IconPill(
                        glyph: AweGlyphs.message,
                        badge: true,
                        onTap: () => router.open(AppRoute.messages),
                      ),
                      _IconPill(
                        glyph: AweGlyphs.person,
                        onTap: () => router.open(AppRoute.me),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // 底部「继续观看」悬浮胶囊：原厂 LiquidGlassStyle.pill（通透雾化 + 边缘高光）
          Positioned(
            left: 0,
            right: 0,
            bottom: bottomPad + 18,
            child: Center(
              child: AweGlassFade(
                visible: router.showResumePill && !router.useFloatingDock,
                child: AweGlassPill(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  pullPastEdges: true,
                  maxGrowth: 14,
                  onTap: () =>
                      router.open(AppRoute.watch(router.lastWatchedIndex)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const GlyphIcon(
                        AweGlyphs.play,
                        size: 16,
                        fill: 1,
                        color: AweColors.brand,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '继续观看 · ${demoPosts[router.lastWatchedIndex % demoPosts.length].author.name}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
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
    );
  }
}

class _IconPill extends StatelessWidget {
  const _IconPill({
    required this.glyph,
    required this.onTap,
    this.badge = false,
  });

  final Glyph glyph;
  final VoidCallback onTap;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            GlyphIcon(glyph, size: 20, color: scheme.onSurface),
            if (badge)
              Positioned(
                top: 10,
                right: 10,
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
