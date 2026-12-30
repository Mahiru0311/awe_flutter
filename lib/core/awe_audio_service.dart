// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';

/// 听抖音在后台 / 锁屏 / 通知栏的媒体会话回调。
/// ListenScreen 实现这些方法并把自身挂到 [AweAudioService.delegate]。
abstract class AweAudioDelegate {
  Future<void> audioPlay();
  Future<void> audioPause();
  Future<void> audioSeek(Duration position);
  Future<void> audioSkipNext();
  Future<void> audioSkipPrevious();
  Future<void> audioSetSpeed(double speed);
  Duration get audioPosition;
}

/// 全局后台音频服务：audio_service 负责 MediaSession（通知栏 / 锁屏 / 蓝牙耳机按键）
/// 与音频焦点；实际解码播放仍由 ListenScreen 的 video_player 实例完成，
/// 这里只转发控制并把播放状态 / 元数据发布给系统媒体会话。
abstract final class AweAudioService {
  static AweAudioHandler? _handler;
  static Future<void>? _initTask;
  static AweAudioDelegate? delegate;

  static bool _lastPlaying = false;
  static double _lastSpeed = 1.0;
  static String? _lastId;
  static Duration _lastPosition = Duration.zero;
  static Duration _lastBufferedPosition = Duration.zero;
  static AudioProcessingState? _lastProcessingState;

  static Future<void> init() {
    if (_handler != null) return Future<void>.value();
    final running = _initTask;
    if (running != null) return running;
    final task = _initInternal();
    _initTask = task;
    return task.whenComplete(() {
      if (identical(_initTask, task)) _initTask = null;
    });
  }

  static Future<void> _initInternal() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } catch (_) {
      // 音频会话配置失败不影响前台播放；后续进入听抖音仍可重试。
    }
    try {
      _handler = await AudioService.init(
        builder: () => AweAudioHandler(),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.huami.awe.playback',
          androidNotificationChannelName: '听抖音',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
          androidNotificationIcon: 'mipmap/ic_launcher',
        ),
      );
    } catch (_) {
      // 不锁死初始化状态；下一次进入页面时允许重新尝试。
      _handler = null;
    }
  }

  static bool get available => _handler != null;

  static Future<void> detach(AweAudioDelegate owner) async {
    if (delegate != owner) return;
    delegate = null;
    _lastId = null;
    final h = _handler;
    if (h == null) return;
    try {
      await h.stop();
    } catch (_) {
      // 忽略
    }
  }

  /// 发布当前播放状态；内部按曲目 / 播放态 / 倍速变化或 ~1s 节流更新通知栏。
  static void publish({
    required String id,
    required String title,
    required String artist,
    String? artUrl,
    required Duration position,
    required Duration duration,
    required bool playing,
    Duration bufferedPosition = Duration.zero,
    AudioProcessingState processingState = AudioProcessingState.ready,
    double speed = 1.0,
    bool force = false,
  }) {
    final h = _handler;
    if (h == null) return;
    final itemChanged = id != _lastId;
    final stateChanged =
        playing != _lastPlaying ||
        speed != _lastSpeed ||
        processingState != _lastProcessingState;
    final posChanged =
        (position - _lastPosition).inMilliseconds.abs() >= 900 ||
        position.inMilliseconds == 0;
    final bufferChanged =
        (bufferedPosition - _lastBufferedPosition).inMilliseconds.abs() >= 900;
    if (!force && !itemChanged && !stateChanged && !posChanged && !bufferChanged) return;
    _lastId = id;
    _lastPlaying = playing;
    _lastSpeed = speed;
    _lastPosition = position;
    _lastBufferedPosition = bufferedPosition;
    _lastProcessingState = processingState;
    try {
      if (itemChanged || force) {
        h.mediaItem.add(
          MediaItem(
            id: id,
            album: '听抖音',
            title: title,
            artist: artist,
            artUri: (artUrl != null && artUrl.isNotEmpty)
                ? Uri.tryParse(artUrl)
                : null,
            duration: duration > Duration.zero ? duration : null,
          ),
        );
      }
      h.playbackState.add(
        PlaybackState(
          controls: [
            MediaControl.skipToPrevious,
            if (playing) MediaControl.pause else MediaControl.play,
            MediaControl.skipToNext,
          ],
          systemActions: const {
            MediaAction.seek,
            MediaAction.seekForward,
            MediaAction.seekBackward,
          },
          androidCompactActionIndices: const [0, 1, 2],
          processingState: processingState,
          playing: playing,
          updatePosition: position,
          bufferedPosition: bufferedPosition > duration
              ? duration
              : bufferedPosition,
          speed: speed,
          queueIndex: 0,
        ),
      );
    } catch (_) {
      // 通道异常不影响前台播放
    }
  }
}

class AweAudioHandler extends BaseAudioHandler with SeekHandler {
  @override
  Future<void> play() async {
    await AweAudioService.delegate?.audioPlay();
  }

  @override
  Future<void> pause() async {
    await AweAudioService.delegate?.audioPause();
  }

  @override
  Future<void> seek(Duration position) async {
    await AweAudioService.delegate?.audioSeek(position);
  }

  @override
  Future<void> skipToNext() async {
    await AweAudioService.delegate?.audioSkipNext();
  }

  @override
  Future<void> skipToPrevious() async {
    await AweAudioService.delegate?.audioSkipPrevious();
  }

  @override
  Future<void> setSpeed(double speed) async {
    await AweAudioService.delegate?.audioSetSpeed(speed);
  }

  @override
  Future<void> stop() async {
    final d = AweAudioService.delegate;
    if (d != null) {
      try {
        await d.audioPause();
      } catch (_) {
        // 忽略
      }
    }
    await super.stop();
  }
}
