// SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;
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

/// 1:1 复刻 Awe/Feed/GlassBar.swift：
/// - 从左往右填的亮色 = 播放进度（独立 RepaintBoundary 驱动，不重绘玻璃层）
/// - 横着拖 = 快进（松手才 seek，拖动期间只预览时间）；图集横着拖按 iOS 公式翻图
/// - **仅上滑**（位移 < -20dp 或上滑速度 < -220）展开评论区；点击玻璃条不再打开面板
///   （由外层 watch_screen 的上滑手势统一处理，避免误触弹出评论）
/// - 头像 / 标题 / 点赞 / 倍速胶囊均为独立可点击热区
/// - 底栏玻璃采用 Prism pill 光学路径，参考 FlClash 的通透浮动底栏
class GlassBar extends StatefulWidget {
  const GlassBar({
    super.key,
    required this.post,
    required this.progressListenable,
    required this.playing,
    required this.liked,
    required this.clean,
    this.zoomed = false,
    this.onRestoreZoom,
    required this.boost,
    required this.rate,
    required this.locksSpeed,
    required this.onTogglePlay,
    required this.onToggleLike,
    required this.onScrub,
    required this.onScrubEnd,
    required this.onExitClean,
    required this.onResetRate,
    this.onAuthorTap,
    this.onGalleryFlip,
    this.galleryIndex = 0,
    this.galleryCount = 4,
  });

  final Post post;
  final ValueListenable<({double progress, int duration})> progressListenable;
  final bool playing;
  final bool liked;
  final bool clean;
  final bool zoomed;
  final VoidCallback? onRestoreZoom;
  final double? boost;
  final double rate;
  final bool locksSpeed;
  final VoidCallback onTogglePlay;
  final VoidCallback onToggleLike;
  final ValueChanged<double> onScrub;
  final ValueChanged<double> onScrubEnd;
  final VoidCallback onExitClean;
  final VoidCallback onResetRate;
  final VoidCallback? onAuthorTap;
  final ValueChanged<int>? onGalleryFlip;
  final int galleryIndex;
  final int galleryCount;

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
  double _barWidth = 1;
  int _likePokes = 0;

