// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import '../../app/models.dart';
import '../../core/app_feed.dart';

/// 1:1 复刻 Awe/Feed/VideoView.swift：
/// - 使用 video_player (Android ExoPlayer / Media3) 播放真实 MP4 视频流；
/// - 封面图垫底，视频首帧就绪后淡入覆盖，避免切换黑屏闪烁；
/// - 实时同步播放/暂停、静音/取消静音、倍速、拖动 seek 与进度回调。
class AweVideoView extends StatefulWidget {
  const AweVideoView({
    super.key,
    required this.post,
    required this.playing,
    required this.playbackSpeed,
    required this.isActive,
    this.muted = false,
    this.seekVersion = 0,
    this.seekTarget,
    this.onProgress,
  });

  final Post post;
  final bool playing;
  final double playbackSpeed;
  final bool isActive;
  final bool muted;
  final int seekVersion;
  final double? seekTarget;
  final void Function(double progress, int durationSeconds)? onProgress;

  @override
  State<AweVideoView> createState() => _AweVideoViewState();
}

class _AweVideoViewState extends State<AweVideoView> {
  VideoPlayerController? _controller;
  bool _initialized = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _initController();
  }

  Future<void> _initController() async {
    final url = widget.post.videoUrl;
    if (url == null || url.isEmpty) return;

    final ctrl = VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: AppFeed.mediaHeaders,
    );
    _controller = ctrl;

    try {
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(widget.muted ? 0.0 : 1.0);
      await ctrl.setPlaybackSpeed(widget.playbackSpeed);
      ctrl.addListener(_onTick);
      if (!mounted || !identical(_controller, ctrl)) return;
      setState(() => _initialized = true);
      if (widget.isActive && widget.playing) {
        await ctrl.play();
      }
    } catch (_) {
      if (!mounted || !identical(_controller, ctrl)) return;
      setState(() => _failed = true);
    }
  }

  void _onTick() {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || !widget.isActive) return;
    final totalMs = ctrl.value.duration.inMilliseconds;
    if (totalMs <= 0) return;
    final posMs = ctrl.value.position.inMilliseconds;
    widget.onProgress?.call(
      (posMs / totalMs).clamp(0.0, 1.0),
      (totalMs / 1000).round().clamp(1, 36000),
    );
  }

  @override
  void didUpdateWidget(AweVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.videoUrl != widget.post.videoUrl) {
      _disposeController();
      _initialized = false;
      _failed = false;
      _initController();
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
        ctrl.seekTo(Duration(milliseconds: targetMs));
      }
    }

    if (oldWidget.isActive != widget.isActive ||
        oldWidget.playing != widget.playing) {
      if (widget.isActive && widget.playing) {
        ctrl.play();
      } else {
        ctrl.pause();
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
    _disposeController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final cover = widget.post.coverUrl;

    return ColoredBox(
      color: const Color(0xFF000000),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (cover != null && cover.isNotEmpty)
            Image.network(
              cover,
              fit: BoxFit.cover,
              headers: AppFeed.mediaHeaders,
              errorBuilder: (_, __, ___) => DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: widget.post.gradient,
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
                  colors: widget.post.gradient,
                ),
              ),
            ),
          if (_initialized && ctrl != null && !_failed)
            AnimatedOpacity(
              opacity: 1.0,
              duration: const Duration(milliseconds: 180),
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: ctrl.value.size.width > 0 ? ctrl.value.size.width : 9,
                  height:
                      ctrl.value.size.height > 0 ? ctrl.value.size.height : 16,
                  child: VideoPlayer(ctrl),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
