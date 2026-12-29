// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../app/models.dart';
import '../app/router.dart';
import 'awe_glyphs.dart';
import 'glass_surface.dart';

/// 1:1 复刻 Awe/Shared/StreamTabs.swift + TextTab.swift：
/// 原版是纯文字大字行（当前为正文色，其余压淡），没有任何液态玻璃底！
class StreamTabs extends StatelessWidget {
  const StreamTabs({
    super.key,
    this.onCityTap,
    this.onLiveTap,
    this.onReselect,
  });

  final VoidCallback? onCityTap;
  final VoidCallback? onLiveTap;

  /// 再次点击当前频道（如推荐）时回到顶部
  final VoidCallback? onReselect;

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    // 对齐 iOS StreamOrder：按用户排序 + 隐藏后的频道顺序渲染
    final streams = router.shownStreams;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < streams.length; i++) ...[
          if (i > 0) const SizedBox(width: 14),
          _TextTab(
            title: streams[i].title,
            isOn: router.stream == streams[i],
            showCityArrow:
                streams[i] == StreamKind.nearby && router.stream == StreamKind.nearby,
            activeColor: scheme.onSurface,
            inactiveColor: scheme.onSurface.withValues(alpha: 0.34),
            onTap: () {
              final s = streams[i];
              HapticFeedback.selectionClick();
              if (s == StreamKind.live && onLiveTap != null) {
                onLiveTap!();
                return;
              }
              if (s == StreamKind.nearby && router.stream == StreamKind.nearby) {
                onCityTap?.call();
                return;
              }
              if (s == router.stream) {
                onReselect?.call();
                return;
              }
              router.setStream(s);
            },
          ),
        ],
      ],
    );
  }
}

class _TextTab extends StatelessWidget {
  const _TextTab({
    required this.title,
    required this.isOn,
    required this.showCityArrow,
    required this.activeColor,
    required this.inactiveColor,
    required this.onTap,
  });

  final String title;
  final bool isOn;
  final bool showCityArrow;
  final Color activeColor;
  final Color inactiveColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        alignment: Alignment.center,
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: isOn ? activeColor : inactiveColor),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          builder: (context, color, _) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: color,
                  ),
                ),
                if (showCityArrow) ...[
                  const SizedBox(width: 3),
                  Icon(
                    AweGlyphs.chevronDown,
                    size: 13,
                    color: color,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 1:1 复刻 Awe/Shared/StreamTabs.swift 的 ChannelBar：
/// 顶部左侧一颗液态玻璃胶囊，平时只显示当前频道；左右滑动换频道或点击时展开成最多 3 个频道，
/// 停 1 秒自动收回。用 AnimatedSize + prism 弹簧做展开动画，不再直接平铺全部频道。
class ChannelBar extends StatefulWidget {
  const ChannelBar({
    super.key,
    this.swiping = false,
    this.expandSignal = 0,
    this.onCityTap,
    this.onExpandedChanged,
  });

  /// 正在横滑换频道：保持展开
  final bool swiping;

  /// 每次切换频道递增，触发一次展开 + 延时收起
  final int expandSignal;
  final VoidCallback? onCityTap;
  final ValueChanged<bool>? onExpandedChanged;

  @override
  State<ChannelBar> createState() => _ChannelBarState();
}

class _ChannelBarState extends State<ChannelBar> {
  bool _expanded = false;
  Timer? _collapseTimer;

  @override
  void initState() {
    super.initState();
    if (widget.swiping) _show();
  }

  @override
  void didUpdateWidget(ChannelBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.swiping && !oldWidget.swiping) {
      _show();
    } else if (!widget.swiping && oldWidget.swiping) {
      _hideLater();
    }
    if (widget.expandSignal != oldWidget.expandSignal) {
      _show();
      _hideLater();
    }
  }

  @override
  void dispose() {
    _collapseTimer?.cancel();
    super.dispose();
  }

  void _setExpanded(bool value) {
    if (_expanded == value) return;
    setState(() => _expanded = value);
    widget.onExpandedChanged?.call(value);
  }

  void _show() {
    _collapseTimer?.cancel();
    _setExpanded(true);
  }

  void _hideLater() {
    _collapseTimer?.cancel();
    _collapseTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted || widget.swiping) return;
      _setExpanded(false);
    });
  }

  void _toggle() {
    if (_expanded) {
      _collapseTimer?.cancel();
      _setExpanded(false);
    } else {
      _show();
      _hideLater();
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final all = router.shownStreams;
    final current = router.stream;
    // 展开时露出的三个：当前这个尽量居中，到头就贴边
    List<StreamKind> window;
    if (all.length > 3 && all.contains(current)) {
      final i = all.indexOf(current);
      final start = (i - 1).clamp(0, all.length - 3);
      window = all.sublist(start, start + 3);
    } else {
      window = all;
    }
    final visible = _expanded ? window : [current];

    return AnimatedSize(
      duration: const Duration(milliseconds: 340),
      curve: AweMotion.springCurve(AweMotion.travel, seconds: 0.34),
      alignment: Alignment.centerLeft,
      clipBehavior: Clip.none,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: AweGlassPill(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 15),
          borderRadius: BorderRadius.circular(20),
          elastic: true,
          maxGrowth: 6,
          onTap: _toggle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < visible.length; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                _ChannelTab(
                  key: ValueKey(visible[i]),
                  title: visible[i].title,
                  isOn: visible[i] == current,
                  showCityArrow: visible[i] == StreamKind.nearby &&
                      visible[i] == current &&
                      router.nearbyCityName.isNotEmpty,
                  onTap: () {
                    final s = visible[i];
                    HapticFeedback.selectionClick();
                    if (s == StreamKind.nearby && s == current) {
                      widget.onCityTap?.call();
                      return;
                    }
                    if (s != current) {
                      router.setStream(s);
                    }
                    _show();
                    _hideLater();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ChannelTab extends StatelessWidget {
  const _ChannelTab({
    super.key,
    required this.title,
    required this.isOn,
    required this.showCityArrow,
    required this.onTap,
  });

  final String title;
  final bool isOn;
  final bool showCityArrow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(
          end: isOn ? const Color(0xFFFFFFFF) : const Color(0x8CFFFFFF),
        ),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        builder: (context, color, _) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: isOn ? FontWeight.w700 : FontWeight.w500,
                      height: 1.1,
                      color: color,
                    ),
                  ),
                  if (showCityArrow) ...[
                    const SizedBox(width: 2),
                    Icon(
                      AweGlyphs.chevronDown,
                      size: 10,
                      color: color,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                width: isOn ? 15 : 0,
                height: 2.5,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
