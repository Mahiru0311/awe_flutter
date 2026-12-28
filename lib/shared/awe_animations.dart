// SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'glass_surface.dart';

/// 1:1 对应 Awe 的 .contentTransition(.symbolEffect(.replace))
/// 可选 bounce（每次 bounceValue 增加时叠加 prism_ui 的 riseAndFall 弹性脉冲）
class AweSymbolReplace extends StatefulWidget {
  const AweSymbolReplace({
    super.key,
    required this.glyph,
    this.size = 20,
    this.color,
    this.fill = 0,
    this.bounceValue = 0,
    this.duration = const Duration(milliseconds: 220),
  });

  final Glyph glyph;
  final double size;
  final Color? color;
  final double fill;
  final int bounceValue;
  final Duration duration;

  @override
  State<AweSymbolReplace> createState() => _AweSymbolReplaceState();
}

class _AweSymbolReplaceState extends State<AweSymbolReplace>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounce = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  @override
  void didUpdateWidget(covariant AweSymbolReplace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bounceValue != oldWidget.bounceValue) {
      _bounce.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _bounce,
      builder: (context, child) {
        final bump =
            _bounce.isAnimating ? 0.30 * AweMotion.pulse(_bounce.value) : 0.0;
        return Transform.scale(scale: 1.0 + bump, child: child);
      },
      child: AnimatedSwitcher(
        duration: widget.duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.62, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey('${identityHashCode(widget.glyph)}_${widget.fill}_${widget.color?.toARGB32()}'),
          child: GlyphIcon(
            widget.glyph,
            size: widget.size,
            color: widget.color,
            fill: widget.fill,
          ),
        ),
      ),
    );
  }
}

/// 直接复用 prism_ui/lib/icons/animated_glyph.dart 的 AnimatedGlyph（350ms 填充过渡 + sin(π·t)*0.1 弹出缩放）
class AweAnimatedGlyph extends StatelessWidget {
  const AweAnimatedGlyph({
    super.key,
    required this.glyph,
    required this.filled,
    this.size = 22,
    this.color,
  });

  final Glyph glyph;
  final bool filled;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconTheme(
      data: IconThemeData(
        size: size,
        color: color ?? ColorScheme.of(context).onSurface,
      ),
      child: AnimatedGlyph(glyph: glyph, filled: filled),
    );
  }
}

/// 1:1 对应 Awe 的 .contentTransition(.numericText())
/// 用于倍速值、点赞数、页码、主页数据等数字滚动过渡
class AweNumericText extends StatelessWidget {
  const AweNumericText(
    this.text, {
    super.key,
    this.style,
    this.duration = const Duration(milliseconds: 220),
  });

  final String text;
  final TextStyle? style;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = (style ?? const TextStyle()).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final chars = text.split('');
    return ClipRect(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < chars.length; i++)
            _DigitSlot(
              key: ValueKey('slot-${chars.length - i}'),
              char: chars[i],
              style: effectiveStyle,
              duration: duration,
            ),
        ],
      ),
    );
  }
}

class _DigitSlot extends StatelessWidget {
  const _DigitSlot({
    super.key,
    required this.char,
    required this.style,
    required this.duration,
  });

  final String char;
  final TextStyle style;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final isDigit = char.codeUnitAt(0) >= 48 && char.codeUnitAt(0) <= 57;
    if (!isDigit) {
      return Text(char, style: style, softWrap: false);
    }
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) {
        final incoming = child.key == ValueKey(char);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: Offset(0, incoming ? 0.55 : -0.55),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        );
      },
      child: Text(
        char,
        key: ValueKey(char),
        style: style,
        softWrap: false,
      ),
    );
  }
}

/// 1:1 对应 SearchHome.swift 中的 .symbolEffect(.rotate) 刷新旋转图标
class AweSpinGlyph extends StatefulWidget {
  const AweSpinGlyph({
    super.key,
    required this.glyph,
    required this.trigger,
    this.size = 16,
    this.color,
  });

  final Glyph glyph;
  final int trigger;
  final double size;
  final Color? color;

  @override
  State<AweSpinGlyph> createState() => _AweSpinGlyphState();
}

class _AweSpinGlyphState extends State<AweSpinGlyph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void didUpdateWidget(covariant AweSpinGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger != oldWidget.trigger) {
      _spin.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _spin,
      builder: (context, child) => Transform.rotate(
        angle: Curves.easeOutCubic.transform(_spin.value) * math.pi * 2,
        child: child,
      ),
      child: GlyphIcon(
        widget.glyph,
        size: widget.size,
        color: widget.color,
      ),
    );
  }
}
