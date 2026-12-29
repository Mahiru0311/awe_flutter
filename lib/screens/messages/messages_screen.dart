// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/router.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

class _ChatItem {
  _ChatItem({
    required this.name,
    required this.preview,
    required this.time,
    required this.color,
    required this.unread,
  });

  final String name;
  final String preview;
  final String time;
  final Color color;
  bool unread;
}

/// 对应 Awe/Messages/MessagesScreen.swift：
/// - 会话列表行本身不使用液态玻璃，也不套 ElasticPress 缩放（保持原版干净列表手感）
/// - 只有顶部返回圆形按钮使用液态玻璃
/// - 点击会话进入 ChatScreen 并清除未读（私信收发待接入 DYNativeIM）
class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  final List<_ChatItem> _chats = [
    _ChatItem(
      name: '林间快门',
      preview: '谢谢喜欢！晚霞那张用 35mm 拍的。',
      time: '12分钟前',
      color: const Color(0xFF2563EB),
      unread: true,
    ),
    _ChatItem(
      name: '手冲日记',
      preview: '三段注水闷蒸 30 秒刚刚好。',
      time: '1小时前',
      color: const Color(0xFFB45309),
      unread: false,
    ),
    _ChatItem(
      name: '晚风与海',
      preview: '镰仓海边下午五点光线最柔和。',
      time: '昨天',
      color: const Color(0xFFDB2777),
      unread: false,
    ),
    _ChatItem(
      name: '远山公路',
      preview: '北海道那段路秋天来特别美。',
      time: '周二',
      color: const Color(0xFF0F766E),
      unread: false,
    ),
  ];

  void _openChat(_ChatItem c) {
    setState(() => c.unread = false);
    final router = RouterScope.of(context, listen: false);
    router.open(AppRoute.chat(c.name));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    return Surface(
      color: AweColors.page(context),
      child: AweGlassHost(
        child: Stack(
          children: [
            Positioned.fill(
              child: ListView.builder(
                padding: EdgeInsets.fromLTRB(16, topPad + 70, 16, 28),
                itemCount: _chats.length,
                itemBuilder: (context, i) {
                  final c = _chats[i];
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _openChat(c),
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
                                color: c.color,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                c.name.characters.first,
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
                                    c.name,
                                    style: TextStyle(
                                      color: scheme.onSurface,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    c.preview,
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
                                  c.time,
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 11.5,
                                  ),
                                ),
                                if (c.unread) ...[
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
                        height: 44,
                        padding: EdgeInsets.zero,
                        onTap: () => Navigator.of(context).maybePop(),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: Icon(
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
        ),
      ),
    );
  }
}

/// 私信会话页（对应 iOS ChatScreen）：本地会话气泡 + 输入发送；
/// 真实收发需接入 DYNativeIM（抖音私信长连接），当前为本地回显会话。
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.title});

  final String title;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  late final List<({bool mine, String text})> _messages = [
    (mine: false, text: '你好，欢迎来到 ${widget.title} 的私信会话'),
    (mine: false, text: '（当前为本地演示会话，真实私信需接入抖音 IM 通道）'),
  ];

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _messages.add((mine: true, text: text));
      _messages.add((mine: false, text: '收到：$text（演示回显）'));
      _input.clear();
    });
    _focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    final darkScheme = AweTheme.dark().colorScheme;

    return Theme(
      data: AweTheme.dark(),
      child: Surface(
        color: AweColors.pageDark,
        child: AweGlassHost(
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.only(bottom: kb),
                  child: Column(
                    children: [
                      SizedBox(height: topPad + 64),
                      Expanded(
                        child: ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          itemCount: _messages.length,
                          itemBuilder: (context, i) {
                            final m = _messages[i];
                            return Align(
                              alignment: m.mine
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                constraints: BoxConstraints(
                                  maxWidth:
                                      MediaQuery.sizeOf(context).width * 0.72,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: m.mine
                                      ? AweColors.brand
                                      : const Color(0xFF252833),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Text(
                                  m.text,
                                  style: const TextStyle(
                                    color: Color(0xFFFFFFFF),
                                    fontSize: 14.5,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          8,
                          12,
                          bottomPad + 12,
                        ),
                        child: LiquidGlassGroup(
                          child: Row(
                            children: [
                              Expanded(
                                child: AweGlassPill(
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  style: AweGlassStyle.pill(darkScheme),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: EditableText(
                                      controller: _input,
                                      focusNode: _focus,
                                      style: const TextStyle(
                                        color: Color(0xFFFFFFFF),
                                        fontSize: 14.5,
                                      ),
                                      cursorColor: AweColors.brand,
                                      backgroundCursorColor:
                                          const Color(0x66FFFFFF),
                                      onSubmitted: (_) => _send(),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              AweGlassPill(
                                height: 44,
                                padding: EdgeInsets.zero,
                                style: AweGlassStyle.pill(darkScheme),
                                onTap: _send,
                                child: SizedBox(
                                  width: 54,
                                  height: 44,
                                  child: Center(
                                    child: Icon(
                                      AweGlyphs.forward,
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
                  ),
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
                          height: 44,
                          padding: EdgeInsets.zero,
                          onTap: () => Navigator.of(context).maybePop(),
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(
                              child: Icon(
                                AweGlyphs.back,
                                size: 20,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: BarItemPresence.title(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFFFFFFF),
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
