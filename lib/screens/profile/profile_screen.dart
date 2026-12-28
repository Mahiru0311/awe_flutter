// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/card_wall.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 对应 Awe/Profile/ProfileScreens.swift：我的主页
class MeScreen extends StatelessWidget {
  const MeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return _ProfileView(
      author: const Author(
        id: 'me',
        name: '我的 Awe',
        place: '东京',
        avatarColor: AweColors.brand,
        bio: '用 FlClash prism_ui 1:1 复刻的液态玻璃客户端',
        followers: '2,418',
        likes: '1.9万',
        following: '86',
      ),
      isMe: true,
    );
  }
}

/// 对应 Awe/Profile/ProfileScreens.swift：作者主页
class AuthorScreen extends StatelessWidget {
  const AuthorScreen({super.key, required this.author});

  final Author author;

  @override
  Widget build(BuildContext context) {
    return _ProfileView(author: author, isMe: false);
  }
}

class _ProfileView extends StatelessWidget {
  const _ProfileView({required this.author, required this.isMe});

  final Author author;
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    return Surface(
      color: AweColors.page(context),
      child: AweGlassHost(
        child: Stack(
          children: [
            Positioned.fill(
              child: ListView(
                padding: EdgeInsets.fromLTRB(14, topPad + 72, 14, 36),
                children: [
                  Row(
                    children: [
                      Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: author.avatarColor,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          author.name.characters.first,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              author.name,
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (author.place.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                author.place,
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (author.bio.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      author.bio,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 14,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      _Stat(value: author.likes, label: '获赞'),
                      const SizedBox(width: 24),
                      _Stat(value: author.following, label: '关注'),
                      const SizedBox(width: 24),
                      _Stat(value: author.followers, label: '粉丝'),
                    ],
                  ),
                  const SizedBox(height: 22),
                  CardWall(posts: demoPosts.take(4).toList()),
                ],
              
            ),
          ),
          Positioned(
            top: topPad + 8,
            left: 14,
            right: 14,
            child: LiquidGlassGroup(
              child: Row(
                children: [
                  AweGlassPill(
                    height: 44,
                    padding: EdgeInsets.zero,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: GlyphIcon(
                          AweGlyphs.back,
                          size: 20,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (isMe)
                    AweGlassPill(
                      height: 44,
                      padding: EdgeInsets.zero,
                      onTap: () => router.open(AppRoute.settings),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: GlyphIcon(
                            AweGlyphs.settings,
                            size: 20,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      )
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          label,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
        ),
      ],
    );
  }
}
