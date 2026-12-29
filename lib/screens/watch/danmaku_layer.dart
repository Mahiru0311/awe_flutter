// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';
import 'danmaku_bar.dart';

typedef DanmakuItem = ({String id, String text, double offsetSec});

/// 弹幕渲染层（对应 iOS DanmakuView.swift）：
/// - 按弹幕 offsetSec 与视频当前播放秒数以 30fps 定时推进（不受进度回调 180ms 节流影响）
/// - 行数 / 颜色模式（纯白 / 随机 / 彩虹）跟随弹幕设置面板
/// - 仅绘制当前时间窗内的弹幕，IgnorePointer + RepaintBoundary 不抢触摸、不拖累视频帧率
class DanmakuLayer extends StatefulWidget {
  const DanmakuLayer({
    super.key,
    required this.items,
    required this.lanes,
    required this.colorMode,
    required this.enabled,
    required this.playing,
    required this.positionSec,
    required this.speed,
    this.topInset = 0,
    this.bottomInset = 0,
  });

  final List<DanmakuItem> items;
  final int lanes;
  final DanmakuColorMode colorMode;
  final bool enabled;
  final bool playing;
  final double positionSec;
  final double speed;
  final double topInset;
  final double bottomInset;

  static const double travelSec = 8.5;
  static const double laneHeight = 26;

  @override
  State<DanmakuLayer> createState() => _DanmakuLayerState();
}

class _DanmakuLayerState extends State<DanmakuLayer> {
  // 用 30fps 定时器而不是 vsync Ticker：120Hz 屏幕下逐 vsync 重绘画布会强制
  // 整场重新合成（实测 raf 线程 CPU 飙高、发热）；视频本身多为 30fps，弹幕
  // 30fps 平移观感一致，同时把液态玻璃捕获/整页合成从 120 次/秒降到 ~30 次/秒。
  static const Duration _frameInterval = Duration(milliseconds: 33);
  Timer? _timer;
  final Stopwatch _watch = Stopwatch();
  double _lastElapsedSec = 0;
  final ValueNotifier<double> _clock = ValueNotifier(0);
  double _virtualSec = 0;
  double _lastParentSec = 0;
  _DanmakuSchedule? _schedule;

  @override
  void initState() {
    super.initState();
    _virtualSec = widget.positionSec;
    _lastParentSec = widget.positionSec;
    _clock.value = _virtualSec;
    _syncRunning();
  }

  @override
  void didUpdateWidget(DanmakuLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 与视频进度对齐：拖进度、切作品、回退时以视频为准
    if ((widget.positionSec - _lastParentSec).abs() > 0.45 ||
        widget.items != oldWidget.items) {
      _virtualSec = widget.positionSec;
    }
    _lastParentSec = widget.positionSec;
    _clock.value = _virtualSec;
    _syncRunning();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _schedule?.dispose();
    _clock.dispose();
    super.dispose();
  }

  void _syncRunning() {
    final shouldRun = widget.enabled && widget.playing && widget.items.isNotEmpty;
    if (shouldRun && _timer == null) {
      _lastElapsedSec = 0;
      _watch
        ..reset()
        ..start();
      _timer = Timer.periodic(_frameInterval, (_) => _onTick());
    } else if (!shouldRun && _timer != null) {
      _timer?.cancel();
      _timer = null;
      _watch.stop();
    }
  }

  void _onTick() {
    if (!mounted) return;
    final now = _watch.elapsedMicroseconds / 1000000.0;
    final dt = _lastElapsedSec == 0 ? 0.0 : now - _lastElapsedSec;
    _lastElapsedSec = now;
    _virtualSec += dt * widget.speed.clamp(0.25, 3.0);
    // 只驱动画布重绘，不重建任何 Widget（弹幕再多也不拖累播放页）
    _clock.value = _virtualSec;
  }

