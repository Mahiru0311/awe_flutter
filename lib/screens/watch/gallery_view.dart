// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../core/app_feed.dart';
import '../../shared/awe_animations.dart';
import '../../shared/glass_surface.dart';

/// 1:1 复刻 Awe/Feed/GalleryView.swift + PageBar.swift：
/// - 有真实 imageUrls 时通过 Image.network（携带抖音请求头）加载真实图集，失败或离线回退到渐变占位；
/// - 响应 jumpVersion / jumpIndex：拖动底部 GlassBar 横向进度条时实时动画翻图（对应 turn(to:animated:)）；
/// - 顶部右上角 AweNumericText 页码（1 / N）。
class GalleryView extends StatefulWidget {
  const GalleryView({
    super.key,
    required this.slides,
    this.imageUrls = const [],
    this.jumpVersion = 0,
    this.jumpIndex,
    this.onPageChanged,
  });

  final List<List<Color>> slides;
  final List<String> imageUrls;
  final int jumpVersion;
  final int? jumpIndex;
  final ValueChanged<int>? onPageChanged;

  @override
  State<GalleryView> createState() => _GalleryViewState();
}

class _GalleryViewState extends State<GalleryView> {
  final PageController _controller = PageController();
  int _index = 0;

  int get _total =>
      widget.imageUrls.isNotEmpty ? widget.imageUrls.length : widget.slides.length;

  @override
  void didUpdateWidget(GalleryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.jumpVersion != widget.jumpVersion &&
        widget.jumpIndex != null &&
        _controller.hasClients) {
      final target = widget.jumpIndex!.clamp(0, _total - 1);
      if (target != _index) {
        _controller.animateToPage(
          target,
          duration: const Duration(milliseconds: 220),
          curve: AweMotion.springCurve(AweMotion.snappy),
        );
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _fallbackSlide(int i, int total) {
    final colors = widget.slides[i % widget.slides.length];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Center(
        child: Text(
          '图集 ${i + 1} / $total',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.72),
            fontSize: 16,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _total;
    final hasReal = widget.imageUrls.isNotEmpty;

    return Stack(
      fit: StackFit.expand,
      children: [
        PageView.builder(
          controller: _controller,
          itemCount: total,
          onPageChanged: (i) {
            setState(() => _index = i);
            widget.onPageChanged?.call(i);
          },
          itemBuilder: (context, i) {
            if (!hasReal) return _fallbackSlide(i, total);
            return ColoredBox(
              color: const Color(0xFF000000),
              child: Image.network(
                widget.imageUrls[i],
                fit: BoxFit.contain,
                headers: AppFeed.mediaHeaders,
                errorBuilder: (_, __, ___) => _fallbackSlide(i, total),
              ),
            );
          },
        ),
        Positioned(
          top: MediaQuery.paddingOf(context).top + 16,
          right: 16,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0x66000000),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AweNumericText(
                    '${_index + 1}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    ' / $total',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.75),
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
