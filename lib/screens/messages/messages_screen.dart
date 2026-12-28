// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/router.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 对应 Awe/Messages/MessagesScreen.swift：
/// - 会话列表行本身不使用液态玻璃，也不套 ElasticPress 缩放（保持原版干净列表手感）
/// - 只有顶部返回圆形按钮使用液态玻璃
/// 注：演示会话将在第二步移植 AweCore/Message/DYNativeIM 后替换为真实私信流
class MessagesScreen extends StatelessWidget {
  const MessagesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    const chats = [
      ('林间快门', '谢谢喜欢！晚霞那张用 35mm 拍的。', '12分钟前', Color(0xFF2563EB), true),
      ('手冲日记', '三段注水闷蒸 30 秒刚刚好。', '1小时前', Color(0xFFB45309), false),
      ('晚风与海', '镰仓海边下午五点光线最柔和。', '昨天', Color(0xFFDB2777), false),
      ('远山公路', '北海道那段路秋天来特别美。', '周二', Color(0xFF0F766E), false),
    ];

    return Surface(
      color: AweColors.page(context),
      child: AweGlassHost(
        child: Stack(
          children: [
            Positioned.fill(
              child: ListView.builder(
                padding: EdgeInsets.fromLTRB(16, topPad + 70, 16, 28),
                itemCount: chats.length,
                itemBuilder: (context, i) {
                  final c = chats[i];
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => RouterScope.of(context)
                        .showNotice('与 ${c.$1} 的会话（待接入 DYNativeIM）'),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: scheme.outlineVariant,
                            width: 0.5,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        child: Row(
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: c.$4,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                c.$1.characters.first,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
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
                                    c.$1,
                                    style: TextStyle(
                                      color: scheme.onSurface,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    c.$2,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: scheme.onSurfaceVariant,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  c.$3,
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 11.5,
                                  ),
                                ),
                                if (c.$5) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: const BoxDecoration(
                                      color: AweColors.brand,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              
            ),
          ),
          Positioned(
            top: topPad + 8,
            left: 14,
            right: 14,
            child: LiquidGlassGroup(
              child: Row(
                children: [
                  BarItemPresence(
                    child: AweGlassPill(
  steadyFrost: true,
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
                  ),
                  const SizedBox(width: 12),
                  BarItemPresence.title(
                    child: Text(
                      '消息',
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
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
