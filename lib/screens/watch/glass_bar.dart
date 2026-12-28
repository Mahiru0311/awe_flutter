// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';
import 'speed_hold.dart';

/// 对应 Awe/Feed/GlassBar.swift：画面上唯一的一条液态玻璃控制条
/// - 从左往右填的亮色 = 播放进度
/// - 横着拖 = 快进（切换 ScrubTime + AweNumericText）
/// - 点一下 / 往上拉 = 打开作品面板（SnapSheetRoute）
/// - 清屏时原地弹簧缩短（精确沿用 SwiftUI 原版宽度：256 / 132 / 44）
/// - 点赞图标直接复用 prism_ui AnimatedGlyph + AweSymbolReplace 弹性脉冲
/// - 倍速锁定后显示可点按恢复的倍速胶囊（AweNumericText）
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

  @override
  State<GlassBar> createState() => _GlassBarState();
}

class _GlassBarState extends State<GlassBar> {
  double? _scrubValue;
  double _dragStartProgress = 0;
  double _barWidth = 1;
  int _likePokes = 0;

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
    final darkScheme = ColorScheme.of(context);
    final effectiveProgress = (_scrubValue ?? widget.progress).clamp(0.0, 1.0);
    final currentSec = (effectiveProgress * widget.post.durationSeconds).round();
    final totalSec = widget.post.durationSeconds;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final targetWidth = widget.clean ? _cleanWidth().clamp(44.0, maxW) : maxW;
        _barWidth = targetWidth;

        return AweElasticControl(
          pullPastEdges: true,
          maxGrowth: 10,
          onTap: widget.clean ? widget.onExitClean : widget.onOpenPanel,
          builder: (context, pressed, glow) {
            return AnimatedContainer(
              duration: const Duration(milliseconds: 420),
              curve: AweMotion.springCurve(AweMotion.droplet),
              width: targetWidth,
              height: 54,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: widget.post.isLive || widget.post.isGallery
                    ? null
                    : (_) {
                        setState(() {
                          _dragStartProgress = widget.progress;
                          _scrubValue = widget.progress;
                        });
                      },
                onHorizontalDragUpdate: widget.post.isLive || widget.post.isGallery
                    ? null
                    : (d) {
                        final delta = d.primaryDelta ?? 0;
                        final next =
                            ((_scrubValue ?? _dragStartProgress) + delta / _barWidth)
                                .clamp(0.0, 1.0);
                        setState(() => _scrubValue = next);
                        widget.onScrub(next);
                      },
                onHorizontalDragEnd: (_) {
                  if (_scrubValue != null) {
                    setState(() => _scrubValue = null);
                  }
                },
                onVerticalDragEnd: (d) {
                  if ((d.primaryVelocity ?? 0) < -260 && !widget.clean) {
                    widget.onOpenPanel();
                  }
                },
                child: AweGlassStyleTween(
                  style: LiquidGlassStyle.regular(darkScheme),
                  borderRadius: BorderRadius.circular(27),
                  pressed: pressed,
                  glow: glow,
                  steadyFrost: true,
                  child: Stack(
                    children: [
                      // 播放进度亮色填充层（ClipRRect 防止低进度时圆角挤压变形）
                      if (!widget.post.isLive && !widget.post.isGallery)
                        Positioned.fill(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(27),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: effectiveProgress,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.14),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // 内容切换：倍速按住 / 拖拽快进 / 清屏 / 常规
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 280),
                            switchInCurve: AweMotion.tabCurve,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                scale: Tween<double>(begin: 0.96, end: 1.0)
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
      return Center(
        key: const ValueKey('scrub'),
        child: AweNumericText(
          '${_formatSeconds(currentSec)} / ${_formatSeconds(totalSec)}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    if (widget.clean) {
      return Row(
        key: const ValueKey('clean'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          GestureDetector(
            onTap: widget.onExitClean,
            child: const SizedBox(
              width: 32,
              height: 32,
              child: Center(
                child: AweSymbolReplace(
                  glyph: AweGlyphs.close,
                  size: 16,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          if (!widget.post.isLive) ...[
            const SizedBox(width: 8),
            AweNumericText(
              widget.post.isGallery
                  ? '图集'
                  : '${_formatSeconds(currentSec)} / ${_formatSeconds(totalSec)}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (!widget.post.isGallery) ...[
              const SizedBox(width: 8),
              GestureDetector(
                onTap: widget.onTogglePlay,
                child: AweSymbolReplace(
                  glyph: widget.playing ? AweGlyphs.pause : AweGlyphs.play,
                  size: 16,
                  fill: 1,
                  color: Colors.white,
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
          onTap: widget.onAuthorTap,
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: widget.post.author.avatarColor,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              widget.post.author.name.characters.first,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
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
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${widget.post.publishedLabel} · ${widget.post.place}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
        if (!widget.post.isLive && !widget.post.isGallery)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: AweNumericText(
              _formatSeconds(currentSec),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.78),
                fontSize: 12,
              ),
            ),
          ),
        // 锁定的倍速胶囊（对齐 GlassBar.swift:69，点一下恢复 1×）
        if (widget.rate != 1.0)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onResetRate,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
        // 点赞：直接使用 prism_ui AnimatedGlyph（350ms 填充过渡 + sin 弹出）
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _handleLike,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Center(
              child: AweSymbolReplace(
                glyph: AweGlyphs.heart,
                size: 21,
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
