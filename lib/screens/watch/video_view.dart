// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import '../../app/models.dart';
import '../../core/app_feed.dart';

/// 1:1 复刻 Awe/Feed/FeedCell.swift + VideoView.swift：
/// - 画面按 [mediaSize] 计算：比例不变、最多裁掉一成来铺满，不再全屏 cover 硬切掉顶部；
/// - 上下留边时按 iOS 的 40% / 60% 上移，和抖音、Awe 一致；
/// - 单层渲染：未就绪时画布内垫封面，就绪后直接换视频，不再叠一张全屏封面；
/// - 画布外是 Ambient 底色（封面缩到 64px 放大当柔化色块，不额外消耗滚动/播放性能）；
/// - isActive 时播放；preload 的相邻页提前 initialize 但不播放，翻页时立刻起播。
class AweVideoView extends StatefulWidget {
  const AweVideoView({
    super.key,
    required this.post,
    required this.playing,
    required this.playbackSpeed,
    required this.isActive,
    this.preload = false,
    this.muted = false,
    this.seekVersion = 0,
    this.seekTarget,
    this.videoUrlOverride,
    this.onProgress,
    this.onEnded,
  });

  final Post post;
  final bool playing;
  final double playbackSpeed;
  final bool isActive;

  /// 下一张预加载：提前 initialize，不播放；离当前页超过一张即释放
  final bool preload;
  final bool muted;
  final int seekVersion;
  final double? seekTarget;

  /// 清晰度切换后的播放地址（为空时使用 post.videoUrl）
  final String? videoUrlOverride;
  final void Function(double progress, int durationSeconds)? onProgress;
  final VoidCallback? onEnded;

  @override
  State<AweVideoView> createState() => _AweVideoViewState();
}

