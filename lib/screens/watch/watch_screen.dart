// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/services.dart';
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
import 'danmaku_bar.dart';
import 'gallery_view.dart';
import 'glass_bar.dart';
import 'post_panel.dart';
import 'speed_hold.dart';
import 'video_view.dart';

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
  bool _muted = false;
  bool _clean = false;
  final ValueNotifier<({double progress, int duration})> _progressState =
      ValueNotifier((progress: 0.28, duration: 0));
  double? _boost;
  double _rate = 1.0;
  bool _locksSpeed = false;
  bool _danmakuOn = true;
  int _danmakuLanes = 4;
  DanmakuColorMode _danmakuColorMode = DanmakuColorMode.solid;

  bool _showStreamFlash = false;
  bool _showGestureGuide = true;
  Timer? _flashTimer;
  Timer? _clockTimer;
  final Map<int, Offset> _activePointers = {};
  double? _pinchStartDist;
  bool _pinchTriggered = false;
  bool _showsPanel = false;
  int _galleryIndex = 0;
  int _galleryJumpVersion = 0;
  int? _galleryJumpIndex;
  int _seekVersion = 0;
  double? _seekTarget;

  @override
  void initState() {
    super.initState();
    if (widget.isMain) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final router = RouterScope.of(context);
        if (!router.usingRealFeed && !router.loadingFeed) {
          router.loadRealFeed();
        }
      });
    }
    _clockTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || !_playing) return;
      final posts = RouterScope.of(context).posts;
      if (posts.isEmpty) return;
      final post = posts[_currentIndex % posts.length];
      if (post.isLive || post.isGallery || post.durationSeconds <= 0) return;
      if (post.videoUrl != null && post.videoUrl!.isNotEmpty) return;
      final effective = _boost ?? _rate;
      var next = _progressState.value.progress + (0.25 * effective) / post.durationSeconds;
      if (next >= 1.0) {
        next = 0.0;
        final router = RouterScope.of(context);
        if (router.autoPlayNext && _currentIndex + 1 < posts.length) {
          _pageController.nextPage(
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
          );
        }
      }
      _progressState.value = (progress: next, duration: _progressState.value.duration);
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _flashTimer?.cancel();
    _hearts.dispose();
    _progressState.dispose();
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
    HapticFeedback.selectionClick();
    router.setStream(values[nextIdx < 0 ? values.length - 1 : nextIdx]);
    _flashStream();
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final posts = router.posts;
    final post = posts[_currentIndex % posts.length];
    final galleryCount = (post.isGallery && post.imageUrls.isNotEmpty)
        ? post.imageUrls.length
        : 4;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: !_showsPanel && !_clean,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showsPanel) {
          setState(() => _showsPanel = false);
        } else if (_clean) {
          setState(() => _clean = false);
        }
      },
      child: Theme(
      data: AweTheme.dark(),
      child: Surface(
        color: AweColors.pageDark,
        child: AweGlassHost(
          child: Stack(
            children: [
              // 1) 视频画布 + 非阻塞狂戳点赞 + 长按倍速（不干扰 CornerButtons/GlassBar/DanmakuSwitch 手势）
              Positioned.fill(
                child: RepaintBoundary(
                  child: SpeedHoldDetector(
                    enabled: !post.isLive && !post.isGallery,
                    onSpeedChanged: (boost, locks, lockedRate) {
                      setState(() {
                        _boost = boost;
                        _locksSpeed = locks;
                        // 对齐 SpeedHold.swift:37 暂停着长按直接倍速播放起来
                        if (boost != null && !_playing) _playing = true;
                        if (lockedRate != null) _rate = lockedRate;
                      });
                    },
                    child: PokeDetector(
                      controller: _hearts,
                      onSingleTap: () => setState(() => _playing = !_playing),
                      onPoke: (_) {
                        if (!router.isLiked(post)) {
                          router.toggleLike(post);
                        }
                      },
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (e) {
                          final wasMulti = _activePointers.length >= 2;
                          _activePointers[e.pointer] = e.position;
                          final isMulti = _activePointers.length >= 2;
                          if (isMulti && !wasMulti) {
                            final pts = _activePointers.values.take(2).toList();
                            _pinchStartDist = (pts[0] - pts[1]).distance;
                            _pinchTriggered = false;
                            setState(() {});
                          }
                        },
                        onPointerMove: (e) {
                          if (!_activePointers.containsKey(e.pointer)) return;
                          _activePointers[e.pointer] = e.position;
                          if (_activePointers.length >= 2 &&
                              _pinchStartDist != null &&
                              _pinchStartDist! > 16 &&
                              !_pinchTriggered &&
                              !post.isLive) {
                            final pts = _activePointers.values.take(2).toList();
                            final dist = (pts[0] - pts[1]).distance;
                            final ratio = dist / _pinchStartDist!;
                            if (!_clean && ratio >= 1.18) {
                              _pinchTriggered = true;
                              HapticFeedback.mediumImpact();
                              setState(() => _clean = true);
                            } else if (_clean && ratio <= 0.84) {
                              // 对齐 Awe 1.1.1：清屏时双指捏合可退出
                              _pinchTriggered = true;
                              HapticFeedback.mediumImpact();
                              setState(() => _clean = false);
                            }
                          }
                        },
                        onPointerUp: (e) {
                          final wasMulti = _activePointers.length >= 2;
                          _activePointers.remove(e.pointer);
                          if (_activePointers.length < 2) {
                            _pinchStartDist = null;
                            _pinchTriggered = false;
                            if (wasMulti) setState(() {});
                          }
                        },
                        onPointerCancel: (e) {
                          final wasMulti = _activePointers.length >= 2;
                          _activePointers.remove(e.pointer);
                          if (_activePointers.length < 2) {
                            _pinchStartDist = null;
                            _pinchTriggered = false;
                            if (wasMulti) setState(() {});
                          }
                        },
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          // 图集页禁用横滑切流，避免与 GalleryView 横滑翻图冲突
                          onHorizontalDragEnd: post.isGallery || _activePointers.length >= 2
                              ? null
                              : (d) {
                                  final v = d.primaryVelocity ?? 0;
                                  if (v < -300) _switchStream(1);
                                  if (v > 300) _switchStream(-1);
                                },
                          child: PageView.builder(
                            controller: _pageController,
                            scrollDirection: Axis.vertical,
                            // 对齐 WatchScreen.swift:273：清屏 / 长按倍速 / 双指捏合时锁定上下翻页
                            physics: (_clean ||
                                    _showsPanel ||
                                    _boost != null ||
                                    _activePointers.length >= 2)
                                ? const NeverScrollableScrollPhysics()
                                : null,
                            itemCount: posts.length,
                          onPageChanged: (idx) {
                            setState(() {
                              _currentIndex = idx;
                              _galleryIndex = 0;
                              _galleryJumpIndex = null;
                              _progressState.value = (progress: 0.0, duration: 0);
                              _playing = true;
                            });
                            router.setResumeIndex(idx);
                            final prevIdx = idx > 0 ? idx - 1 : -1;
                            router.bridge.reportWatch(
                              posts[idx],
                              preId: prevIdx >= 0 ? posts[prevIdx].id : '',
                              preSeen: prevIdx >= 0,
                            );
                            if (idx >= posts.length - 3) {
                              router.loadMoreFeed();
                            }
                          },
                          itemBuilder: (context, idx) {
                            final item = posts[idx];
                            final isCurrent = idx == _currentIndex;
                            return _VideoCanvas(
                              post: item,
                              playing: _playing && isCurrent,
                              isActive: isCurrent,
                              playbackSpeed: _boost ?? _rate,
                              muted: _muted,
                              galleryJumpVersion:
                                  isCurrent ? _galleryJumpVersion : 0,
                              galleryJumpIndex:
                                  isCurrent ? _galleryJumpIndex : null,
                              seekVersion: isCurrent ? _seekVersion : 0,
                              seekTarget: isCurrent ? _seekTarget : null,
                              clean: _clean,
                              onProgress: (p, dur) {
                                if (!mounted || idx != _currentIndex) return;
                                _progressState.value = (progress: p, duration: dur);
                              },
                              onEnded: () {
                                if (!mounted || idx != _currentIndex) return;
                                if (router.autoPlayNext && _currentIndex + 1 < posts.length) {
                                  _pageController.nextPage(
                                    duration: const Duration(milliseconds: 320),
                                    curve: Curves.easeOutCubic,
                                  );
                                }
                              },
                              onGalleryPageChanged: (i) {
                                if (idx == _currentIndex) {
                                  setState(() => _galleryIndex = i);
                                }
                              },
                            );
                          },
                        ),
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
                child: BarItemPresence(
                  child: CornerButtons(
                  visible: !_clean && !_showsPanel,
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
                  // 对齐 WatchTools.swift:21-54
                  tools: [
                    if (widget.isMain) ...[
                      ToolStripItem(
                        title: '刷新',
                        glyph: AweGlyphs.refresh,
                        onTap: () => router.loadRealFeed(),
                      ),
                      ToolStripItem(
                        title: '首页',
                        glyph: AweGlyphs.grid,
                        onTap: () => router.open(AppRoute.wall),
                      ),
                      ToolStripItem(
                        title: '我',
                        glyph: AweGlyphs.person,
                        onTap: () => router.open(AppRoute.me),
                      ),
                    ],
                    ToolStripItem(
                      title: '搜索',
                      glyph: AweGlyphs.search,
                      onTap: () => router.open(AppRoute.search),
                    ),
                    if (post.isGallery) ...[
                      ToolStripItem(
                        title: '保存',
                        glyph: AweGlyphs.download,
                        onTap: () => router.showNotice('正在保存到相册（待接入 PhotoSaver）'),
                      ),
                      ToolStripItem(
                        title: '不感兴趣',
                        glyph: AweGlyphs.thumbsDown,
                        onTap: () => router.dislikePost(post),
                      ),
                      ToolStripItem(
                        title: '设置',
                        glyph: AweGlyphs.settings,
                        onTap: () => router.open(AppRoute.settings),
                      ),
                    ] else ...[
                      ToolStripItem(
                        title: _muted ? '取消静音' : '静音',
                        glyph: _muted ? AweGlyphs.volumeOff : AweGlyphs.volumeOn,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _muted = !_muted);
                          router.showNotice(_muted ? '已静音' : '已开启声音');
                        },
                      ),
                      ToolStripItem(
                        title: _rate == 1.0
                            ? '倍速'
                            : '倍速 ${SpeedLabel.format(_rate)}',
                        glyph: AweGlyphs.speed,
                        onTap: () {
                          final next = _rate >= 2.0 ? 1.0 : _rate + 0.5;
                          setState(() => _rate = next);
                          router.showNotice('播放倍速：${SpeedLabel.format(next)}');
                        },
                      ),
                      ToolStripItem(
                        title: '清晰度',
                        glyph: AweGlyphs.sparklesTv,
                        onTap: () => router.showNotice('清晰度切换（待接入 AweCore）'),
                      ),
                      ToolStripItem(
                        title: '听抖音',
                        glyph: AweGlyphs.headphones,
                        onTap: () => router.open(AppRoute.listen(_currentIndex)),
                      ),
                      ToolStripItem(
                        title: '清屏',
                        glyph: AweGlyphs.clean,
                        onTap: () => setState(() => _clean = true),
                      ),
                      ToolStripItem(
                        title: '更多',
                        glyph: AweGlyphs.more,
                        onTap: () => router.open(AppRoute.settings),
                      ),
                    ],
                  ],
                ),
                ),
              ),

              // 4) 对齐 WatchScreen.swift:85-113：弹幕开关 → 文案 → GlassBar 统一竖排 Column，
              //    无论文案 1 行还是 3 行，弹幕按钮与设置面板永远在文案上方，绝不遮挡！
              Positioned(
                left: 14,
                right: 14,
                bottom: bottomPad + 14,
                child: AweGlassFade(
                  visible: !_showsPanel,
                  duration: const Duration(milliseconds: 160),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!_clean && !post.isLive && !post.isGallery) ...[
                        Padding(
                          padding: const EdgeInsets.only(left: 2, bottom: 4),
                          child: DanmakuSwitch(
                            isOn: _danmakuOn,
                            lanes: _danmakuLanes,
                            colorMode: _danmakuColorMode,
                            onToggle: (v) => setState(() => _danmakuOn = v),
                            onLanesChanged: (v) =>
                                setState(() => _danmakuLanes = v),
                            onColorModeChanged: (v) =>
                                setState(() => _danmakuColorMode = v),
                          ),
                        ),
                      ],
                      if (!_clean)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 0, 68, 12),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            child: Text(
                              post.words,
                              key: ValueKey('words-${post.id}'),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.92),
                                fontSize: 15,
                                height: 1.4,
                                shadows: const [
                                  Shadow(
                                    color: Color(0x88000000),
                                    blurRadius: 10,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (!_clean && post.isGallery)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (int i = 0; i < galleryCount; i++)
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  margin: const EdgeInsets.symmetric(horizontal: 3),
                                  width: i == _galleryIndex ? 16 : 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(
                                      alpha: i == _galleryIndex ? 0.92 : 0.35,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      Center(
                        child: RepaintBoundary(
                          child: ValueListenableBuilder<({double progress, int duration})>(
                            valueListenable: _progressState,
                            builder: (context, ps, _) => GlassBar(
                              post: post,
                              progress: ps.progress,
                              galleryIndex: _galleryIndex,
                              galleryCount: galleryCount,
                              onGalleryFlip: (target) => setState(() {
                                _galleryIndex = target;
                                _galleryJumpIndex = target;
                                _galleryJumpVersion++;
                              }),
                              durationOverride: ps.duration > 0 ? ps.duration : null,
                              playing: _playing,
                              liked: router.isLiked(post),
                              clean: _clean,
                              boost: _boost,
                              rate: _rate,
                              locksSpeed: _locksSpeed,
                              onTogglePlay: () =>
                                  setState(() => _playing = !_playing),
                              onToggleLike: () => router.toggleLike(post),
                              onScrub: (v) {
                                _progressState.value = (
                                  progress: v,
                                  duration: _progressState.value.duration,
                                );
                                setState(() {
                                  _seekTarget = v;
                                  _seekVersion++;
                                });
                              },
                          onOpenPanel: () {
                            HapticFeedback.lightImpact();
                            setState(() => _showsPanel = true);
                          },
                          onExitClean: () => setState(() => _clean = false),
                          onResetRate: () => setState(() => _rate = 1.0),
                              onAuthorTap: () =>
                                  router.open(AppRoute.authorPage(post.author)),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // 首次进入手势引导（Awe 1.1.1：双指清屏 / 左右换频道）
              if (widget.isMain && _showGestureGuide && !_clean && !_showsPanel)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _showGestureGuide = false),
                    child: ColoredBox(
                      color: const Color(0x66000000),
                      child: Center(
                        child: Container(
                          width: 280,
                          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
                          decoration: BoxDecoration(
                            color: const Color(0xCC1C1C1E),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: const Color(0x33FFFFFF),
                              width: 0.8,
                            ),
                          ),
                          child: const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '手势操作提示',
                                style: TextStyle(
                                  color: Color(0xFFFFFFFF),
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              SizedBox(height: 14),
                              Text(
                                '· 左右滑动：切换频道（推荐 / 关注 / 同城 / 直播）\n'
                                '· 双指张开：进入清屏模式\n'
                                '· 双指捏合：退出清屏模式\n'
                                '· 进度条上滑：展开评论区\n'
                                '· 长按画面：倍速播放',
                                style: TextStyle(
                                  color: Color(0xDDFFFFFF),
                                  fontSize: 13.5,
                                  height: 1.6,
                                ),
                              ),
                              SizedBox(height: 16),
                              Text(
                                '轻点任意处开始浏览',
                                style: TextStyle(
                                  color: Color(0x99FFFFFF),
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // 5) 评论区：直接从底部 GlassBar 原地长出的液态玻璃面板（共享同一个 AweGlassHost）
              Positioned.fill(
                child: PostPanelOverlay(
                  visible: _showsPanel,
                  post: post,
                  bottomPad: bottomPad,
                  liked: router.isLiked(post),
                  onToggleLike: () => router.toggleLike(post),
                  onClose: () => setState(() => _showsPanel = false),
                ),
              ),
            ],
          ),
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
    required this.isActive,
    required this.playbackSpeed,
    required this.clean,
    this.muted = false,
    this.galleryJumpVersion = 0,
    this.galleryJumpIndex,
    this.seekVersion = 0,
    this.seekTarget,
    this.onProgress,
    this.onEnded,
    this.onGalleryPageChanged,
  });

  final Post post;
  final bool playing;
  final bool isActive;
  final double playbackSpeed;
  final bool clean;
  final bool muted;
  final int galleryJumpVersion;
  final int? galleryJumpIndex;
  final int seekVersion;
  final double? seekTarget;
  final void Function(double progress, int durationSeconds)? onProgress;
  final VoidCallback? onEnded;
  final ValueChanged<int>? onGalleryPageChanged;

  @override
  Widget build(BuildContext context) {
    if (post.isGallery) {
      final base = post.gradient;
      final slides = <List<Color>>[
        base,
        base.reversed.toList(),
        [base.first, AweColors.brand.withValues(alpha: 0.55), base.last],
        [base.last, base.first],
      ];
      return Stack(
        fit: StackFit.expand,
        children: [
          GalleryView(
            slides: slides,
            imageUrls: post.imageUrls,
            jumpVersion: galleryJumpVersion,
            jumpIndex: galleryJumpIndex,
            onPageChanged: onGalleryPageChanged,
          ),
        ],
      );
    }

    if (post.videoUrl != null && post.videoUrl!.isNotEmpty) {
      return Stack(
        fit: StackFit.expand,
        children: [
          AweVideoView(
            post: post,
            playing: playing,
            isActive: isActive,
            playbackSpeed: playbackSpeed,
            muted: muted,
            seekVersion: seekVersion,
            seekTarget: seekTarget,
            onProgress: onProgress,
            onEnded: onEnded,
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
        ],
      );
    }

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

        ],
      ),
    );
  }
}
