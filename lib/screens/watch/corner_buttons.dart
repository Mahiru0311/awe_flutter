// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

class ToolStripItem {
  const ToolStripItem({
    required this.title,
    required this.glyph,
    required this.onTap,
  });

  final String title;
  final IconData glyph;
  final VoidCallback onTap;
}

/// 1:1 复刻 Awe/Feed/CornerButtons.swift + Shared/ToolStrip.swift：
/// - 放在右下角拇指热区的竖排 50×104 液态玻璃胶囊
/// - 上半格：工具按钮（点一下展开，或按住 180ms / 滑动 >12dp 直接往上滑选工具，松手触发）
/// - 下半格：私信 / 返回（带未读红点角标）
class CornerButtons extends StatefulWidget {
  const CornerButtons({
    super.key,
    required this.tools,
    required this.secondaryGlyph,
    required this.secondaryLabel,
    required this.onSecondaryTap,
    this.badge = 0,
    this.visible = true,
    this.onOpenChanged,
    this.closeSignal = 0,
  });

  final List<ToolStripItem> tools;
  final IconData secondaryGlyph;
  final String secondaryLabel;
  final VoidCallback onSecondaryTap;
  final int badge;
  final bool visible;
  final ValueChanged<bool>? onOpenChanged;
  /// 父级点外部区域收起工具条：递增该值即可
  final int closeSignal;

  static const double width = 50;
  static const double height = 104;
  static const double _stripWidth = 48;
  static const double _cellHeight = 46;

  @override
  State<CornerButtons> createState() => _CornerButtonsState();
}

