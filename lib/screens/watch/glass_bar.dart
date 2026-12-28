// SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_avatar.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';
import 'speed_hold.dart';

/// 1:1 复刻 Awe/Feed/GlassBar.swift：画面上唯一的一条液态玻璃控制条
/// - 从左往右填的亮色 = 播放进度（拖动时亮色由 0.16 提亮到 0.30 并取消线性过渡，紧跟手指）
/// - 横着拖 = 快进（ScrubTime 20pt 大号高亮时间 + selectionClick 震动 + 平滑缩放切换）；
///   图集横着拖时按 GlassBar.swift:151-156 公式 `one = min(width / pageCount, width / 4)`
///   实时驱动 GalleryView 翻图
/// - **仅上滑**（位移 < -20dp 或上滑速度 < -220）才展开评论区，彻底修复点击进度条任何位置误展开评论区的问题
/// - 清屏时原地弹簧缩短（精确沿用 SwiftUI 原版宽度：256 / 132 / 44）
/// - 点赞键独立响应点击，不再被外层 Listener 拦截
class GlassBar extends StatefulWidget {
  const GlassBar({
    super.key,
    required this.post,
    required this.progress,
    required this.playing,
    required this.liked,
    required this.clean,
    required this.boost,
    required this.rate,
    required this.locksSpeed,
    required this.onTogglePlay,
    required this.onToggleLike,
    required this.onScrub,
    required this.onOpenPanel,
    required this.onExitClean,
    required this.onResetRate,
    this.onAuthorTap,
    this.onGalleryFlip,
    this.galleryIndex = 0,
    this.galleryCount = 4,
    this.durationOverride,
  });

  final Post post;
  final double progress;
  final bool playing;
  final bool liked;
  final bool clean;
  final double? boost;
  final double rate;
  final bool locksSpeed;
  final VoidCallback onTogglePlay;
  final VoidCallback onToggleLike;
  final ValueChanged<double> onScrub;
  final VoidCallback onOpenPanel;
  final VoidCallback onExitClean;
  final VoidCallback onResetRate;
  final VoidCallback? onAuthorTap;
  final ValueChanged<int>? onGalleryFlip;
  final int galleryIndex;
  final int galleryCount;
  final int? durationOverride;

  @override
  State<GlassBar> createState() => _GlassBarState();
}

class _GlassBarState extends State<GlassBar> {
  double? _scrubValue;
  bool _flips = false;
  int _flipOrigin = 0;
  double _flipDragAccum = 0;
  int _lastFlippedIndex = 0;
  double _dragStartProgress = 0;
  double _verticalDragAccum = 0;
  double _barWidth = 1;
  int _likePokes = 0;

