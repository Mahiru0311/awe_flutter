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
    hearts.add(
      PokeHeart(
        id: id,
        position: position,
        tiltDegrees: tilt,
        size: size,
      ),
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
/// - 头两下要求间隔 < 320ms 且距离 < 60dp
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
  Offset? _lastPos;
  Duration? _lastTime;
  bool _isPoking = false;
  Timer? _singleTapTimer;

  bool get _isBusy {
    if (!_isPoking || _lastTime == null) return false;
    final now = _now();
    return (now - _lastTime!).inMilliseconds < 800;
  }

  Duration _now() => Duration(microseconds: DateTime.now().microsecondsSinceEpoch);

  @override
  void dispose() {
    _singleTapTimer?.cancel();
    super.dispose();
  }

  void _onDown(PointerDownEvent e) {
    _starts[e.pointer] = (pos: e.localPosition, time: _now());
  }

  void _onMove(PointerMoveEvent e) {
    final s = _starts[e.pointer];
    if (s != null && (e.localPosition - s.pos).distance > 16) {
      _singleTapTimer?.cancel();
    }
  }

  void _onUp(PointerUpEvent e) {
    final s = _starts.remove(e.pointer);
    if (s == null) return;
    final now = _now();
    final dist = (e.localPosition - s.pos).distance;
    final heldMs = (now - s.time).inMilliseconds;
    // 只认定轻点（位移 < 16dp 且按住 < 350ms）
    if (dist >= 16 || heldMs >= 350) return;

    final prevTime = _lastTime;
    final prevPos = _lastPos;
    var triggeredPoke = false;

    if (prevTime != null && prevPos != null) {
      final gapMs = (now - prevTime).inMilliseconds;
      final gapDist = (e.localPosition - prevPos).distance;
      final continuing = _isPoking && gapMs < 600;
      final starting = gapMs < 320 && gapDist < 60;
      if (continuing || starting) {
        _isPoking = true;
        triggeredPoke = true;
      } else {
        _isPoking = false;
      }
    }

    _lastPos = e.localPosition;
    _lastTime = now;

    if (triggeredPoke) {
      _singleTapTimer?.cancel();
      final allowed = widget.allowPoke?.call() ?? true;
      if (allowed) {
        widget.controller.pop(e.localPosition);
        widget.onPoke(e.localPosition);
      }
      return;
    }

    // 单击延迟 280ms 触发，若期间有第二下则取消（避免点赞时误暂停）
    if (widget.onSingleTap != null && !_isBusy) {
      _singleTapTimer?.cancel();
      _singleTapTimer = Timer(const Duration(milliseconds: 280), () {
        if (mounted && !_isBusy) {
          widget.onSingleTap?.call();
        }
      });
    }
  }

  void _onCancel(PointerCancelEvent e) {
    _starts.remove(e.pointer);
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
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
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
        final t = _anim.value;
        // 对齐 Poke.swift:99-100: scale 0.4 -> 1.0 -> 1.35, opacity 0 -> 1 -> 0
        final double scale;
        final double opacity;
        if (t < 0.22) {
          final p = Curves.easeOutBack.transform((t / 0.22).clamp(0.0, 1.0));
          scale = 0.4 + 0.6 * p;
          opacity = (t / 0.16).clamp(0.0, 1.0);
        } else if (t < 0.55) {
          scale = 1.0;
          opacity = 1.0;
        } else {
          final p = Curves.easeIn.transform(((t - 0.55) / 0.45).clamp(0.0, 1.0));
          scale = 1.0 + 0.35 * p;
          opacity = 1.0 - p;
        }
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, -24 * t),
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
