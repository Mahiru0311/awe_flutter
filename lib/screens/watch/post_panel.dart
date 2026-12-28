// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../theme/palette.dart';

/// 对应 Awe 的作品详情与评论面板
/// 手机竖屏直接使用 prism_ui 的 SnapSheetRoute（iOS 27 实测两段停靠 [9/16, 0.9] + 惯性回弹）
Future<void> showPostPanelSheet(BuildContext context, Post post) {
  return Navigator.of(context).push(
    SnapSheetRoute<void>(
      sheetBarrierColor: const Color(0x66000000),
      barrierLabel: '关闭作品详情',
      detents: snapSheetDetents, // [9/16, 0.9]
      builder: (context, scrollController) {
        return PostPanelContent(
          post: post,
          scrollController: scrollController,
        );
      },
    ),
  );
}

class PostPanelContent extends StatelessWidget {
  const PostPanelContent({
    super.key,
    required this.post,
    this.scrollController,
  });

  final Post post;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final comments = const [
      ('林檎', '这个液态玻璃折射太通透了，安卓端用 prism_ui 真的稳。', '12分钟前', '128'),
      ('Kira', '色彩过渡很舒服，清屏原地缩成一条胶囊的细节很高级。', '38分钟前', '64'),
      ('阿泽', '期待第二步把硬解播放器和缓存接进去！', '1小时前', '41'),
      ('Momo', '手势跟手程度比普通底部弹窗强太多了。', '2小时前', '29'),
    ];

    return Surface(
      color: AweColors.cardDark,
      child: ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.24),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: post.author.avatarColor,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  post.author.name.characters.first,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      post.author.name,
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${post.publishedLabel} · ${post.place}',
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AweColors.brand,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Text(
                    '关注',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            post.words,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 15,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            '评论 (${comments.length})',
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          for (final c in comments) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: const Color(0xFF2F3345),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      c.$1.characters.first,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              c.$1,
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              c.$3,
                              style: TextStyle(
                                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          c.$2,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 13.5,
                            height: 1.38,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    c.$4,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