  @override
  void didUpdateWidget(GlassBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id) {
      _scrubValue = null;
      _flips = false;
      _flipDragAccum = 0;
      _verticalDragAccum = 0;
    }
  }

  double _cleanWidth() {
    if (widget.post.isLive) return 44;
    if (widget.post.isGallery) return 132;
    return 256;
  }

  String _formatSeconds(int total) {
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  void _handleLike() {
    HapticFeedback.lightImpact();
    setState(() => _likePokes++);
    widget.onToggleLike();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveProgress = (_scrubValue ?? widget.progress).clamp(0.0, 1.0);
    final resolvedTotal = (widget.durationOverride != null && widget.durationOverride! > 0)
        ? widget.durationOverride!
        : widget.post.durationSeconds;
    final currentSec = (effectiveProgress * resolvedTotal).round();
    final totalSec = resolvedTotal;
    final isScrubbing = _scrubValue != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final targetWidth = widget.clean ? _cleanWidth().clamp(44.0, maxW) : maxW;
        _barWidth = targetWidth;

        // 移除 AweElasticControl 的 raw onTap：防止点击进度条任意位置或点赞键时误触发 onOpenPanel
        return AweElasticControl(
          pullPastEdges: true,
          maxGrowth: 10,
          builder: (context, pressed, glow) {
            return AnimatedContainer(
              duration: const Duration(milliseconds: 420),
              curve: AweMotion.springCurve(AweMotion.droplet),
              width: targetWidth,
              height: widget.clean ? 44 : 54,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: widget.post.isLive
                    ? null
                    : (_) {
                        HapticFeedback.selectionClick();
                        if (widget.post.isGallery) {
                          setState(() {
                            _flips = true;
                            _flipOrigin = widget.galleryIndex;
                            _lastFlippedIndex = widget.galleryIndex;
                            _flipDragAccum = 0;
                          });
                        } else {
                          setState(() {
                            _dragStartProgress = widget.progress;
                            _scrubValue = widget.progress;
                          });
                        }
                      },
                onHorizontalDragUpdate: widget.post.isLive
                    ? null
                    : (d) {
                        final delta = d.primaryDelta ?? 0;
                        if (widget.post.isGallery) {
                          if (widget.galleryCount <= 1) return;
                          _flipDragAccum += delta;
                          // 1:1 对齐 GlassBar.swift:151-156：
                          // one = min(width / pageCount, width / 4)
                          final one = math.min(
                            _barWidth / widget.galleryCount,
                            _barWidth / 4,
                          );
                          final step = (_flipDragAccum / math.max(12.0, one)).round();
                          final target = (_flipOrigin + step)
                              .clamp(0, widget.galleryCount - 1);
                          if (target != _lastFlippedIndex) {
                            _lastFlippedIndex = target;
                            HapticFeedback.selectionClick();
                            widget.onGalleryFlip?.call(target);
                          }
                          return;
                        }
                        final next =
                            ((_scrubValue ?? _dragStartProgress) + delta / _barWidth)
                                .clamp(0.0, 1.0);
                        setState(() => _scrubValue = next);
                        widget.onScrub(next);
                      },
                onHorizontalDragEnd: (_) {
                  if (_scrubValue != null || _flips) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _scrubValue = null;
                      _flips = false;
                      _flipDragAccum = 0;
                    });
                  }
                },
                onVerticalDragStart: (_) {
                  _verticalDragAccum = 0;
                },
                onVerticalDragUpdate: (d) {
                  _verticalDragAccum += d.primaryDelta ?? 0;
                },
                onVerticalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  final pulledUp = _verticalDragAccum < -20 || v < -220;
                  _verticalDragAccum = 0;
                  if (pulledUp && !widget.clean) {
                    widget.onOpenPanel();
                  }
                },
                child: AweGlassStyleTween(
                  style: LiquidGlassStyle(
                    tint: const Color(0xFF1C1C1E).withValues(alpha: 0.48),
                    contrast: -0.25,
                    blur: 3.0,
                    saturation: 2.0,
                    brightness: 1.0,
                    rim: 0.16,
                    rimWidth: 0.85,
                    rimTail: 0.12,
                    rimFocus: 0.8,
                    rimAdded: 0.18,
                    hairlineSide: 0.3,
                  ),
                  borderRadius: BorderRadius.circular(widget.clean ? 22 : 27),
                  pressed: pressed,
                  glow: glow,
                  steadyFrost: true,
                  child: Stack(
                    children: [
                      // 对齐 GlassBar.swift:204-215 BarFill：
                      // 拖动快进时亮度从 0.16 升至 0.30 且去除线性过渡紧跟手指；平时 250ms 线性推进
                      if (!widget.post.isLive && !widget.post.isGallery)
                        Positioned.fill(
                          child: ClipRRect(
                            borderRadius:
                                BorderRadius.circular(widget.clean ? 22 : 27),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: AnimatedContainer(
                                duration: isScrubbing
                                    ? Duration.zero
                                    : const Duration(milliseconds: 250),
                                curve: Curves.linear,
                                width: targetWidth * effectiveProgress,
                                height: double.infinity,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(
                                    alpha: isScrubbing ? 0.30 : 0.16,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // 内容切换：倍速按住 / 拖拽快进 / 图集翻页 / 清屏 / 常规（对应 .blurReplace）
                      Positioned.fill(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: widget.clean ? 0 : 10,
                          ),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                scale: Tween<double>(begin: 0.94, end: 1.0)
                                    .animate(anim),
                                child: child,
                              ),
                            ),
                            child: _buildBarContent(currentSec, totalSec),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildBarContent(int currentSec, int totalSec) {
    if (widget.boost != null) {
      return Center(
        key: const ValueKey('speed'),
        child: SpeedLabel(speed: widget.boost!, locks: widget.locksSpeed),
      );
    }

    if (_scrubValue != null) {
      // 1:1 复刻 GlassBar.swift:234-247 ScrubTime：拖动时大号 20pt 当前时间 + 60% 透明总时长
      return Center(
        key: const ValueKey('scrub'),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AweNumericText(
              _formatSeconds(currentSec),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              ' / ${_formatSeconds(totalSec)}',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 20,
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    if (_flips && widget.post.isGallery) {
      return Center(
        key: const ValueKey('flips'),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AweNumericText(
              '${widget.galleryIndex + 1}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              ' / ${widget.galleryCount}',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 20,
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    if (widget.clean) {
      return Row(
        key: const ValueKey('clean'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onExitClean,
            child: const SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: AweSymbolReplace(
                  glyph: AweGlyphs.close,
                  size: 15,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          if (!widget.post.isLive) ...[
            const SizedBox(width: 4),
            AweNumericText(
              widget.post.isGallery
                  ? '${widget.galleryIndex + 1}/${widget.galleryCount}'
                  : '${_formatSeconds(currentSec)}/${_formatSeconds(totalSec)}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (!widget.post.isGallery) ...[
              const SizedBox(width: 4),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTogglePlay,
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: AweSymbolReplace(
                      glyph: widget.playing ? AweGlyphs.pause : AweGlyphs.play,
                      size: 15,
                      fill: 1,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      );
    }

    return Row(
      key: ValueKey('normal-${widget.post.id}'),
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onAuthorTap,
          child: AweAvatar(author: widget.post.author, size: 36),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.post.author.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${widget.post.publishedLabel} · ${widget.post.place}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
        if (!widget.post.isLive && !widget.post.isGallery)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AweNumericText(
                  _formatSeconds(currentSec),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '/${_formatSeconds(totalSec)}',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        if (widget.post.isGallery)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: AweNumericText(
              '${widget.galleryIndex + 1}/${widget.galleryCount}',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.78),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        // 锁定的倍速胶囊（对齐 GlassBar.swift:69，点一下恢复 1×）
        if (widget.rate != 1.0)
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onResetRate,
              child: SizedBox(
                height: 44,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      child: AweNumericText(
                        SpeedLabel.format(widget.rate),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 点赞：48×48 热区 + 独立响应点击（对齐 GlassBar.swift:80-89）
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _handleLike,
          child: SizedBox(
            width: 46,
            height: 48,
            child: Center(
              child: AweSymbolReplace(
                glyph: AweGlyphs.heart,
                size: 22,
                fill: widget.liked ? 1 : 0,
                bounceValue: _likePokes,
                color: widget.liked ? AweColors.brand : Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
