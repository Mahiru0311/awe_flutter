// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../shared/poke_gesture.dart';
import '../../shared/stream_tabs.dart';
import '../../theme/palette.dart';
import 'corner_buttons.dart';
import 'glass_bar.dart';
import 'post_panel.dart';
import 'speed_hold.dart';

/// 对应 Awe/Feed/WatchScreen.swift：
/// - 始终深色（.immersive()）
/// - 视频画布包在 RepaintBoundary + LiquidGlassHost 中，GlassBar/CornerButtons/StreamFlash 使用 steadyFrost 锁稳模糊层确保 60/120fps 流畅切换
/// - 接入非阻塞 PokeDetector + HeartLayer（连点两下点赞 + 狂戳任意位置飘心，不抢翻页手势）
/// - 接入 SpeedHoldDetector（0.35s 触发 / 34dp 换挡 / 54dp 下滑锁定 / 震动）
/// - 右下角 50×104 CornerButtons（工具键按住上滑展开 ToolStrip 选中触发）
class WatchScreen extends StatefulWidget {
  const WatchScreen({
    super.key,
    this.initialIndex = 0,
    this.isMain = false,
  });

  final int initialIndex;
  final bool isMain;

  @override
  State<WatchScreen> createState() => _WatchScreenState();
}

class _WatchScreenState extends State<WatchScreen> {
  late final PageController _pageController =
      PageController(initialPage: widget.initialIndex);
  final PokeHeartsController _hearts = PokeHeartsController();
  late int _currentIndex = widget.initialIndex;

  bool _playing = true;
  bool _clean = false;
  double _progress = 0.28;
  double? _boost;
  double _rate = 1.0;
  bool _locksSpeed = false;
  final Set<String> _likedIds = {};

