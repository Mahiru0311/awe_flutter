// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../app/models.dart';
import '../core/app_feed.dart';
import '../screens/watch/watch_screen.dart';
import '../shared/awe_avatar.dart';
import '../shared/awe_glyphs.dart';
import '../theme/palette.dart';

/// 对应 Awe/Shared/CardWall.swift 的响应式瀑布流（手机 2 列 / 平板 3-4 列）
/// 每张卡片直接复用 prism_ui 的 OpenContainer(transition: OpenContainerTransition.zoom)，
/// 实现 1:1 iOS 27 卡片原地缩放展开到 WatchScreen + 跟手下拉/侧滑缩回原位！
class CardWall extends StatelessWidget {
  const CardWall({
    super.key,
    required this.posts,
    this.onBeforeOpen,
  });

  final List<Post> posts;
  final ValueChanged<int>? onBeforeOpen;

  int _columnsFor(double width) {
    if (width >= 1000) return 4;
    if (width >= 680) return 3;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = _columnsFor(constraints.maxWidth);
        const gap = 10.0;
        final buckets = List.generate(cols, (_) => <int>[]);
        for (int i = 0; i < posts.length; i++) {
          buckets[i % cols].add(i);
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (int c = 0; c < cols; c++) ...[
              if (c > 0) const SizedBox(width: gap),
              Expanded(
                child: Column(
                  children: [
                    for (final index in buckets[c]) ...[
                      _WallCard(
                        post: posts[index],
                        index: index,
                        onBeforeOpen: onBeforeOpen,
                      ),
                      const SizedBox(height: gap),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _WallCard extends StatelessWidget {
  const _WallCard({
    required this.post,
    required this.index,
    this.onBeforeOpen,
  });

  final Post post;
  final int index;
  final ValueChanged<int>? onBeforeOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(14),
    );

    return OpenContainer<void>(
      closedShape: shape,
      transition: OpenContainerTransition.zoom,
      openBuilder: (context, close) => WatchScreen(initialIndex: index),
      closedBuilder: (context, open) {
        return ElasticPress(
          maxGrowth: 6,
          child: GestureDetector(
            onTap: () {
              onBeforeOpen?.call(index);
              open();
            },
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: AweColors.card(context),
                shape: shape,
                shadows: [
                  BoxShadow(
                    color: const Color(0xFF000000).withValues(
                      alpha: scheme.brightness == Brightness.dark ? 0.28 : 0.06,
                    ),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
                    aspectRatio: post.aspect,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: post.gradient,
                        ),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (post.coverUrl != null && post.coverUrl!.isNotEmpty)
                            ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(14),
                              ),
                              child: ColoredBox(
                                color: const Color(0xFF0F1016),
                                child: Image.network(
                                  post.coverUrl!,
                                  cacheWidth: 540,
                                  // Awe 1.1.1：直播卡片按比例留边，不再放大裁切
                                  fit: post.isLive ? BoxFit.contain : BoxFit.cover,
                                headers: AppFeed.mediaHeaders,
                                  errorBuilder: (_, __, ___) =>
                                      const SizedBox.shrink(),
                                ),
                              ),
                            ),
                          Positioned(
                            top: 8,
                            right: 8,
                            child: post.isGallery
                                ? DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: const Color(0x66000000),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      child: Text(
                                        '图集',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  )
                                : Container(
                                    width: 22,
                                    height: 22,
                                    decoration: const BoxDecoration(
                                      color: Color(0x5A000000),
                                      shape: BoxShape.circle,
                                    ),
                                    alignment: Alignment.center,
                                    child: const GlyphIcon(
                                      AweGlyphs.play,
                                      size: 11,
                                      fill: 1,
                                      color: Colors.white,
                                    ),
                                  ),
                          ),
                          Positioned(
                            left: 8,
                            bottom: 8,
                            child: Text(
                              post.place,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.words,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 13.5,
                            height: 1.32,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            AweAvatar(author: post.author, size: 18),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                post.author.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                            GlyphIcon(
                              AweGlyphs.heart,
                              size: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              post.likesLabel,
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 11.5,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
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
      },
    );
  }
}