class _AweVideoViewState extends State<AweVideoView>
    with AutomaticKeepAliveClientMixin {
  VideoPlayerController? _controller;
  bool _initialized = false;
  bool _failed = false;
  double _lastReportedProgress = -1;
  int _lastReportedMs = -1000;
  bool _endedFired = false;

  /// 实时背景板：把正在播放的视频帧缩成 ~128px 宽的小图，垫在真实视频层之下。
  /// prism 的液态玻璃宿主无法直接采样 Android 视频纹理（TextureLayer），
  /// 通过这张每 100ms 更新的小图喂给它，玻璃就能实时折射/模糊视频里的颜色，
  /// 而不是抓一帧静态封面；真实画面仍由上方 60fps 的视频纹理负责，互不干扰。
  final GlobalKey _videoKey = GlobalKey();
  final ValueNotifier<ui.Image?> _plate = ValueNotifier<ui.Image?>(null);
  final List<ui.Image> _retiredFrames = <ui.Image>[];
  Timer? _plateTimer;
  static const Duration _plateInterval = Duration(milliseconds: 50);

  @override
  bool get wantKeepAlive => widget.isActive || widget.preload;

  String? get _url {
    final override = widget.videoUrlOverride;
    if (override != null && override.isNotEmpty) return override;
    return widget.post.videoUrl;
  }

  bool get _shouldHold => widget.isActive || widget.preload;

  @override
  void initState() {
    super.initState();
    if (_shouldHold) _initController();
  }

  Future<void> _initController() async {
    final url = _url;
    if (url == null || url.isEmpty) return;
    if (_controller != null) return;

    final ctrl = VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: AppFeed.mediaHeaders,
    );
    _controller = ctrl;
    _failed = false;

    try {
      await ctrl.initialize();
      if (!mounted || !identical(_controller, ctrl)) {
        // 初始化期间已被切走/释放：立即回收，避免残留播放器继续占解码器与声音
        await ctrl.dispose();
        return;
      }
      await ctrl.setLooping(true);
      await ctrl.setVolume(widget.isActive && !widget.muted ? 1.0 : 0.0);
      await ctrl.setPlaybackSpeed(widget.playbackSpeed);
      if (!mounted || !identical(_controller, ctrl)) {
        await ctrl.dispose();
        return;
      }
      ctrl.addListener(_onTick);
      final durMs = ctrl.value.duration.inMilliseconds;
      setState(() => _initialized = true);
      _updatePlateTimer();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _grabPlate();
      });
      if (widget.isActive) {
        if (durMs > 0) {
          // 初始化后立刻回填真实时长，避免 GlassBar 在首帧显示 0:00/0:00
          widget.onProgress?.call(0.0, (durMs / 1000).round().clamp(1, 36000));
        }
        if (widget.playing) {
          await ctrl.play();
        }
      } else {
        // 预加载页保持暂停在第一帧，翻到它时直接 play
        await ctrl.pause();
      }
    } catch (_) {
      if (!mounted || !identical(_controller, ctrl)) {
        await ctrl.dispose().catchError((_) {});
        return;
      }
      setState(() => _failed = true);
    }
  }

  void _onTick() {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || !widget.isActive) return;
    final totalMs = ctrl.value.duration.inMilliseconds;
    if (totalMs <= 0) return;
    final posMs = ctrl.value.position.inMilliseconds;
    final p = (posMs / totalMs).clamp(0.0, 1.0);
    // 节流：至少间隔 180ms 或进度变化 >= 0.8% 才回调，避免 ExoPlayer 高频 tick 拖垮 UI 线程
    if ((posMs - _lastReportedMs).abs() >= 180 ||
        (p - _lastReportedProgress).abs() >= 0.008 ||
        posMs >= totalMs - 200) {
      _lastReportedMs = posMs;
      _lastReportedProgress = p;
      widget.onProgress?.call(p, (totalMs / 1000).round().clamp(1, 36000));
    }
    if (posMs >= totalMs - 200 && !_endedFired) {
      _endedFired = true;
      widget.onEnded?.call();
    }
    // 循环播放回到开头后复位，保证下一次播完仍能触发自动连播
    if (_endedFired && posMs < 600 && totalMs > 1500) {
      _endedFired = false;
    }
  }

  void _resetProgressCache() {
    _lastReportedProgress = -1;
    _lastReportedMs = -1000;
    _endedFired = false;
  }

  @override
  void didUpdateWidget(AweVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    updateKeepAlive();

    final oldUrl = (oldWidget.videoUrlOverride != null &&
            oldWidget.videoUrlOverride!.isNotEmpty)
        ? oldWidget.videoUrlOverride
        : oldWidget.post.videoUrl;
    if (oldUrl != _url) {
      _disposeController();
      _initialized = false;
      _failed = false;
      _resetProgressCache();
      _clearPlate();
      if (_shouldHold) _initController();
      _updatePlateTimer();
      return;
    }

    final becameActive = !oldWidget.isActive && widget.isActive;
    final becameInactive = oldWidget.isActive && !widget.isActive;

    if (becameActive) {
      if (_controller == null) {
        _initialized = false;
        _resetProgressCache();
        _initController();
        _updatePlateTimer();
        return;
      }
      final ctrl = _controller!;
      if (_initialized) {
        ctrl.setVolume(widget.muted ? 0.0 : 1.0);
        ctrl.setPlaybackSpeed(widget.playbackSpeed);
        if (widget.playing) {
          ctrl.play();
        } else {
          ctrl.pause();
        }
      }
      _updatePlateTimer();
      return;
    }

    if (becameInactive) {
      if (widget.preload) {
        // 留着给下一次翻回来用：暂停、静音
        final ctrl = _controller;
        if (ctrl != null && _initialized) {
          ctrl.pause();
          ctrl.setVolume(0.0);
        }
      } else {
        _disposeController();
        _initialized = false;
        _failed = false;
        _resetProgressCache();
        _clearPlate();
      }
      _updatePlateTimer();
      return;
    }

    if (!widget.isActive) {
      // 预加载开关变化：只有相邻页会走到这里
      if (!oldWidget.preload && widget.preload && _controller == null) {
        _initialized = false;
        _resetProgressCache();
        _initController();
      } else if (oldWidget.preload && !widget.preload && _controller != null) {
        _disposeController();
        _initialized = false;
        _resetProgressCache();
        _clearPlate();
      }
      _updatePlateTimer();
      return;
    }

    final ctrl = _controller;
    if (ctrl == null || !_initialized) return;

    if (oldWidget.muted != widget.muted) {
      ctrl.setVolume(widget.muted ? 0.0 : 1.0);
    }

    if (oldWidget.playbackSpeed != widget.playbackSpeed) {
      ctrl.setPlaybackSpeed(widget.playbackSpeed);
    }

    if (oldWidget.seekVersion != widget.seekVersion &&
        widget.seekTarget != null &&
        widget.isActive) {
      final totalMs = ctrl.value.duration.inMilliseconds;
      if (totalMs > 0) {
        final targetMs = (widget.seekTarget!.clamp(0.0, 1.0) * totalMs).round();
        _endedFired = false;
        ctrl.seekTo(Duration(milliseconds: targetMs));
      }
    }

    if (oldWidget.playing != widget.playing) {
      if (widget.playing) {
        ctrl.play();
      } else {
        ctrl.pause();
      }
    }
    _updatePlateTimer();
  }

  void _updatePlateTimer() {
    final active = mounted &&
        widget.isActive &&
        widget.playing &&
        _initialized &&
        !_failed;
    if (active) {
      _plateTimer ??= Timer.periodic(_plateInterval, (_) => _grabPlate());
    } else {
      _plateTimer?.cancel();
      _plateTimer = null;
    }
  }

  void _grabPlate() {
    if (!mounted || !widget.isActive || !widget.playing || !_initialized) {
      return;
    }
    final boundary = _videoKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return;
    final width = boundary.size.width;
    if (width <= 0) return;
    final ratio = (96 / width).clamp(0.06, 0.5);
    ui.Image frame;
    try {
      frame = boundary.toImageSync(pixelRatio: ratio);
    } catch (_) {
      return;
    }
    final old = _plate.value;
    _plate.value = frame;
    if (old != null) {
      _retiredFrames.add(old);
      while (_retiredFrames.length > 4) {
        _retiredFrames.removeAt(0).dispose();
      }
    }
  }

  void _clearPlate() {
    _plateTimer?.cancel();
    _plateTimer = null;
    final old = _plate.value;
    if (old != null) {
      _plate.value = null;
      _retiredFrames.add(old);
      if (_retiredFrames.length > 4) {
        _retiredFrames.removeAt(0).dispose();
      }
    }
  }

  void _disposeController() {
    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      ctrl.removeListener(_onTick);
      ctrl.dispose();
    }
  }

  @override
  void dispose() {
    _plateTimer?.cancel();
    _plateTimer = null;
    _disposeController();
    _plate.value?.dispose();
    _plate.value = null;
    for (final frame in _retiredFrames) {
      frame.dispose();
    }
    _retiredFrames.clear();
    _plate.dispose();
    super.dispose();
  }

  /// 复刻 Awe FeedCell.mediaSize(aspect:in:) 并针对 Android 全面屏调整：
  /// - 竖屏视频（绝大多数）允许最多裁掉 22% 高度来铺满整屏（抖音观感，不再出现上下灰边）；
  /// - 横屏视频保持 iOS 规则：最多裁一成，否则按完整宽度铺开 + Ambient 底色；
  /// - 比例极端不匹配（如 4:3 放到 20:9 屏）才退化为完整显示 + 柔和底色，避免裁掉主体。
  static Size _mediaSize(double a, Size box) {
    if (a <= 0 || box.width <= 0 || box.height <= 0) return box;
    Size fit(Size b) => a > b.width / math.max(b.height, 1)
        ? Size(b.width, b.width / a)
        : Size(b.height * a, b.height);
    final limit = a < 1.0 ? 1 / 0.78 : 1 / 0.9;
    final s = fit(box);
    final need = math.max(box.width / s.width, box.height / s.height);
    if (need <= limit) return box;
    final whole = fit(box);
    final cut = Size(
      math.min(whole.width * limit, box.width),
      math.min(whole.height * limit, box.height),
    );
    return cut.width * cut.height >= box.width * box.height * 0.85
        ? cut
        : whole;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final ctrl = _controller;
    final ready = _initialized && ctrl != null && !_failed && ctrl.value.isInitialized;
    final vw = ready ? ctrl.value.size.width : 0.0;
    final vh = ready ? ctrl.value.size.height : 0.0;
    final aspect = (vw > 0 && vh > 0)
        ? vw / vh
        : (widget.post.aspect > 0 ? widget.post.aspect : 9 / 16);

    return LayoutBuilder(
      builder: (context, constraints) {
        final box = Size(constraints.maxWidth, constraints.maxHeight);
        final size = _mediaSize(aspect, box);
        // 上下留边时往上挪一点：上面留四成、下面留六成
        final roomy = box.height - size.height;
        final midY = roomy > 40 ? size.height / 2 + roomy * 0.4 : box.height / 2;
        final rect = Rect.fromLTWH(
          (box.width - size.width) / 2,
          midY - size.height / 2,
          size.width,
          size.height,
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            _Ambient(post: widget.post),
            Positioned.fromRect(
              rect: rect,
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 玻璃捕获源：小尺寸实时帧，位于真实视频层之下不可见
                    RepaintBoundary(
                      child: ValueListenableBuilder<ui.Image?>(
                        valueListenable: _plate,
                        builder: (context, frame, _) {
                          if (frame == null) return const SizedBox.shrink();
                          return RawImage(
                            image: frame,
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.low,
                          );
                        },
                      ),
                    ),
                    RepaintBoundary(
                      key: _videoKey,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (!ready) _CoverFallback(post: widget.post),
                          if (ready)
                            FittedBox(
                              fit: BoxFit.cover,
                              clipBehavior: Clip.hardEdge,
                              alignment: Alignment.center,
                              child: SizedBox(
                                width: vw,
                                height: vh,
                                child: VideoPlayer(ctrl),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 画布外的底：封面缩到 64px 再放大，只剩柔和的颜色（等价 iOS AmbientView，
/// 避免在 App 层引入 BackdropFilter / ImageFilter）。
class _Ambient extends StatelessWidget {
  const _Ambient({required this.post});

  final Post post;

  @override
  Widget build(BuildContext context) {
    final cover = post.coverUrl;
    return ColoredBox(
      color: const Color(0xFF161823),
      child: cover != null && cover.isNotEmpty
          ? Stack(
              fit: StackFit.expand,
              children: [
                Image.network(
                  cover,
                  fit: BoxFit.cover,
                  headers: AppFeed.mediaHeaders,
                  cacheWidth: 96,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
                // 深色压暗，文字/玻璃条在上面始终清楚，同时让画布边界自然消失
                const ColoredBox(color: Color(0x3D000000)),
              ],
            )
          : DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: post.gradient,
                ),
              ),
            ),
    );
  }
}

/// 尚未就绪时的画布垫底（仅铺在画布矩形内，不再铺满全屏造成“两层”）。
class _CoverFallback extends StatelessWidget {
  const _CoverFallback({required this.post});

  final Post post;

  @override
  Widget build(BuildContext context) {
    final cover = post.coverUrl;
    if (cover != null && cover.isNotEmpty) {
      return Image.network(
        cover,
        fit: BoxFit.cover,
        headers: AppFeed.mediaHeaders,
        cacheWidth: 720,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _gradient(),
      );
    }
    return _gradient();
  }

  Widget _gradient() => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: post.gradient,
          ),
        ),
      );
}