  @override
  void didUpdateWidget(GlassBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id) {
      _scrubValue = null;
      _flips = false;
      _flipDragAccum = 0;
    }
  }

  double _cleanWidth() {
    if (widget.post.isLive) return 44;
    if (widget.post.isGallery) return 132;
    return 256;
  }

  int _totalOf(({double progress, int duration}) ps) {
    if (ps.duration > 0) return ps.duration;
    return widget.post.durationSeconds > 0 ? widget.post.durationSeconds : 0;
  }

  void _handleLike() {
    HapticFeedback.lightImpact();
    setState(() => _likePokes++);
    widget.onToggleLike();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final targetWidth = widget.clean
            ? _cleanWidth().clamp(44.0, maxW)
            : maxW;
        _barWidth = targetWidth;
        final radius = widget.clean ? 22.0 : 27.0;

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
                // 只有上滑手势（外层 watch_screen）才展开评论区，点击玻璃条不触发；
                // 横向拖动保持快进 / 图集翻图。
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
                            _dragStartProgress =
                                widget.progressListenable.value.progress;
                            _scrubValue = _dragStartProgress;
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
                          final one = math.min(
                            _barWidth / widget.galleryCount,
                            _barWidth / 4,
                          );
                          final step = (_flipDragAccum / math.max(12.0, one))
                              .round();
                          final target = (_flipOrigin + step).clamp(
                            0,
                            widget.galleryCount - 1,
                          );
                          if (target != _lastFlippedIndex) {
                            _lastFlippedIndex = target;
                            HapticFeedback.selectionClick();
                            widget.onGalleryFlip?.call(target);
                          }
                          return;
                        }
                        final next =
                            ((_scrubValue ?? _dragStartProgress) +
                                    delta / _barWidth)
                                .clamp(0.0, 1.0);
                        setState(() => _scrubValue = next);
                        widget.onScrub(next);
                      },
                onHorizontalDragEnd: (_) {
                  if (_scrubValue != null) {
                    final finalValue = _scrubValue!;
                    HapticFeedback.selectionClick();
                    widget.onScrubEnd(finalValue);
                  }
                  if (_scrubValue != null || _flips) {
                    setState(() {
                      _scrubValue = null;
                      _flips = false;
                      _flipDragAccum = 0;
                    });
                  }
                },
                onHorizontalDragCancel: () {
                  if (_scrubValue != null || _flips) {
                    setState(() {
                      _scrubValue = null;
                      _flips = false;
                      _flipDragAccum = 0;
                    });
                  }
                },
                child: AweGlassStyleTween(
                  style: AweGlassStyle.regular(scheme),
                  borderRadius: BorderRadius.circular(radius),
                  pressed: pressed,
                  glow: glow,
                  child: Stack(
                    children: [
                      // 播放进度填充：独立重绘，不带动外层玻璃
                      if (!widget.post.isLive && !widget.post.isGallery)
                        Positioned.fill(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(radius),
                            child: RepaintBoundary(
                              child: _BarFill(
                                progress: widget.progressListenable,
                                scrub: _scrubValue,
                              ),
                            ),
                          ),
                        ),
                      // 内容切换：倍速按住 / 拖拽快进 / 图集翻页 / 清屏 / 常规
                      Positioned.fill(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: widget.clean ? 0 : 10,
                          ),
                          child: _BarContent(
                            post: widget.post,
                            progress: widget.progressListenable,
                            scrub: _scrubValue,
                            flips: _flips,
                            clean: widget.clean,
                            zoomed: widget.zoomed,
                            onRestoreZoom: widget.onRestoreZoom,
                            boost: widget.boost,
                            playing: widget.playing,
                            rate: widget.rate,
                            locksSpeed: widget.locksSpeed,
                            liked: widget.liked,
                            likePokes: _likePokes,
                            galleryIndex: widget.galleryIndex,
                            galleryCount: widget.galleryCount,
                            totalOf: _totalOf,
                            onTogglePlay: widget.onTogglePlay,
                            onToggleLike: _handleLike,
                            onExitClean: widget.onExitClean,
                            onResetRate: widget.onResetRate,
                            onAuthorTap: widget.onAuthorTap,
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
}

/// 进度条填充。只监听进度 ValueNotifier，不重建整条 GlassBar。
class _BarFill extends StatelessWidget {
  const _BarFill({required this.progress, required this.scrub});

  final ValueListenable<({double progress, int duration})> progress;
  final double? scrub;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<({double progress, int duration})>(
      valueListenable: progress,
      builder: (context, ps, _) {
        final target = (scrub ?? ps.progress).clamp(0.0, 1.0);
        return TweenAnimationBuilder<double>(
          tween: Tween(end: target),
          duration: scrub == null
              ? const Duration(milliseconds: 250)
              : Duration.zero,
          curve: Curves.linear,
          builder: (context, v, _) {
            return Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: v.clamp(0.0, 1.0),
                heightFactor: 1,
                child: ColoredBox(
                  color: Colors.white.withValues(
                    alpha: scrub != null ? 0.30 : 0.16,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _BarContent extends StatelessWidget {
  const _BarContent({
    required this.post,
    required this.progress,
    required this.scrub,
    required this.flips,
    required this.clean,
    required this.zoomed,
    this.onRestoreZoom,
    required this.boost,
    required this.playing,
    required this.rate,
    required this.locksSpeed,
    required this.liked,
    required this.likePokes,
    required this.galleryIndex,
    required this.galleryCount,
    required this.totalOf,
    required this.onTogglePlay,
    required this.onToggleLike,
    required this.onExitClean,
    required this.onResetRate,
    required this.onAuthorTap,
  });

  final Post post;
  final ValueListenable<({double progress, int duration})> progress;
  final double? scrub;
  final bool flips;
  final bool clean;
  final bool zoomed;
  final VoidCallback? onRestoreZoom;
  final double? boost;
  final bool playing;
  final double rate;
  final bool locksSpeed;
  final bool liked;
  final int likePokes;
  final int galleryIndex;
  final int galleryCount;
  final int Function(({double progress, int duration})) totalOf;
  final VoidCallback onTogglePlay;
  final VoidCallback onToggleLike;
  final VoidCallback onExitClean;
  final VoidCallback onResetRate;
  final VoidCallback? onAuthorTap;

  @override
  Widget build(BuildContext context) {
    final key = boost != null
        ? const ValueKey('speed')
        : scrub != null
        ? const ValueKey('scrub')
        : flips && post.isGallery
        ? const ValueKey('flips')
        : clean
        ? const ValueKey('clean')
        : ValueKey('normal-${post.id}');
    // 对齐 GlassBar.swift：倍速用 .bouncy(0.34, extraBounce 0.12) + scale(0.5) 过渡，
    // 其余状态（拖动时间 / 图集翻页 / 清屏 / 作品切换）用 0.2s 平滑缩放淡入。
    final isSpeed = boost != null;
    final spring = SpringDescription.withDurationAndBounce(
      duration: const Duration(milliseconds: 340),
      bounce: 0.12,
    );
    return AnimatedSwitcher(
      duration: isSpeed
          ? const Duration(milliseconds: 340)
          : const Duration(milliseconds: 200),
      switchInCurve: isSpeed
          ? AweMotion.clampedSpringCurve(spring, seconds: 0.34)
          : AweMotion.clampedSpringCurve(AweMotion.snappy, seconds: 0.2),
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) {
        final speedChild = child.key == const ValueKey('speed');
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(
              begin: speedChild ? 0.5 : 0.94,
              end: 1.0,
            ).animate(anim),
            child: child,
          ),
        );
      },
      child: KeyedSubtree(key: key, child: _buildContent()),
    );
  }

  Widget _buildContent() {
    if (boost != null) {
      return Center(
        child: SpeedLabel(speed: boost!, locks: locksSpeed),
      );
    }
    if (scrub != null) {
      return ValueListenableBuilder<({double progress, int duration})>(
        valueListenable: progress,
        builder: (context, ps, _) {
          final total = totalOf(ps);
          final current = (scrub! * total).round();
          return Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AweNumericText(
                  _formatSeconds(current),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  ' / ${_formatSeconds(total)}',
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
        },
      );
    }
    if (flips && post.isGallery) {
      return Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AweNumericText(
              '${galleryIndex + 1}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              ' / $galleryCount',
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
    if (clean) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // 对齐 GlassBar.swift cleanKeys：放大态显示「还原」，非放大态显示「退出清屏」
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: zoomed ? (onRestoreZoom ?? onExitClean) : onExitClean,
            child: zoomed
                ? const SizedBox(
                    height: 40,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Center(
                        child: Text(
                          '还原',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox(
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
          if (!post.isLive) ...[
            const SizedBox(width: 4),
            ValueListenableBuilder<({double progress, int duration})>(
              valueListenable: progress,
              builder: (context, ps, _) {
                final total = totalOf(ps);
                if (post.isGallery) {
                  return AweNumericText(
                    '${galleryIndex + 1}/$galleryCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  );
                }
                final current = (ps.progress.clamp(0.0, 1.0) * total).round();
                return AweNumericText(
                  '${_formatSeconds(current)}/${_formatSeconds(total)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                );
              },
            ),
            if (!post.isGallery) ...[
              const SizedBox(width: 4),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTogglePlay,
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: AweSymbolReplace(
                      glyph: playing ? AweGlyphs.pause : AweGlyphs.play,
                      size: 15,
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
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onAuthorTap,
          child: AweAvatar(author: post.author, size: 36),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                post.author.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${post.publishedLabel} · ${post.place}',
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
        if (!post.isLive && !post.isGallery)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: _PlayedTime(progress: progress, totalOf: totalOf),
          ),
        if (post.isGallery)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: AweNumericText(
              '${galleryIndex + 1}/$galleryCount',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.78),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 2),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: AweMotion.springCurve(
              AweMotion.snappy,
              seconds: 0.2,
            ),
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.6, end: 1.0).animate(anim),
                child: child,
              ),
            ),
            child: rate != 1.0
                ? GestureDetector(
                    key: const ValueKey('rate-capsule'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onResetRate,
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
                              SpeedLabel.format(rate),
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
                  )
                : const SizedBox.shrink(key: ValueKey('rate-none')),
          ),
        ),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggleLike,
          child: SizedBox(
            width: 46,
            height: 48,
            child: Center(
              child: AweSymbolReplace(
                glyph: AweGlyphs.heartOutline,
                activeGlyph: AweGlyphs.heart,
                active: liked,
                size: 22,
                bounceValue: likePokes,
                color: liked ? AweColors.brand : Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 已播 / 总时长：只跟随进度 ValueNotifier 重绘这一小块。
class _PlayedTime extends StatelessWidget {
  const _PlayedTime({required this.progress, required this.totalOf});

  final ValueListenable<({double progress, int duration})> progress;
  final int Function(({double progress, int duration})) totalOf;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<({double progress, int duration})>(
        valueListenable: progress,
        builder: (context, ps, _) {
          final total = totalOf(ps);
          if (total <= 0) return const SizedBox.shrink();
          final current = (ps.progress.clamp(0.0, 1.0) * total).round();
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _formatSeconds(current),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '/${_formatSeconds(total)}',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

String _formatSeconds(int total) {
  final m = total ~/ 60;
  final s = total % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}
