// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import '../app/models.dart';
import '../core/app_feed.dart';

/// 真实作者头像组件：有 avatarUrl 时走 Image.network（携带抖音请求头），失败或离线时回退到首字色块。
class AweAvatar extends StatelessWidget {
  const AweAvatar({
    super.key,
    required this.author,
    required this.size,
  });

  final Author author;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = author.avatarUrl;
    final initial = author.name.isNotEmpty ? author.name.characters.first : 'A';
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: author.avatarColor,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: const Color(0xFFFFFFFF),
          fontSize: size * 0.4,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    if (url == null || url.isEmpty) return fallback;

    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Image.network(
          url,
          width: size,
          height: size,
          cacheWidth: (size * 2).round().clamp(48, 256),
          fit: BoxFit.cover,
          headers: AppFeed.mediaHeaders,
          errorBuilder: (_, __, ___) => fallback,
        ),
      ),
    );
  }
}
