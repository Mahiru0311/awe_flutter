// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../shared/poke_gesture.dart';
import '../../theme/palette.dart';

class LiveRoomInfo {
  const LiveRoomInfo({
    required this.id,
    required this.hostName,
    required this.avatarColor,
    required this.onlineCount,
    required this.likeCount,
    required this.title,
    required this.gradient,
  });

  final String id;
  final String hostName;
  final Color avatarColor;
  final int onlineCount;
  final int likeCount;
  final String title;
  final List<Color> gradient;
}

const demoLiveRooms = [
  LiveRoomInfo(
    id: 'live1',
    hostName: '夜行电台',
    avatarColor: Color(0xFF4F46E5),
    onlineCount: 4280,
    likeCount: 18420,
    title: '东京雨夜黑胶直播 · 一起听会儿歌',
    gradient: [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF0F172A)],
  ),
  LiveRoomInfo(
    id: 'live2',
    hostName: '手冲实验室',
    avatarColor: Color(0xFFB45309),
    onlineCount: 1650,
    likeCount: 6290,
    title: '周末慢生活：三款水洗豆盲测冲煮',
    gradient: [Color(0xFF451A03), Color(0xFF78350F), Color(0xFF1C1917)],
  ),
];

/// 1:1 复刻 Awe/Live/LiveRoomScreen.swift + LiveChatList.swift：
/// - 上下滑切换直播间（PageView）
/// - 全屏无状态栏，深色沉浸（.immersive()）
/// - 左上主播液态玻璃胶囊（关注按钮带缩放淡出消失动画）
/// - 右上观众重叠头像（spacing: -9）+ 在线人数 AweNumericText + 圆形关闭玻璃钮
/// - 左下公屏聊天流（带 ×N 连击 AweNumericText）
/// - 全屏非阻塞 PokeDetector + HeartLayer 狂戳飘心，单击清屏
class LiveRoomScreen extends StatefulWidget {
  const LiveRoomScreen({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<LiveRoomScreen> createState() => _LiveRoomScreenState();
}

class _LiveRoomScreenState extends State<LiveRoomScreen> {
  late final PageController _pager =
      PageController(initialPage: widget.initialIndex);

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _pager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AweTheme.dark(),
      child: Surface(
        color: AweColors.pageDark,
        child: PageView.builder(
          controller: _pager,
          scrollDirection: Axis.vertical,
          itemCount: demoLiveRooms.length,
          itemBuilder: (context, idx) => _LivePage(room: demoLiveRooms[idx]),
        ),
      ),
    );
  }
}

class _LivePage extends StatefulWidget {
  const _LivePage({required this.room});

  final LiveRoomInfo room;

