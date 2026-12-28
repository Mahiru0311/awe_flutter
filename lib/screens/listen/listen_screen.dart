// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/router.dart';
import '../../core/app_feed.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_avatar.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 1:1 复刻 Awe/Listen/ListenScreen.swift：
/// 后台/纯音频听抖音播放页（共享 RouterScope.posts 队列与真实封面/文案/作者信息）
class ListenScreen extends StatefulWidget {
  const ListenScreen({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<ListenScreen> createState() => _ListenScreenState();
}

class _ListenScreenState extends State<ListenScreen> {
  late int _index = widget.initialIndex;
  bool _playing = true;
  double _progress = 0.0;
  double _rate = 1.0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || !_playing) return;
      final posts = RouterScope.of(context).posts;
      if (posts.isEmpty) return;
      final post = posts[_index % posts.length];
      final dur = post.durationSeconds > 0 ? post.durationSeconds : 60;
      setState(() {
        _progress += (0.25 * _rate) / dur;
        if (_progress >= 1.0) {
          _progress = 0.0;
          _index = (_index + 1) % posts.length;
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _fmt(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final posts = router.posts;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    if (posts.isEmpty) {
      return Theme(
        data: AweTheme.dark(),
        child: const Surface(
          color: AweColors.pageDark,
          child: Center(
            child: Text(
              '暂无可播放内容',
              style: TextStyle(color: Color(0x99FFFFFF), fontSize: 15),
            ),
          ),
        ),
      );
    }

    final post = posts[_index % posts.length];
    final totalSec = post.durationSeconds > 0 ? post.durationSeconds : 60;
    final currentSec = (_progress * totalSec).round().clamp(0, totalSec);

    return Theme(
      data: AweTheme.dark(),
      child: Surface(
        color: AweColors.pageDark,
        child: AweGlassHost(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 深色环境渐变背景
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      post.gradient.first.withValues(alpha: 0.72),
                      const Color(0xFF0E0E12),
                      const Color(0xFF09090C),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(24, topPad + 12, 24, bottomPad + 28),
                child: Column(
                  children: [
                    // 顶部返回与模式标识
                    Row(
                      children: [
                        AweGlassPill(
                          height: 40,
                          padding: EdgeInsets.zero,
                          steadyFrost: true,
                          style: LiquidGlassStyle.regular(AweTheme.dark().colorScheme),
                          onTap: () => Navigator.of(context).maybePop(),
                          child: const SizedBox(
                            width: 40,
                            height: 40,
                            child: Center(
                              child: GlyphIcon(
                                AweGlyphs.back,
                                size: 20,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        const Text(
                          '听抖音',
                          style: TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        AweGlassPill(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          steadyFrost: true,
                          style: LiquidGlassStyle.regular(AweTheme.dark().colorScheme),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _rate = _rate >= 2.0 ? 1.0 : _rate + 0.5;
                            });
                          },
                          child: Text(
                            '${_rate == _rate.roundToDouble() ? _rate.toInt() : _rate}x',
                            style: const TextStyle(
                              color: Color(0xFFFFFFFF),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    // 封面卡片
                    Container(
                      width: 248,
                      height: 248,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: post.gradient,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x66000000),
                            blurRadius: 36,
                            offset: Offset(0, 18),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: post.coverUrl != null && post.coverUrl!.isNotEmpty
                          ? Image.network(
                              post.coverUrl!,
                              cacheWidth: 640,
                              headers: AppFeed.mediaHeaders,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Center(
                                child: GlyphIcon(
                                  AweGlyphs.headphones,
                                  size: 64,
                                  color: Color(0x88FFFFFF),
                                ),
                              ),
                            )
                          : const Center(
                              child: GlyphIcon(
                                AweGlyphs.headphones,
                                size: 64,
                                color: Color(0x88FFFFFF),
                              ),
                            ),
                    ),
                    const SizedBox(height: 28),
                    // 标题与作者
                    Text(
                      post.words.isEmpty ? '无标题音频' : post.words,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AweAvatar(
                          url: post.author.avatarUrl,
                          name: post.author.name,
                          size: 22,
                          fallbackColor: post.author.avatarColor,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          post.author.name,
                          style: const TextStyle(
                            color: Color(0xB3FFFFFF),
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    // 进度条与逐位滚动时间
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final w = constraints.maxWidth;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragUpdate: (d) {
                            final next =
                                (d.localPosition.dx / w).clamp(0.0, 1.0);
                            setState(() => _progress = next);
                          },
                          onTapDown: (d) {
                            final next =
                                (d.localPosition.dx / w).clamp(0.0, 1.0);
                            setState(() => _progress = next);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Stack(
                              alignment: Alignment.centerLeft,
                              children: [
                                Container(
                                  height: 4,
                                  width: w,
                                  decoration: BoxDecoration(
                                    color: const Color(0x33FFFFFF),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                Container(
                                  height: 4,
                                  width: w * _progress.clamp(0.0, 1.0),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFFFFF),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        AweNumericText(
                          _fmt(currentSec),
                          style: const TextStyle(
                            color: Color(0x99FFFFFF),
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          _fmt(totalSec),
                          style: const TextStyle(
                            color: Color(0x99FFFFFF),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    // 播放控制
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AweGlassPill(
                          height: 52,
                          padding: EdgeInsets.zero,
                          steadyFrost: true,
                          style: LiquidGlassStyle.regular(AweTheme.dark().colorScheme),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _index = (_index - 1 + posts.length) % posts.length;
                              _progress = 0.0;
                              _playing = true;
                            });
                          },
                          child: const SizedBox(
                            width: 52,
                            height: 52,
                            child: Center(
                              child: GlyphIcon(
                                AweGlyphs.back,
                                size: 22,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 24),
                        AweGlassPill(
                          height: 68,
                          padding: EdgeInsets.zero,
                          steadyFrost: true,
                          style: LiquidGlassStyle.regular(AweTheme.dark().colorScheme),
                          onTap: () {
                            HapticFeedback.lightImpact();
                            setState(() => _playing = !_playing);
                          },
                          child: SizedBox(
                            width: 68,
                            height: 68,
                            child: Center(
                              child: AweSymbolReplace(
                                glyph: _playing ? AweGlyphs.pause : AweGlyphs.play,
                                size: 28,
                                fill: 1,
                                color: const Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 24),
                        AweGlassPill(
                          height: 52,
                          padding: EdgeInsets.zero,
                          steadyFrost: true,
                          style: LiquidGlassStyle.regular(AweTheme.dark().colorScheme),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _index = (_index + 1) % posts.length;
                              _progress = 0.0;
                              _playing = true;
                            });
                          },
                          child: const SizedBox(
                            width: 52,
                            height: 52,
                            child: Center(
                              child: GlyphIcon(
                                AweGlyphs.forward,
                                size: 22,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