class _CornerButtonsState extends State<CornerButtons> {
  bool _isOpen = false;
  bool _isHolding = false;
  int? _targetIndex;
  Timer? _holdTimer;
  Offset? _downPos;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(CornerButtons oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.closeSignal != widget.closeSignal) {
      close();
      return;
    }
    if (!widget.visible && (_isOpen || _isHolding)) {
      _holdTimer?.cancel();
      _isOpen = false;
      _isHolding = false;
      _targetIndex = null;
      _downPos = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onOpenChanged?.call(false);
      });
    }
  }

  void _notifyOpen(bool open) {
    widget.onOpenChanged?.call(open);
  }

  /// 强制收起（父级点击外部区域时调用）
  void close() {
    _holdTimer?.cancel();
    _downPos = null;
    if (_isOpen || _isHolding) {
      setState(() {
        _isOpen = false;
        _isHolding = false;
        _targetIndex = null;
      });
    }
  }

  int? _pointedFromDelta(Offset delta) {
    // 对齐 ToolStrip.swift：手指横向偏出按钮中心 110dp 外视为取消
    if (delta.dx.abs() >= 110) return null;
    // 工具条向上展开：从按钮中心(26) + 间距(10) + 底边(1) = 37dp 起算
    final up = -delta.dy - 37;
    if (up < 0) return null;
    final idxFromBottom = (up / CornerButtons._cellHeight).floor();
    final idx = widget.tools.length - 1 - idxFromBottom;
    if (idx < 0 || idx >= widget.tools.length) return null;
    return idx;
  }

  void _onToolDown(PointerDownEvent e) {
    _downPos = e.localPosition;
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted || _downPos == null) return;
      HapticFeedback.lightImpact();
      setState(() {
        _isHolding = true;
        _targetIndex = null;
      });
    });
  }

  void _onToolMove(PointerMoveEvent e) {
    final start = _downPos;
    if (start == null) return;
    final delta = e.localPosition - start;
    if (!_isHolding && delta.distance > 12) {
      _holdTimer?.cancel();
      HapticFeedback.lightImpact();
      _isHolding = true;
    }
    if (_isHolding) {
      final next = _pointedFromDelta(delta);
      if (next != _targetIndex) {
        if (next != null) HapticFeedback.selectionClick();
        setState(() => _targetIndex = next);
      }
    }
  }

  void _onToolUp(PointerUpEvent e) {
    _holdTimer?.cancel();
    _downPos = null;
    if (_isHolding) {
      final picked = _targetIndex;
      setState(() {
        _isHolding = false;
        _targetIndex = null;
        _isOpen = false;
      });
      _notifyOpen(false);
      if (picked != null) {
        widget.tools[picked].onTap();
      }
    } else {
      HapticFeedback.lightImpact();
      final next = !_isOpen;
      setState(() => _isOpen = next);
      _notifyOpen(next);
    }
  }

  void _onToolCancel(PointerCancelEvent e) {
    _holdTimer?.cancel();
    _downPos = null;
    if (_isHolding) {
      setState(() {
        _isHolding = false;
        _targetIndex = null;
      });
      _notifyOpen(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final showStrip = _isOpen || _isHolding;
    final stripHeight = widget.tools.length * CornerButtons._cellHeight + 2;

    return AweGlassFade(
      visible: widget.visible,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // 向上展开的玻璃工具条（ToolStrip.swift）
          if (showStrip)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_targetIndex != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0x99000000),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Text(
                            widget.tools[_targetIndex!].title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 300),
                    curve: AweMotion.springCurve(AweMotion.droplet),
                    builder: (context, t, child) => ClipRect(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        heightFactor: t.clamp(0.02, 1.0),
                        child: Transform.scale(
                          scale: 0.86 + 0.14 * t,
                          alignment: Alignment.bottomCenter,
                          child: child,
                        ),
                      ),
                    ),
                    child: AweGlassSurface(
                      borderRadius: BorderRadius.circular(24),
                      child: SizedBox(
                        width: CornerButtons._stripWidth,
                        height: stripHeight,
                        child: Stack(
                          children: [
                            // 跟随手指的白色圆点高亮
                            if (_targetIndex != null)
                              AnimatedPositioned(
                                duration: const Duration(milliseconds: 180),
                                curve: Curves.easeOutCubic,
                                top: _targetIndex! * CornerButtons._cellHeight +
                                    (CornerButtons._cellHeight - 38) / 2 +
                                    1,
                                left: 5,
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                            Column(
                              children: [
                                for (int i = 0; i < widget.tools.length; i++)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      setState(() => _isOpen = false);
                                      _notifyOpen(false);
                                      widget.tools[i].onTap();
                                    },
                                    child: SizedBox(
                                      width: CornerButtons._stripWidth,
                                      height: CornerButtons._cellHeight,
                                      child: Center(
                                        child: Icon(
                                          widget.tools[i].glyph,
                                          size: 19,
                                          color: _targetIndex == i
                                              ? const Color(0xFF161823)
                                              : Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // 右下角 50×104 竖排双键液态玻璃胶囊（CornerButtons.swift）
          LiquidGlass(
            style: AweGlassStyle.regular(scheme),
            borderRadius: BorderRadius.circular(25),
            child: SizedBox(
              width: CornerButtons.width,
              height: CornerButtons.height,
              child: Column(
                children: [
                  Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: _onToolDown,
                    onPointerMove: _onToolMove,
                    onPointerUp: _onToolUp,
                    onPointerCancel: _onToolCancel,
                    child: SizedBox(
                      width: CornerButtons.width,
                      height: CornerButtons.height / 2,
                      child: Center(
                        child: AweSymbolReplace(
                          glyph: showStrip ? AweGlyphs.close : AweGlyphs.sliders,
                          size: 18,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onSecondaryTap,
                    child: SizedBox(
                      width: CornerButtons.width,
                      height: CornerButtons.height / 2,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Icon(
                            widget.secondaryGlyph,
                            size: 18,
                            color: Colors.white,
                          ),
                          if (widget.badge > 0)
                            Positioned(
                              top: 8,
                              right: 6,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: AweColors.brand,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 1,
                                  ),
                                  child: AweNumericText(
                                    widget.badge > 99
                                        ? '99+'
                                        : '${widget.badge}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