  @override
  State<_LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<_LivePage> {
  final PokeHeartsController _hearts = PokeHeartsController();
  bool _isClear = false;
  bool _isFollowed = false;
  late int _likes = widget.room.likeCount;
  Timer? _chatTimer;
  final List<({String user, String text, int combo})> _messages = [
    (user: '林檎', text: '这个氛围太舒服了', combo: 1),
    (user: 'Kira', text: '液态玻璃切房间好丝滑', combo: 1),
    (user: '阿泽', text: '主播今天用什么设备？', combo: 1),
  ];

  @override
  void initState() {
    super.initState();
    _chatTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      setState(() {
        final last = _messages.last;
        if (last.text == '666') {
          _messages[_messages.length - 1] =
              (user: last.user, text: last.text, combo: last.combo + 1);
        } else {
          _messages.add((user: 'Momo', text: '666', combo: 1));
          if (_messages.length > 5) _messages.removeAt(0);
        }
      });
    });
  }

  @override
  void dispose() {
    _chatTimer?.cancel();
    _hearts.dispose();
    super.dispose();
  }

  String _shortCount(int n) =>
      n >= 10000 ? '${(n / 10000).toStringAsFixed(1)}万' : '$n';

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final scheme = ColorScheme.of(context);

    return AweGlassHost(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 直播画面 + RepaintBoundary
          RepaintBoundary(
            child: PokeDetector(
              controller: _hearts,
              onSingleTap: () => setState(() => _isClear = !_isClear),
              onPoke: (_) => setState(() => _likes++),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: widget.room.gradient,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      top: 120,
                      left: -40,
                      child: Container(
                        width: 240,
                        height: 240,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                    ),
                    Center(
                      child: Text(
                        widget.room.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

        Positioned.fill(child: HeartLayer(controller: _hearts)),

        // 顶部：主播胶囊 + 观众重叠头像胶囊 + 圆形关闭玻璃钮
        Positioned(
          top: topPad + 10,
          left: 14,
          right: 14,
          child: BarItemPresence(
            child: AweGlassFade(
              visible: !_isClear,
              child: LiquidGlassGroup(
              child: Row(
                children: [
                  // 主播信息胶囊（Flexible 防止 360dp 窄屏溢出）
                  Flexible(
                    child: LiquidGlass(
                      style: AweGlassStyle.regular(scheme),
                      borderRadius: BorderRadius.circular(22),
                      child: Container(
                        height: 44,
                        padding: EdgeInsets.only(
                          left: 4,
                          right: _isFollowed ? 14 : 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: widget.room.avatarColor,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                widget.room.hostName.characters.first,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.room.hostName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AweNumericText(
                                    _shortCount(_likes),
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.7),
                                      fontSize: 10.5,
                                    ),
                                  ),
                                  Text(
                                    '本场点赞',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.7),
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ],
                              ),
                              ],
                            ),
                          ),
                          // 关注按钮缩放淡出消失（对齐 LiveRoomScreen.swift:288）
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                scale: Tween<double>(begin: 0.6, end: 1.0)
                                    .animate(anim),
                                child: child,
                              ),
                            ),
                            child: _isFollowed
                                ? const SizedBox.shrink(key: ValueKey('followed'))
                                : Padding(
                                    key: const ValueKey('follow'),
                                    padding: const EdgeInsets.only(left: 8),
                                    child: GestureDetector(
                                      onTap: () {
                                        HapticFeedback.lightImpact();
                                        setState(() => _isFollowed = true);
                                      },
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: AweColors.brand,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 6,
                                          ),
                                          child: Text(
                                            '关注',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ),
                  const SizedBox(width: 8),
                  const Spacer(),
                  // 在线观众重叠头像（spacing: -9）
                  LiquidGlass(
                    style: AweGlassStyle.regular(scheme),
                    borderRadius: BorderRadius.circular(22),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 60,
                            height: 28,
                            child: Stack(
                              children: const [
                                Positioned(
                                  left: 0,
                                  child: _MiniAvatar(Color(0xFF2563EB), 'L'),
                                ),
                                Positioned(
                                  left: 16,
                                  child: _MiniAvatar(Color(0xFFDB2777), 'K'),
                                ),
                                Positioned(
                                  left: 32,
                                  child: _MiniAvatar(Color(0xFF0F766E), 'M'),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          AweNumericText(
                            _shortCount(widget.room.onlineCount),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 关闭圆钮
                  AweGlassPill(
                    height: 44,
                    padding: EdgeInsets.zero,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Icon(
                          AweGlyphs.close,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              ),
            ),
          ),
        ),

        // 左下角公屏聊天流（LiveChatList.swift）
        Positioned(
          left: 14,
          right: 100,
          bottom: bottomPad + 20,
          child: AweGlassFade(
            visible: !_isClear,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final m in _messages)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x52000000),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${m.user}：',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Flexible(
                              child: Text(
                                m.text,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            if (m.combo > 1) ...[
                              const SizedBox(width: 6),
                              AweNumericText(
                                '×${m.combo}',
                                style: const TextStyle(
                                  color: AweColors.brand,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ],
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
    );
  }
}

class _MiniAvatar extends StatelessWidget {
  const _MiniAvatar(this.color, this.initial);

  final Color color;
  final String initial;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0x66000000), width: 1.5),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
