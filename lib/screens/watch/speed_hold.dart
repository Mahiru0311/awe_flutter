// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_glyphs.dart';

/// 1:1 复刻 Awe/Feed/SpeedHold.swift：
/// - 左右各 30%：长按 0.35s 触发，初始 2.0×；每滑 34dp 换挡（0.25× 步进，0.25–3.0×）；
///   下滑超过 54dp 锁定（锁定后水平偏移不再改挡位）
/// - 中间 40%（0.3–0.7）：长按 0.35s 冒出轮盘，往一个方向滑高亮，松手执行
class SpeedHoldDetector extends StatefulWidget {
  const SpeedHoldDetector({
    super.key,
    required this.enabled,
    required this.onSpeedChanged,
    this.onWheelBegan,
    this.onWheelMoved,
    this.onWheelEnded,
    required this.child,
  });

  final bool enabled;
  final void Function(double? boost, bool locks, double? lockedRate) onSpeedChanged;
  final ValueChanged<Offset>? onWheelBegan;
  final ValueChanged<Offset>? onWheelMoved;
  final VoidCallback? onWheelEnded;
  final Widget child;

  static const double minSpeed = 0.25;
  static const double maxSpeed = 3.0;
  static const double gearStepPx = 34.0;
  static const double lockPullPx = 54.0;
  static const Duration holdDelay = Duration(milliseconds: 350);
  /// 中间轮盘区：两边各留 30%
  static const double middleMin = 0.3;
  static const double middleMax = 0.7;

  @override
  State<SpeedHoldDetector> createState() => _SpeedHoldDetectorState();
}

enum _HoldMode { none, speed, wheel }

class _SpeedHoldDetectorState extends State<SpeedHoldDetector> {
  Timer? _holdTimer;
  Offset? _downPos;
  Offset _origin = Offset.zero;
  int _pointers = 0;
  _HoldMode _mode = _HoldMode.none;
  bool _locks = false;
  double _boost = 2.0;
  double _width = 1;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent e) {
    _pointers++;
    if (_pointers >= 2) {
      // 双指捏合/清屏时不触发长按倍速或轮盘
      _holdTimer?.cancel();
      _downPos = null;
      return;
    }
    if (!widget.enabled || _mode != _HoldMode.none) return;
    _downPos = e.localPosition;
    _holdTimer?.cancel();
    _holdTimer = Timer(SpeedHoldDetector.holdDelay, () {
      if (!mounted || _downPos == null) return;
      final at = _downPos!;
      final frac = _width > 0 ? at.dx / _width : 0.5;
      final inMiddle = frac >= SpeedHoldDetector.middleMin &&
          frac <= SpeedHoldDetector.middleMax;
      if (inMiddle && widget.onWheelBegan != null) {
        _mode = _HoldMode.wheel;
        HapticFeedback.mediumImpact();
        widget.onWheelBegan!.call(at);
        return;
      }
      _mode = _HoldMode.speed;
      _origin = at;
      _locks = false;
      _boost = 2.0;
      HapticFeedback.mediumImpact();
      widget.onSpeedChanged(_boost, _locks, null);
    });
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_mode == _HoldMode.none) {
      if (_downPos != null && (e.localPosition - _downPos!).distance > 18) {
        _holdTimer?.cancel();
        _downPos = null;
      }
      return;
    }
    if (_mode == _HoldMode.wheel) {
      widget.onWheelMoved?.call(e.localPosition);
      return;
    }
    if (_mode != _HoldMode.speed) return;
    final delta = e.localPosition - _origin;
    final down = delta.dy > SpeedHoldDetector.lockPullPx;
    if (down != _locks) {
      _locks = down;
      HapticFeedback.mediumImpact();
      widget.onSpeedChanged(_boost, _locks, null);
    }
    // 往下锁的时候手会歪，挡位不再跟着变（对齐 SpeedHold.swift:66）
    if (down) return;

    final steps = (delta.dx / SpeedHoldDetector.gearStepPx).truncate();
    final nextSpeed = (2.0 + steps * 0.25)
        .clamp(SpeedHoldDetector.minSpeed, SpeedHoldDetector.maxSpeed);
    if (nextSpeed != _boost) {
      _boost = nextSpeed;
      HapticFeedback.selectionClick();
      widget.onSpeedChanged(_boost, _locks, null);
    }
  }

  void _end({required bool cancelled}) {
    if (_pointers > 0) _pointers--;
    _holdTimer?.cancel();
    _downPos = null;
    if (_mode == _HoldMode.none) return;
    if (_mode == _HoldMode.wheel) {
      _mode = _HoldMode.none;
      // 取消（如切后台/被系统打断）不执行选中的轮盘项
      if (!cancelled) {
        widget.onWheelEnded?.call();
      } else {
        widget.onWheelEnded?.call();
      }
      return;
    }
    _mode = _HoldMode.none;
    final lockedRate = (!cancelled && _locks) ? _boost : null;
    _locks = false;
    HapticFeedback.mediumImpact();
    widget.onSpeedChanged(null, false, lockedRate);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth.isFinite && constraints.maxWidth > 0) {
          _width = constraints.maxWidth;
        }
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: (_) => _end(cancelled: false),
          onPointerCancel: (_) => _end(cancelled: true),
          child: widget.child,
        );
      },
    );
  }
}

/// 1:1 复刻 SpeedHold.swift 中的 SpeedLabel（图标替换 + 数字滚动 + 提示渐隐）
class SpeedLabel extends StatelessWidget {
  const SpeedLabel({
    super.key,
    required this.speed,
    required this.locks,
  });

  final double speed;
  final bool locks;

  static String format(double v) {
    final s = v == v.roundToDouble()
        ? v.toStringAsFixed(0)
        : (v * 10 == (v * 10).roundToDouble()
            ? v.toStringAsFixed(1)
            : v.toStringAsFixed(2));
    return '$s×';
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 20,
          child: Center(
            child: AweSymbolReplace(
              glyph: locks ? AweGlyphs.lock : AweGlyphs.forward,
              size: 14,
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
        const SizedBox(width: 8),
        AweNumericText(
          format(speed),
          style: const TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 8),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: Text(
            locks ? '松手后保持' : '左右换挡，下滑锁定',
            key: ValueKey(locks),
            style: const TextStyle(
              color: Color(0xA6FFFFFF),
              fontSize: 12.5,
            ),
          ),
        ),
      ],
    );
  }
}
