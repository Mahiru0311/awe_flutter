// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'awe_glyphs.dart';
import '../theme/palette.dart';

/// 单颗飘出的点赞爱心数据（1:1 对齐 Awe/Shared/Poke.swift）
class PokeHeart {
  PokeHeart({
    required this.id,
    required this.position,
    required this.tiltDegrees,
    required this.size,
  });

  final int id;
  final Offset position;
  final double tiltDegrees;
  final double size;
}

/// 管理狂戳飘心状态与生命周期（1 秒自动回收，不阻塞 UI 线程）
class PokeHeartsController extends ChangeNotifier {
  final List<PokeHeart> hearts = [];
  final Map<int, Timer> _timers = {};
  final math.Random _rng = math.Random();
  int _nextId = 0;
  bool _disposed = false;

  void pop(Offset position, {double size = 88}) {
    if (_disposed) return;
    final id = _nextId++;
    final tilt = (_rng.nextDouble() * 44.0) - 22.0; // -22° ~ +22°
    while (hearts.length >= 8) {
      final expired = hearts.removeAt(0);
      _timers.remove(expired.id)?.cancel();
    }
    hearts.add(
      PokeHeart(id: id, position: position, tiltDegrees: tilt, size: size),
    );
    HapticFeedback.mediumImpact();
    notifyListeners();

    // 定时器登记在表里，dispose 时统一取消，避免页面退出后 notifyListeners 抛异常
    _timers[id] = Timer(const Duration(milliseconds: 1000), () {
      _timers.remove(id);
      if (_disposed) return;
      hearts.removeWhere((h) => h.id == id);
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    super.dispose();
  }
}

/// 1:1 复刻 Awe/Shared/Poke.swift 的 PokeRecognizer：
/// - 使用底层 Listener，永不抢占翻页/横滑手势竞技场
/// - 头两下要求间隔 < 280ms 且距离 < 60dp
/// - 进入狂戳状态后，600ms 内任意位置每戳一下都爆出一颗爱心
/// - isBusy（最后一次戳后 800ms 内）用于通知单击暂停/清屏暂时忽略
class PokeDetector extends StatefulWidget {
  const PokeDetector({
    super.key,
    required this.controller,
    required this.onPoke,
    this.onSingleTap,
    this.allowPoke,
    required this.child,
  });

  final PokeHeartsController controller;
  final ValueChanged<Offset> onPoke;
  final VoidCallback? onSingleTap;

  /// 返回 false 时本次戳不飘心也不触发点赞（例如未登录时引导登录）
  final bool Function()? allowPoke;
  final Widget child;

  @override
  State<PokeDetector> createState() => _PokeDetectorState();
}

class _PokeDetectorState extends State<PokeDetector> {
  final Map<int, ({Offset pos, Duration time})> _starts = {};
  final Set<int> _activePointers = <int>{};
  final Stopwatch _clock = Stopwatch()..start();
  Offset? _lastPos;
  Duration? _lastTime;
  bool _isPoking = false;
  bool _multiTouch = false;
  Timer? _singleTapTimer;

  Duration _now() => _clock.elapsed;

  bool get _isBusy {
    if (!_isPoking || _lastTime == null) return false;
    return (_now() - _lastTime!).inMilliseconds < 800;
  }

  @override
  void dispose() {
    _singleTapTimer?.cancel();
    super.dispose();
  }

  void _resetTapSequence() {
    _singleTapTimer?.cancel();
    _singleTapTimer = null;
    _lastPos = null;
    _lastTime = null;
    _isPoking = false;
    _multiTouch = false;
  }

  void _onDown(PointerDownEvent event) {
    if (_activePointers.isNotEmpty) {
      _multiTouch = true;
      _resetTapSequence();
      _multiTouch = true;
    }
    _activePointers.add(event.pointer);
    _starts[event.pointer] = (pos: event.localPosition, time: _now());
  }

  void _onMove(PointerMoveEvent event) {
    if (_multiTouch) return;
    final start = _starts[event.pointer];
    if (start != null && (event.localPosition - start.pos).distance > 16) {
      _resetTapSequence();
    }
  }

  void _onUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    final start = _starts.remove(event.pointer);
    if (_multiTouch) {
      if (_activePointers.isEmpty) _resetTapSequence();
      return;
    }
    if (start == null) return;

    final now = _now();
    final distance = (event.localPosition - start.pos).distance;
    final heldMs = (now - start.time).inMilliseconds;
    if (distance >= 16 || heldMs >= 350) {
      _resetTapSequence();
      return;
    }

    final previousTime = _lastTime;
    final previousPosition = _lastPos;
    var triggeredPoke = false;
    if (previousTime != null && previousPosition != null) {
      final gapMs = (now - previousTime).inMilliseconds;
      final gapDistance = (event.localPosition - previousPosition).distance;
      final continuing = _isPoking && gapMs < 600;
      final starting = gapMs < 280 && gapDistance < 60;
      if (continuing || starting) {
        _isPoking = true;
        triggeredPoke = true;
      } else {
        _isPoking = false;
      }
    }

    _lastPos = event.localPosition;
    _lastTime = now;

    if (triggeredPoke) {
      _singleTapTimer?.cancel();
      _singleTapTimer = null;
      final allowed = widget.allowPoke?.call() ?? true;
      if (allowed) {
        widget.controller.pop(event.localPosition);
        widget.onPoke(event.localPosition);
      }
      return;
    }

    if (widget.onSingleTap != null && !_isBusy) {
      _singleTapTimer?.cancel();
      _singleTapTimer = Timer(const Duration(milliseconds: 300), () {
        _singleTapTimer = null;
        if (mounted && !_isBusy) {
          widget.onSingleTap?.call();
        }
      });
    }
  }

  void _onCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    _starts.remove(event.pointer);
    if (_activePointers.isEmpty) {
      _resetTapSequence();
    } else {
      _resetTapSequence();
      _multiTouch = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onCancel,
      child: widget.child,
    );
  }
}

