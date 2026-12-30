// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_glyphs.dart';

class SpeedHoldDetector extends StatefulWidget {
  const SpeedHoldDetector({
    super.key,
    required this.enabled,
    required this.onSpeedChanged,
    this.onWheelBegan,
    this.onWheelMoved,
    this.onWheelEnded,
    this.onWheelCancelled,
    required this.child,
  });

  final bool enabled;
  final void Function(double? boost, bool locks, double? lockedRate)
  onSpeedChanged;
  final ValueChanged<Offset>? onWheelBegan;
  final ValueChanged<Offset>? onWheelMoved;
  final VoidCallback? onWheelEnded;
  final VoidCallback? onWheelCancelled;
  final Widget child;

  static const double minSpeed = 0.25;
  static const double maxSpeed = 3.0;
  static const double gearStepPx = 34.0;
  static const double lockPullPx = 54.0;
  static const Duration holdDelay = Duration(milliseconds: 350);
  static const double middleMin = 0.3;
  static const double middleMax = 0.7;

  @override
  State<SpeedHoldDetector> createState() => _SpeedHoldDetectorState();
}

enum _HoldMode { none, speed, wheel }

class _SpeedHoldDetectorState extends State<SpeedHoldDetector> {
  final Set<int> _pointers = <int>{};
  _HoldMode _mode = _HoldMode.none;
  bool _locks = false;
  bool _multiTouch = false;
  double _boost = 2.0;
  double _width = 1;
  Offset _origin = Offset.zero;

  @override
  void didUpdateWidget(covariant SpeedHoldDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _cancelActiveGesture();
      _pointers.clear();
      _multiTouch = false;
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointers.add(event.pointer);
    if (_pointers.length > 1) {
      _multiTouch = true;
      _cancelActiveGesture();
    }
  }

  void _onPointerUp(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty) _multiTouch = false;
  }

  void _onLongPressStart(LongPressStartDetails details) {
    if (!widget.enabled || _multiTouch || _mode != _HoldMode.none) return;
    final origin = details.localPosition;
    final fraction = _width > 0 ? origin.dx / _width : 0.5;
    final inMiddle =
        fraction >= SpeedHoldDetector.middleMin &&
        fraction <= SpeedHoldDetector.middleMax;
    if (inMiddle && widget.onWheelBegan != null) {
      _mode = _HoldMode.wheel;
      HapticFeedback.mediumImpact();
      widget.onWheelBegan!(origin);
      return;
    }
    _mode = _HoldMode.speed;
    _origin = origin;
    _locks = false;
    _boost = 2.0;
    HapticFeedback.mediumImpact();
    widget.onSpeedChanged(_boost, _locks, null);
  }

  void _onLongPressMove(LongPressMoveUpdateDetails details) {
    if (_multiTouch) return;
    if (_mode == _HoldMode.wheel) {
      widget.onWheelMoved?.call(details.localPosition);
      return;
    }
    if (_mode != _HoldMode.speed) return;

    final delta = details.localPosition - _origin;
    final down = delta.dy > SpeedHoldDetector.lockPullPx;
    if (down != _locks) {
      _locks = down;
      HapticFeedback.mediumImpact();
      widget.onSpeedChanged(_boost, _locks, null);
    }
    if (down) return;

    final steps = (delta.dx / SpeedHoldDetector.gearStepPx).truncate();
    final nextSpeed = (2.0 + steps * 0.25).clamp(
      SpeedHoldDetector.minSpeed,
      SpeedHoldDetector.maxSpeed,
    );
    if (nextSpeed != _boost) {
      _boost = nextSpeed;
      HapticFeedback.selectionClick();
      widget.onSpeedChanged(_boost, _locks, null);
    }
  }

  void _onLongPressEnd(LongPressEndDetails details) {
    if (_multiTouch) {
      _cancelActiveGesture();
      return;
    }
    if (_mode == _HoldMode.wheel) {
      _mode = _HoldMode.none;
      widget.onWheelEnded?.call();
      return;
    }
    if (_mode == _HoldMode.speed) {
      final lockedRate = _locks ? _boost : null;
      _mode = _HoldMode.none;
      _locks = false;
      HapticFeedback.mediumImpact();
      widget.onSpeedChanged(null, false, lockedRate);
    }
  }

  void _onLongPressCancel() => _cancelActiveGesture();

  void _cancelActiveGesture() {
    final previousMode = _mode;
    _mode = _HoldMode.none;
    _locks = false;
    if (previousMode == _HoldMode.speed) {
      widget.onSpeedChanged(null, false, null);
    } else if (previousMode == _HoldMode.wheel) {
      widget.onWheelCancelled?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth.isFinite && constraints.maxWidth > 0) {
          _width = constraints.maxWidth;
        }
        return RawGestureDetector(
          gestures: widget.enabled
              ? <Type, GestureRecognizerFactory>{
                  LongPressGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        LongPressGestureRecognizer
                      >(
                        () => LongPressGestureRecognizer(
                          duration: SpeedHoldDetector.holdDelay,
                          debugOwner: this,
                        ),
                        (recognizer) {
                          recognizer
                            ..onLongPressStart = _onLongPressStart
                            ..onLongPressMoveUpdate = _onLongPressMove
                            ..onLongPressEnd = _onLongPressEnd
                            ..onLongPressCancel = _onLongPressCancel;
                        },
                      ),
                }
              : const <Type, GestureRecognizerFactory>{},
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _onPointerDown,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerUp,
            child: widget.child,
          ),
        );
      },
    );
  }
}

/// 1:1 复刻 SpeedHold.swift 中的 SpeedLabel（图标替换 + 数字滚动 + 提示渐隐）
class SpeedLabel extends StatelessWidget {
  const SpeedLabel({super.key, required this.speed, required this.locks});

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
            style: const TextStyle(color: Color(0xA6FFFFFF), fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}
