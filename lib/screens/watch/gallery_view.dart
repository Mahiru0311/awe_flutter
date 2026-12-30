// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../core/app_feed.dart';
import '../../shared/awe_animations.dart';
import '../../shared/glass_surface.dart';

/// 1:1 复刻 Awe/Feed/GalleryView.swift + PageBar.swift：
/// - 有真实 imageUrls 时通过 Image.network（携带抖音请求头）加载真实图集，失败或离线回退到渐变占位；
/// - 支持双指缩放 / 双击放大还原 / 放大后拖拽平移（对应 iOS GalleryView 的 zoom）；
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
    this.onZoomChanged,
    this.menuBuilder,
  });

  final List<List<Color>> slides;
  final List<String> imageUrls;
  final int jumpVersion;
  final int? jumpIndex;
  final ValueChanged<int>? onPageChanged;
  final ValueChanged<bool>? onZoomChanged;

  /// 长按菜单（保存 / 分享），传入当前页序号
  final List<PopupMenuItem> Function(int index)? menuBuilder;

  @override
  State<GalleryView> createState() => _GalleryViewState();
}

class _GalleryViewState extends State<GalleryView> {
  final PageController _controller = PageController();
  int _index = 0;
  bool _zoomed = false;

  int get _total => widget.imageUrls.isNotEmpty
      ? widget.imageUrls.length
      : widget.slides.length;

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

  void _setZoomed(bool v) {
    if (_zoomed == v) return;
    setState(() => _zoomed = v);
    widget.onZoomChanged?.call(v);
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

  Widget _realSlide(int i, int total) {
    return ColoredBox(
      color: const Color(0xFF000000),
      child: _ZoomableImage(
        key: ValueKey('gal-${widget.imageUrls[i]}'),
        url: widget.imageUrls[i],
        onZoomChanged: _setZoomed,
        fallback: () => _fallbackSlide(i, total),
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
          // 放大后锁住横滑翻页，让手势用于平移图片
          physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
          onPageChanged: (i) {
            _setZoomed(false);
            setState(() => _index = i);
            widget.onPageChanged?.call(i);
          },
          itemBuilder: (context, i) {
            final slide = hasReal
                ? _realSlide(i, total)
                : _fallbackSlide(i, total);
            final menu = widget.menuBuilder;
            if (menu == null) return slide;
            return ContextMenuRegion(menuBuilder: (_) => menu(i), child: slide);
          },
        ),
        Positioned(
          top: MediaQuery.paddingOf(context).top + 16,
          right: 16,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0x66000000),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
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
        ),
      ],
    );
  }
}

/// 可双指缩放 / 双击放大 / 平移的图集图片
class _ZoomableImage extends StatefulWidget {
  const _ZoomableImage({
    super.key,
    required this.url,
    required this.fallback,
    required this.onZoomChanged,
  });

  final String url;
  final Widget Function() fallback;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage>
    with SingleTickerProviderStateMixin {
  final TransformationController _tx = TransformationController();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _matrixAnim;
  Offset? _doubleTapPos;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      if (_matrixAnim != null) _tx.value = _matrixAnim!.value;
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    _tx.dispose();
    super.dispose();
  }

  void _animateTo(Matrix4 target, bool zoomed) {
    _matrixAnim = Matrix4Tween(begin: _tx.value, end: target).animate(
      CurvedAnimation(
        parent: _anim,
        curve: AweMotion.springCurve(AweMotion.snappy),
      ),
    );
    _anim.forward(from: 0);
    _zoomed = zoomed;
    widget.onZoomChanged(zoomed);
  }

  void _onDoubleTap() {
    if (_zoomed) {
      _animateTo(Matrix4.identity(), false);
      return;
    }
    final size = context.size;
    final focus =
        _doubleTapPos ?? Offset(size?.width ?? 0, size?.height ?? 0) / 2;
    const scale = 2.4;
    final m = Matrix4.identity()
      ..translateByDouble(
        -focus.dx * (scale - 1),
        -focus.dy * (scale - 1),
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
    _animateTo(m, true);
    HapticFeedback.selectionClick();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: (d) => _doubleTapPos = d.localPosition,
      onDoubleTap: _onDoubleTap,
      child: InteractiveViewer(
        transformationController: _tx,
        minScale: 1.0,
        maxScale: 4.5,
        panEnabled: _zoomed,
        scaleEnabled: true,
        onInteractionEnd: (_) {
          final zoomed = _tx.value.getMaxScaleOnAxis() > 1.04;
          if (zoomed != _zoomed) {
            _zoomed = zoomed;
            widget.onZoomChanged(zoomed);
          }
        },
        child: SizedBox.expand(
          child: Image.network(
            widget.url,
            fit: BoxFit.contain,
            headers: AppFeed.mediaHeaders,
            cacheWidth: 1080,
            errorBuilder: (_, __, ___) => widget.fallback(),
          ),
        ),
      ),
    );
  }
}