/// 飘心渲染层（放在 IgnorePointer + RepaintBoundary 中，不影响视频帧率）
class HeartLayer extends StatelessWidget {
  const HeartLayer({super.key, required this.controller});

  final PokeHeartsController controller;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            return Stack(
              fit: StackFit.expand,
              children: [
                for (final h in controller.hearts)
                  Positioned(
                    key: ValueKey(h.id),
                    left: h.position.dx - h.size / 2,
                    top: h.position.dy - h.size / 2,
                    child: _HeartBurst(heart: h),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HeartBurst extends StatefulWidget {
  const _HeartBurst({required this.heart});

  final PokeHeart heart;

  @override
  State<_HeartBurst> createState() => _HeartBurstState();
}

class _HeartBurstState extends State<_HeartBurst>
    with SingleTickerProviderStateMixin {
  // 对齐 Poke.swift HeartBurst：
  // - 出现：.bouncy(duration 0.3, extraBounce 0.2) 0.4 → 1.0（带回弹）
  // - 停留到 0.45s
  // - 消失：.easeIn(duration 0.35).delay(0.45) 1.0 → 1.35、透明度 1 → 0、上移 60
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  )..forward();

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tiltRad = widget.heart.tiltDegrees * math.pi / 180.0;
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, child) {
        final ms = _anim.value * 1000.0;
        final double scale;
        final double opacity;
        final double lift;
        if (ms < 300) {
          // 弹性放大：easeOutBack 近似 SwiftUI .bouncy(0.3, extraBounce 0.2) 的回弹
          final p = Curves.easeOutBack.transform((ms / 300).clamp(0.0, 1.0));
          scale = 0.4 + 0.6 * p;
          opacity = (ms / 110).clamp(0.0, 1.0);
          lift = 0;
        } else if (ms < 450) {
          scale = 1.0;
          opacity = 1.0;
          lift = 0;
        } else {
          final p = Curves.easeIn.transform(((ms - 450) / 350).clamp(0.0, 1.0));
          scale = 1.0 + 0.35 * p;
          opacity = 1.0 - p;
          lift = 60 * p;
        }
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, -lift),
            child: Transform.rotate(
              angle: tiltRad,
              child: Transform.scale(scale: scale, child: child),
            ),
          ),
        );
      },
      child: Icon(
        AweGlyphs.heart,
        size: widget.heart.size,
        color: AweColors.brand,
      ),
    );
  }
}