  bool _showStreamFlash = false;
  Timer? _flashTimer;
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || !_playing) return;
      final post = demoPosts[_currentIndex % demoPosts.length];
      if (post.isLive || post.isGallery || post.durationSeconds <= 0) return;
      final effective = _boost ?? _rate;
      setState(() {
        _progress += (0.25 * effective) / post.durationSeconds;
        if (_progress >= 1.0) _progress = 0.0;
      });
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _flashTimer?.cancel();
    _hearts.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _flashStream() {
    _flashTimer?.cancel();
    setState(() => _showStreamFlash = true);
    _flashTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _showStreamFlash = false);
    });
  }

  void _switchStream(int delta) {
    final router = RouterScope.of(context);
    const values = StreamKind.values;
    final nextIdx = (router.stream.index + delta) % values.length;
    router.setStream(values[nextIdx < 0 ? values.length - 1 : nextIdx]);
    _flashStream();
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final post = demoPosts[_currentIndex % demoPosts.length];
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return Theme(
      data: AweTheme.dark(),
      child: Surface(
        color: AweColors.pageDark,
        child: SpeedHoldDetector(
          enabled: !post.isLive && !post.isGallery,
          onSpeedChanged: (boost, locks, lockedRate) {
            setState(() {
              _boost = boost;
              _locksSpeed = locks;
              if (lockedRate != null) _rate = lockedRate;
            });
          },
          child: Stack(
            children: [
              // 1) 视频画布 + 非阻塞狂戳点赞 + 单次离屏纹理捕获
              Positioned.fill(
                child: AweGlassHost(
                  child: RepaintBoundary(
                    child: PokeDetector(
                      controller: _hearts,
                      onSingleTap: () => setState(() => _playing = !_playing),
                      onPoke: (_) {
                        if (!_likedIds.contains(post.id)) {
                          setState(() => _likedIds.add(post.id));
                        }
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragEnd: (d) {
                          final v = d.primaryVelocity ?? 0;
                          if (v < -300) _switchStream(1);
                          if (v > 300) _switchStream(-1);
                        },
                        child: PageView.builder(
                          controller: _pageController,
                          scrollDirection: Axis.vertical,
                          itemCount: demoPosts.length,
                          onPageChanged: (idx) {
                            setState(() {
                              _currentIndex = idx;
                              _progress = 0.0;
                              _playing = true;
                            });
                            router.setResumeIndex(idx);
                          },
                          itemBuilder: (context, idx) {
                            return _VideoCanvas(
                              post: demoPosts[idx],
                              playing: _playing && idx == _currentIndex,
                              clean: _clean,
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // 飘心渲染层（IgnorePointer + RepaintBoundary）
              Positioned.fill(child: HeartLayer(controller: _hearts)),

              // 2) 顶部悬浮：仅左右划换流时浮现 StreamFlash
              Positioned(
                top: topPad + 12,
                left: 0,
                right: 0,
                child: Center(
                  child: StreamFlash(
                    stream: router.stream,
                    visible: _showStreamFlash,
                    onTap: () => router.showNotice('切换城市（待接入 Regions.json）'),
                  ),
                ),
              ),

              // 3) 右下角拇指热区 50×104 竖排液态玻璃胶囊（CornerButtons + ToolStrip）
              Positioned(
                right: 14,
                bottom: bottomPad + 80,
                child: CornerButtons(
                  visible: !_clean,
                  badge: 2,
                  secondaryGlyph:
                      widget.isMain ? AweGlyphs.message : AweGlyphs.back,
                  secondaryLabel: widget.isMain ? '消息' : '返回',
                  onSecondaryTap: () {
                    if (widget.isMain) {
                      router.open(AppRoute.messages);
                    } else {
                      Navigator.of(context).maybePop();
                    }
                  },
                  tools: [
                    ToolStripItem(
                      title: '搜索',
                      glyph: AweGlyphs.search,
                      onTap: () => router.open(AppRoute.search),
                    ),
                    ToolStripItem(
                      title: '收藏',
                      glyph: AweGlyphs.bookmark,
                      onTap: () => router.showNotice('已收藏（待接入 AweCore）'),
                    ),
                    ToolStripItem(
                      title: '分享',
                      glyph: AweGlyphs.share,
                      onTap: () => router.showNotice('分享面板（待接入 ShareSheet）'),
                    ),
                    ToolStripItem(
                      title: '清屏',
                      glyph: AweGlyphs.clean,
                      onTap: () => setState(() => _clean = true),
                    ),
                  ],
                ),
              ),

              // 4) 底部唯一一条液态玻璃控制条（GlassBar）
              Positioned(
                left: 14,
                right: 14,
                bottom: bottomPad + 14,
                child: Center(
                  child: GlassBar(
                    post: post,
                    progress: _progress,
                    playing: _playing,
                    liked: _likedIds.contains(post.id),
                    clean: _clean,
                    boost: _boost,
                    rate: _rate,
                    locksSpeed: _locksSpeed,
                    onTogglePlay: () => setState(() => _playing = !_playing),
                    onToggleLike: () {
                      setState(() {
                        if (_likedIds.contains(post.id)) {
                          _likedIds.remove(post.id);
                        } else {
                          _likedIds.add(post.id);
                        }
                      });
                    },
                    onScrub: (v) => setState(() => _progress = v),
                    onOpenPanel: () => showPostPanelSheet(context, post),
                    onExitClean: () => setState(() => _clean = false),
                    onResetRate: () => setState(() => _rate = 1.0),
                    onAuthorTap: () =>
                        router.open(AppRoute.authorPage(post.author)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VideoCanvas extends StatelessWidget {
  const _VideoCanvas({
    required this.post,
    required this.playing,
    required this.clean,
  });

  final Post post;
  final bool playing;
  final bool clean;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: post.gradient,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 140,
            right: -40,
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            bottom: 90,
            left: -30,
            child: Container(
              width: 200,
              height: 200,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AweColors.brand.withValues(alpha: 0.16),
              ),
            ),
          ),
          Center(
            child: AnimatedOpacity(
              opacity: playing ? 0.0 : 1.0,
              duration: const Duration(milliseconds: 180),
              child: const AweSymbolReplace(
                glyph: AweGlyphs.play,
                size: 64,
                fill: 1,
                color: Color(0xCCFFFFFF),
              ),
            ),
          ),
          if (!clean)
            Positioned(
              left: 18,
              right: 84,
              bottom: 96,
              child: Text(
                post.words,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.92),
                  fontSize: 15,
                  height: 1.4,
                  shadows: const [
                    Shadow(color: Color(0x88000000), blurRadius: 10),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
