// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:video_player/video_player.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../core/app_feed.dart';
import '../../core/awe_audio_service.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_avatar.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 1:1 复刻 Awe/Listen/ListenScreen.swift：
/// 后台/纯音频听抖音播放页 —— 使用 video_player 播放真实音频（musicUrl / videoUrl 兜底音轨），
/// 真实进度/时长/倍速/拖动 seek，播完自动跳下一首（自动跳过无可播放源的作品）。
class ListenScreen extends StatefulWidget {
  const ListenScreen({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<ListenScreen> createState() => _ListenScreenState();
}

class _ListenScreenState extends State<ListenScreen>
    with WidgetsBindingObserver
    implements AweAudioDelegate {
  static const _rates = [1.0, 1.25, 1.5, 2.0];

  late int _index = widget.initialIndex;
  bool _playing = false;
  bool _loading = false;
  double _progress = 0.0;
  double _rate = 1.0;
  int _loadToken = 0;
  bool _started = false;
  bool _routeVisible = true;
  bool _pausedByRoute = false;

  VideoPlayerController? _ctrl;
  VideoPlayerController? _pendingController;
  final Map<VideoPlayerController, Future<void>> _controllerDisposals = {};
  Duration _duration = Duration.zero;
  List<Post> _queue = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AweAudioService.delegate = this;
    unawaited(AweAudioService.init());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _start();
    });
  }

  /// 被其它页面（设置 / 搜索 / 评论面板等）盖住时立即暂停音频，回来再续播，
  /// 避免离开听抖音后还在背后出声。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    if (_routeVisible == visible) return;
    _routeVisible = visible;
    final ctrl = _ctrl;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (!visible) {
      if (ctrl.value.isPlaying) {
        _pausedByRoute = true;
        ctrl.pause();
        if (mounted) setState(() => _playing = false);
        _publishAudio(force: true);
      }
    } else if (_pausedByRoute) {
      _pausedByRoute = false;
      ctrl.play();
      if (mounted) setState(() => _playing = true);
      _publishAudio(force: true);
    }
  }

  List<Post> _collectQueue(AppRouter router) {
    final current = router.posts;
    final base = current.isNotEmpty
        ? current
        : router.postsOf(StreamKind.recommended);
    // 对齐 iOS Listener：跳过直播与无音源作品（图集/纯图文无音轨时用 videoUrl 兜底，仍无则跳过）
    return base
        .where(
          (p) =>
              !p.isLive &&
              ((p.musicUrl ?? '').isNotEmpty || (p.videoUrl ?? '').isNotEmpty),
        )
        .toList();
  }

  void _start() {
    if (_started) return;
    _started = true;
    final router = RouterScope.of(context, listen: false);
    final queue = _collectQueue(router);
    if (queue.isEmpty) {
      setState(() {
        _queue = const [];
        _error = '暂无可播放内容';
      });
      return;
    }
    _queue = queue;
    _index = widget.initialIndex.clamp(0, queue.length - 1);
    _loadCurrent();
  }

  String _sourceOf(Post p) {
    final music = (p.musicUrl ?? '').trim();
    if (music.isNotEmpty) return music;
    return (p.videoUrl ?? '').trim();
  }

  Future<void> _loadCurrent() async {
    if (_queue.isEmpty) return;
    final post = _queue[_index % _queue.length];
    final url = _sourceOf(post);
    if (url.isEmpty) {
      _skipNext();
      return;
    }
    final token = ++_loadToken;
    final old = _ctrl;
    final pending = _pendingController;
    _ctrl = null;
    _pendingController = null;
    if (old != null) await _releaseController(old);
    if (pending != null && !identical(pending, old)) {
      await _releaseController(pending);
    }
    if (!mounted || token != _loadToken) return;
    setState(() {
      _loading = true;
      _error = null;
      _progress = 0.0;
      _duration = Duration(
        seconds: post.durationSeconds > 0 ? post.durationSeconds : 0,
      );
    });
    _publishAudio(force: true);
    VideoPlayerController? candidate;
    try {
      candidate = VideoPlayerController.networkUrl(
        Uri.parse(url),
        httpHeaders: AppFeed.mediaHeaders,
      );
      _pendingController = candidate;
      await candidate.initialize().timeout(const Duration(seconds: 25));
      if (!mounted || token != _loadToken) {
        if (identical(_pendingController, candidate)) _pendingController = null;
        await _releaseController(candidate);
        return;
      }
      _ctrl = candidate;
      if (identical(_pendingController, candidate)) _pendingController = null;
      candidate.addListener(_onVideoTick);
      await candidate.setPlaybackSpeed(_rate).timeout(
        const Duration(seconds: 8),
      );
      if (!mounted || token != _loadToken || !identical(_ctrl, candidate)) {
        if (identical(_ctrl, candidate)) _ctrl = null;
        await _releaseController(candidate);
        return;
      }
      if (!_routeVisible) {
        _pausedByRoute = true;
        setState(() {
          _loading = false;
          _playing = false;
        });
        _publishAudio(force: true);
        return;
      }
      await candidate.play().timeout(const Duration(seconds: 12));
      if (!mounted || token != _loadToken || !identical(_ctrl, candidate)) {
        if (identical(_ctrl, candidate)) _ctrl = null;
        await _releaseController(candidate);
        return;
      }
      setState(() {
        _loading = false;
        _playing = true;
      });
      _publishAudio(force: true);
    } catch (e) {
      final failed = candidate;
      if (failed != null) {
        if (identical(_ctrl, failed)) _ctrl = null;
        if (identical(_pendingController, failed)) _pendingController = null;
        await _releaseController(failed);
      }
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loading = false;
        _playing = false;
        _error = '音频加载失败';
      });
      _publishAudio(force: true);
      // 当前源失败时自动尝试下一首（最多一圈）
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (mounted && token == _loadToken) _skipNext();
      });
    }
  }

  Future<void> _releaseController(VideoPlayerController ctrl) {
    final existing = _controllerDisposals[ctrl];
    if (existing != null) return existing;
    late final Future<void> task;
    task = () async {
      ctrl.removeListener(_onVideoTick);
      try {
        await ctrl.pause();
      } catch (_) {}
      try {
        await ctrl.dispose();
      } catch (_) {}
    }().whenComplete(() {
      if (identical(_controllerDisposals[ctrl], task)) {
        _controllerDisposals.remove(ctrl);
      }
    });
    _controllerDisposals[ctrl] = task;
    return task;
  }

  void _onVideoTick() {
    final ctrl = _ctrl;
    if (!mounted || ctrl == null) return;
    final v = ctrl.value;
    if (!v.isInitialized) return;
    final dur = v.duration;
    final pos = v.position;
    final total = dur.inMilliseconds > 0 ? dur : _duration;
    final progress = total.inMilliseconds > 0
        ? pos.inMilliseconds / total.inMilliseconds
        : 0.0;
    final ended =
        total.inMilliseconds > 0 &&
        pos.inMilliseconds >= total.inMilliseconds - 250 &&
        !v.isPlaying;
    if (ended) {
      _skipNext();
      return;
    }
    setState(() {
      if (total.inMilliseconds > 0) _duration = total;
      _progress = progress.clamp(0.0, 1.0);
      _playing = v.isPlaying;
    });
    _publishAudio();
  }

  void _skipNext() {
    if (_queue.length <= 1) {
      // 单曲循环：回到开头重新播放
      _ctrl?.seekTo(Duration.zero);
      if (_routeVisible) _ctrl?.play();
      return;
    }
    _index = (_index + 1) % _queue.length;
    _loadCurrent();
  }

  void _skipPrev() {
    if (_queue.isEmpty) return;
    _index = (_index - 1 + _queue.length) % _queue.length;
    _loadCurrent();
  }

  void _togglePlay() {
    final ctrl = _ctrl;
    if (ctrl == null || !ctrl.value.isInitialized) {
      if (!_loading) _loadCurrent();
      return;
    }
    if (ctrl.value.isPlaying) {
      ctrl.pause();
      setState(() => _playing = false);
    } else {
      ctrl.play();
      setState(() => _playing = true);
    }
    _publishAudio(force: true);
  }

  void _cycleRate() {
    final next = _rates[(_rates.indexOf(_rate) + 1) % _rates.length];
    setState(() => _rate = next);
    _ctrl?.setPlaybackSpeed(next);
  }

  void _seekFraction(double fraction) {
    final f = fraction.clamp(0.0, 1.0);
    setState(() => _progress = f);
    final ctrl = _ctrl;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final total = _duration.inMilliseconds > 0
        ? _duration
        : ctrl.value.duration;
    if (total.inMilliseconds <= 0) return;
    ctrl.seekTo(Duration(milliseconds: (total.inMilliseconds * f).round()));
    _publishAudio(force: true);
  }

  /// 后台 / 锁屏继续播放（由 audio_service 前台服务 + MediaSession 保活），
  /// 不再在切到后台时暂停；声音只在离开本页（dispose）或被其它页面盖住时停。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
  }

  Duration _bufferedEnd(VideoPlayerController? ctrl) {
    if (ctrl == null || !ctrl.value.isInitialized) return Duration.zero;
    var end = Duration.zero;
    for (final range in ctrl.value.buffered) {
      if (range.end > end) end = range.end;
    }
    return end;
  }

  void _publishAudio({bool force = false}) {
    if (_queue.isEmpty) return;
    final post = _queue[_index % _queue.length];
    final ctrl = _ctrl;
    var total = _duration;
    if (total.inMilliseconds <= 0 && ctrl != null) {
      total = ctrl.value.duration;
    }
    var pos = Duration.zero;
    if (ctrl != null && ctrl.value.isInitialized) {
      pos = ctrl.value.position;
    } else if (total.inMilliseconds > 0) {
      pos = Duration(milliseconds: (total.inMilliseconds * _progress).round());
    }
    var title = post.words.trim();
    if (title.isEmpty) title = post.author.name;
    if (title.length > 60) title = '${title.substring(0, 60)}…';
    AweAudioService.publish(
      id: post.id,
      title: title,
      artist: post.author.name,
      artUrl: post.coverUrl,
      position: pos,
      duration: total,
      playing: _playing,
      bufferedPosition: _bufferedEnd(ctrl),
      processingState: _error != null
          ? AudioProcessingState.error
          : (_loading
                ? AudioProcessingState.loading
                : (ctrl?.value.isBuffering == true
                      ? AudioProcessingState.buffering
                      : AudioProcessingState.ready)),
      speed: _rate,
      force: force,
    );
  }

  @override
  Future<void> audioPlay() async {
    final ctrl = _ctrl;
    if (ctrl == null || !ctrl.value.isInitialized) {
      if (!_loading) _loadCurrent();
      return;
    }
    await ctrl.play();
    if (mounted) setState(() => _playing = true);
    _publishAudio(force: true);
  }

  @override
  Future<void> audioPause() async {
    final ctrl = _ctrl;
    if (ctrl != null && ctrl.value.isInitialized) {
      await ctrl.pause();
    }
    if (mounted) setState(() => _playing = false);
    _publishAudio(force: true);
  }

  @override
  Future<void> audioSeek(Duration position) async {
    final ctrl = _ctrl;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    await ctrl.seekTo(position);
    if (mounted) {
      final total = _duration.inMilliseconds > 0
          ? _duration.inMilliseconds
          : ctrl.value.duration.inMilliseconds;
      setState(() {
        _progress = total > 0
            ? (position.inMilliseconds / total).clamp(0.0, 1.0)
            : 0.0;
      });
    }
    _publishAudio(force: true);
  }

  @override
  Future<void> audioSkipNext() async {
    _skipNext();
  }

  @override
  Future<void> audioSkipPrevious() async {
    _skipPrev();
  }

  @override
  Future<void> audioSetSpeed(double speed) async {
    final next = speed.clamp(0.5, 3.0);
    _rate = next;
    await _ctrl?.setPlaybackSpeed(next);
    if (mounted) setState(() {});
    _publishAudio(force: true);
  }

  @override
  Duration get audioPosition => _ctrl?.value.position ?? Duration.zero;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(AweAudioService.detach(this));
    _loadToken++;
    final ctrl = _ctrl;
    final pending = _pendingController;
    _ctrl = null;
    _pendingController = null;
    if (ctrl != null) unawaited(_releaseController(ctrl));
    if (pending != null && !identical(pending, ctrl)) {
      unawaited(_releaseController(pending));
    }
    super.dispose();
  }

  String _fmt(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    // 首次进入前的占位：保持订阅 router，队列为空时展示空态
    if (_queue.isEmpty) {
      return Theme(
        data: AweTheme.dark(),
        child: Surface(
          color: AweColors.pageDark,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _error ?? '暂无可播放内容',
                  style: const TextStyle(
                    color: Color(0x99FFFFFF),
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 16),
                AweGlassPill(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  style: AweGlassStyle.regular(AweTheme.dark().colorScheme),
                  onTap: () => Navigator.of(context).maybePop(),
                  child: const Text(
                    '返回',
                    style: TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final post = _queue[_index % _queue.length];
    final totalSec =
        (_duration.inMilliseconds > 0
                ? (_duration.inMilliseconds / 1000).round()
                : (post.durationSeconds > 0 ? post.durationSeconds : 0))
            .clamp(1, 36000);
    final currentSec = (_progress * totalSec).round().clamp(0, totalSec);
    final rateLabel = _rate == _rate.roundToDouble()
        ? '${_rate.toInt()}x'
        : '${_rate}x';

    return Theme(
      data: AweTheme.dark(),
      child: Surface(
        color: AweColors.pageDark,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 深色环境渐变背景
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    post.gradient.first.withValues(alpha: 0.72),
                    const Color(0xFF0E0E12),
                    const Color(0xFF09090C),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(24, topPad + 12, 24, bottomPad + 28),
              child: Column(
                children: [
                  // 顶部返回与模式标识：与设置/搜索页一致，走 prism 玻璃进出场
                  // （BarItemPresence 弹簧：1.2→1 + 淡入，返回键与倍速胶囊不会硬切）
                  LiquidGlassGroup(
                    child: Row(
                      children: [
                        BarItemPresence(
                          child: AweGlassPill(
                            height: 40,
                            padding: EdgeInsets.zero,
                            style: AweGlassStyle.regular(
                              AweTheme.dark().colorScheme,
                            ),
                            onTap: () => Navigator.of(context).maybePop(),
                            child: const SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: Icon(
                                  AweGlyphs.back,
                                  size: 20,
                                  color: Color(0xFFFFFFFF),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        BarItemPresence.title(
                          child: const Text(
                            '听抖音',
                            style: TextStyle(
                              color: Color(0xFFFFFFFF),
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const Spacer(),
                        BarItemPresence(
                          child: AweGlassPill(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            style: AweGlassStyle.regular(
                              AweTheme.dark().colorScheme,
                            ),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              _cycleRate();
                            },
                            child: Text(
                              rateLabel,
                              style: const TextStyle(
                                color: Color(0xFFFFFFFF),
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  // 封面卡片
                  Container(
                    width: 248,
                    height: 248,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: post.gradient,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 36,
                          offset: Offset(0, 18),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (post.coverUrl != null && post.coverUrl!.isNotEmpty)
                          Image.network(
                            post.coverUrl!,
                            cacheWidth: 640,
                            headers: AppFeed.mediaHeaders,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Center(
                              child: Icon(
                                AweGlyphs.headphones,
                                size: 64,
                                color: Color(0x88FFFFFF),
                              ),
                            ),
                          )
                        else
                          const Center(
                            child: Icon(
                              AweGlyphs.headphones,
                              size: 64,
                              color: Color(0x88FFFFFF),
                            ),
                          ),
                        if (_loading)
                          const Align(
                            alignment: Alignment.bottomCenter,
                            child: Padding(
                              padding: EdgeInsets.only(bottom: 14),
                              child: Text(
                                '正在加载音频…',
                                style: TextStyle(
                                  color: Color(0xCCFFFFFF),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  // 标题与作者
                  Text(
                    post.words.isEmpty ? '无标题音频' : post.words,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AweAvatar(author: post.author, size: 22),
                      const SizedBox(width: 8),
                      Text(
                        post.author.name,
                        style: const TextStyle(
                          color: Color(0xB3FFFFFF),
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  // 进度条与逐位滚动时间
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final w = constraints.maxWidth;
                      void seekTo(double dx) => _seekFraction(dx / w);
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: (d) =>
                            seekTo(d.localPosition.dx),
                        onHorizontalDragEnd: (_) {
                          final ctrl = _ctrl;
                          if (ctrl != null && _playing) ctrl.play();
                        },
                        onTapDown: (d) => seekTo(d.localPosition.dx),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              Container(
                                height: 4,
                                width: w,
                                decoration: BoxDecoration(
                                  color: const Color(0x33FFFFFF),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              Container(
                                height: 4,
                                width: w * _progress.clamp(0.0, 1.0),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFFFFF),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      AweNumericText(
                        _fmt(currentSec),
                        style: const TextStyle(
                          color: Color(0x99FFFFFF),
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        _fmt(totalSec),
                        style: const TextStyle(
                          color: Color(0x99FFFFFF),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  // 播放控制
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AweGlassPill(
                        height: 52,
                        padding: EdgeInsets.zero,
                        style: AweGlassStyle.regular(
                          AweTheme.dark().colorScheme,
                        ),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _skipPrev();
                        },
                        child: const SizedBox(
                          width: 52,
                          height: 52,
                          child: Center(
                            child: Icon(
                              AweGlyphs.back,
                              size: 22,
                              color: Color(0xFFFFFFFF),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 24),
                      AweGlassPill(
                        height: 68,
                        padding: EdgeInsets.zero,
                        style: AweGlassStyle.regular(
                          AweTheme.dark().colorScheme,
                        ),
                        onTap: () {
                          HapticFeedback.lightImpact();
                          _togglePlay();
                        },
                        child: SizedBox(
                          width: 68,
                          height: 68,
                          child: Center(
                            child: AweSymbolReplace(
                              glyph: _playing
                                  ? AweGlyphs.pause
                                  : AweGlyphs.play,
                              size: 28,
                              color: const Color(0xFFFFFFFF),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 24),
                      AweGlassPill(
                        height: 52,
                        padding: EdgeInsets.zero,
                        style: AweGlassStyle.regular(
                          AweTheme.dark().colorScheme,
                        ),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _skipNext();
                        },
                        child: const SizedBox(
                          width: 52,
                          height: 52,
                          child: Center(
                            child: Icon(
                              AweGlyphs.forward,
                              size: 22,
                              color: Color(0xFFFFFFFF),
                            ),
                          ),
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
    );
  }
}