  _DanmakuSchedule _scheduleFor({
    required double width,
    required double top,
    required int lanes,
    required double laneH,
  }) {
    final old = _schedule;
    if (old != null &&
        old.items == widget.items &&
        old.width == width &&
        old.top == top &&
        old.lanes == lanes &&
        old.laneH == laneH &&
        old.colorMode == widget.colorMode) {
      return old;
    }
    old?.dispose();
    final next = _DanmakuSchedule.build(
      items: widget.items,
      width: width,
      top: top,
      lanes: lanes,
      laneH: laneH,
      colorMode: widget.colorMode,
    );
    _schedule = next;
    return next;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.items.isEmpty) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: RepaintBoundary(
        child: ClipRect(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;
              final top = widget.topInset + 86;
              final usable =
                  (h - top - widget.bottomInset - 120).clamp(60.0, 9999.0);
              final lanes = widget.lanes.clamp(1, 8);
              final laneH = (usable / lanes).clamp(18.0, 34.0);
              final schedule = _scheduleFor(
                width: w,
                top: top,
                lanes: lanes,
                laneH: laneH,
              );
              return ValueListenableBuilder<double>(
                valueListenable: _clock,
                builder: (context, now, _) {
                  return CustomPaint(
                    size: Size(w, h),
                    painter: _DanmakuPainter(
                      schedule: schedule,
                      now: now,
                      width: w,
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 单条排好轨道的弹幕：字号/宽度/颜色只算一次，逐帧只走 GPU 平移
class _DanmakuRun {
  _DanmakuRun({
    required this.item,
    required this.lane,
    required this.width,
    required this.painter,
  });

  final DanmakuItem item;
  final int lane;
  final double width;
  final TextPainter painter;
}

/// 弹幕排轨：按时间顺序为每条弹幕挑选空闲轨道（上一尾巴离开右边缘 + 间距才复用），
/// 同一时刻多余的弹幕直接丢弃，绝不叠在一起；离屏只保留少量窗口条目。
class _DanmakuSchedule {
  _DanmakuSchedule({
    required this.items,
    required this.width,
    required this.top,
    required this.lanes,
    required this.laneH,
    required this.colorMode,
    required this.runs,
  });

  final List<DanmakuItem> items;
  final double width;
  final double top;
  final int lanes;
  final double laneH;
  final DanmakuColorMode colorMode;
  final List<_DanmakuRun> runs;

  static const int _maxInput = 360;
  static const double _gap = 28;

  static List<Color> get _randomPalette => const [
    Color(0xFFFFD166),
    Color(0xFFEF476F),
    Color(0xFF06D6A0),
    Color(0xFF4CC9F0),
    Color(0xFFFFF3B0),
    Color(0xFFF78C6B),
  ];

  static Color colorFor(DanmakuItem item, int index, DanmakuColorMode mode) {
    switch (mode) {
      case DanmakuColorMode.solid:
        return const Color(0xFFFFFFFF);
      case DanmakuColorMode.random:
        return _randomPalette[item.id.hashCode.abs() % _randomPalette.length];
      case DanmakuColorMode.rainbow:
        final hue = ((item.offsetSec * 60) + index * 37) % 360;
        return HSVColor.fromAHSV(1, hue.toDouble(), 0.62, 1).toColor();
    }
  }

  static _DanmakuSchedule build({
    required List<DanmakuItem> items,
    required double width,
    required double top,
    required int lanes,
    required double laneH,
    required DanmakuColorMode colorMode,
  }) {
    final runs = <_DanmakuRun>[];
    if (width <= 0 || lanes <= 0) {
      return _DanmakuSchedule(
        items: items,
        width: width,
        top: top,
        lanes: lanes,
        laneH: laneH,
        colorMode: colorMode,
        runs: runs,
      );
    }
    // 去重（同文本 + 相近时间视为同一条）并按时间排序
    final seen = <String>{};
    final clean = <DanmakuItem>[];
    for (final item in items) {
      final text = item.text.trim();
      if (text.isEmpty) continue;
      final key = '$text|${(item.offsetSec * 4).round()}';
      if (!seen.add(key)) continue;
      clean.add(
        text == item.text ? item : (id: item.id, text: text, offsetSec: item.offsetSec),
      );
    }
    clean.sort((a, b) => a.offsetSec.compareTo(b.offsetSec));
    final maxItems = clean.length > _maxInput ? _maxInput : clean.length;
    final step = clean.length > _maxInput ? clean.length / _maxInput : 1.0;
    // 各轨道下一次可用的时间（上一尾巴离开右侧留白之后）
    final freeAt = List<double>.filled(lanes, -1e9);
    const travel = DanmakuLayer.travelSec;
    for (var k = 0; k < maxItems; k++) {
      final item = clean[(k * step).floor().clamp(0, clean.length - 1)];
      final painter = TextPainter(
        text: TextSpan(
          text: item.text,
          style: TextStyle(
            color: colorFor(item, k, colorMode),
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 1.2,
            shadows: const [Shadow(color: Color(0xAA000000), blurRadius: 3)],
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      final textWidth = painter.width.clamp(0.0, width * 1.4);
      // 选空闲且最早可复用的轨道；全忙则丢弃这条，避免重叠
      var lane = -1;
      var best = double.infinity;
      for (var i = 0; i < lanes; i++) {
        if (freeAt[i] <= item.offsetSec + 0.001 && freeAt[i] < best) {
          best = freeAt[i];
          lane = i;
        }
      }
      if (lane < 0) {
        painter.dispose();
        continue;
      }
      runs.add(
        _DanmakuRun(
          item: item,
          lane: lane,
          width: textWidth,
          painter: painter,
        ),
      );
      final clear = (textWidth + _gap) * travel / (width + textWidth + 24);
      freeAt[lane] = item.offsetSec + clear;
    }
    return _DanmakuSchedule(
      items: items,
      width: width,
      top: top,
      lanes: lanes,
      laneH: laneH,
      colorMode: colorMode,
      runs: runs,
    );
  }

  void dispose() {
    for (final run in runs) {
      run.painter.dispose();
    }
    runs.clear();
  }
}

/// 直接在画布上画排好轨的弹幕：每帧只做平移 + drawParagraph，不再重新排版
class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter({
    required this.schedule,
    required this.now,
    required this.width,
  });

  final _DanmakuSchedule schedule;
  final double now;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    const travel = DanmakuLayer.travelSec;
    final top = schedule.top;
    final laneH = schedule.laneH;
    for (final run in schedule.runs) {
      final elapsed = now - run.item.offsetSec;
      if (elapsed < 0 || elapsed > travel) continue;
      final p = elapsed / travel;
      final x = width - (width + run.width + 24) * p;
      final y = top + run.lane * laneH;
      run.painter.paint(canvas, Offset(x, y));
    }
  }

  @override
  bool shouldRepaint(_DanmakuPainter old) =>
      old.now != now || old.schedule != schedule || old.width != width;
}

/// 写弹幕输入条（对应 iOS DanmakuBar.swift）：
/// 收起时替换 GlassBar 位置，发送调用 bridge.postDanmaku
class DanmakuInputBar extends StatefulWidget {
  const DanmakuInputBar({
    super.key,
    required this.onSend,
    required this.onClose,
  });

  final Future<void> Function(String text) onSend;
  final VoidCallback onClose;

  @override
  State<DanmakuInputBar> createState() => _DanmakuInputBarState();
}

class _DanmakuInputBarState extends State<DanmakuInputBar> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.onSend(text);
      if (!mounted) return;
      _ctrl.clear();
      _focus.unfocus();
      widget.onClose();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = AweTheme.dark().colorScheme;
    final hasText = _ctrl.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: LiquidGlassGroup(
        child: Row(
          children: [
            Expanded(
              child: LiquidGlass(
                style: AweGlassStyle.pill(scheme),
                borderRadius: BorderRadius.circular(22),
                child: SizedBox(
                  height: 46,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              if (_ctrl.text.isEmpty)
                                Text(
                                  '发一条弹幕…',
                                  style: TextStyle(
                                    color: const Color(0xFFFFFFFF)
                                        .withValues(alpha: 0.56),
                                    fontSize: 14.5,
                                  ),
                                ),
                              EditableText(
                                controller: _ctrl,
                                focusNode: _focus,
                                style: const TextStyle(
                                  color: Color(0xFFFFFFFF),
                                  fontSize: 14.5,
                                ),
                                cursorColor: AweColors.brand,
                                backgroundCursorColor: const Color(0xFFFFFFFF),
                                onSubmitted: (_) => _submit(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _submit,
                          child: Icon(
                            AweGlyphs.arrowUp,
                            size: 19,
                            color: (hasText && !_sending)
                                ? AweColors.brand
                                : const Color(0x73FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            AweGlassCircleButton(
              glyph: AweGlyphs.close,
              size: 44,
              onTap: () {
                HapticFeedback.selectionClick();
                _focus.unfocus();
                widget.onClose();
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 圆形液态玻璃按钮（复用 prism_ui LiquidGlass）
class AweGlassCircleButton extends StatelessWidget {
  const AweGlassCircleButton({
    super.key,
    required this.glyph,
    required this.onTap,
    this.size = 44,
    this.iconSize,
    this.steadyFrost = false,
  });

  final IconData glyph;
  final VoidCallback onTap;
  final double size;
  final double? iconSize;
  final bool steadyFrost;

  @override
  Widget build(BuildContext context) {
    final scheme = AweTheme.dark().colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: LiquidGlass(
        style: AweGlassStyle.regular(scheme),
        borderRadius: BorderRadius.circular(size / 2),
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: Icon(
              glyph,
              size: iconSize ?? size * 0.42,
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
      ),
    );
  }
}
