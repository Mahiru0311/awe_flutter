// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app/models.dart';
import '../../app/router.dart';
import '../../core/app_feed.dart';
import '../../core/comment_media.dart';
import '../../core/live_chat.dart';
import '../../core/live_im.dart';
import '../../core/native_bridge.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_avatar.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../shared/poke_gesture.dart';
import '../../theme/palette.dart';

/// 直播间（对齐 Awe/Live/LiveRoomScreen.swift + LiveChatList.swift）：
/// - 上下滑切换真实直播间（推荐直播接口 / 首页直播卡片带入）
/// - 真实拉流：HLS 优先，失败自动切下一线路（FLV 兜底），封面占位 + 重连
/// - 真实弹幕：隐藏官方直播页截 WebSocket / im/fetch 帧解 protobuf，文字/表情/礼物/进场/点赞/下播
/// - 真实发言与点赞：走官网输入框和点赞层（由官方页面自己补签名）
/// - 左下公屏聊天流、礼物横幅动效、狂戳飘心、顶部主播/观众信息、分享
class LiveRoomScreen extends StatefulWidget {
  const LiveRoomScreen({super.key, this.initialRoom, this.rooms = const []});

  final LiveRoom? initialRoom;
  final List<LiveRoom> rooms;

  @override
  State<LiveRoomScreen> createState() => _LiveRoomScreenState();
}

class _LiveRoomScreenState extends State<LiveRoomScreen> {
  late List<LiveRoom> _rooms;
  late int _index;
  PageController? _pager;
  final LiveChatController _chat = LiveChatController();
  bool _ready = false;
  bool _booting = false;
  bool _fetching = false;
  bool _noMore = false;
  String? _bootError;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _rooms = List<LiveRoom>.from(widget.rooms);
    final initial = widget.initialRoom;
    if (initial != null && !_rooms.any((r) => r.id == initial.id)) {
      _rooms.insert(0, initial);
    }
    if (_rooms.isEmpty) {
      _booting = true;
    } else {
      _finishBoot();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_booting) _fetchRooms();
    });
  }

  void _finishBoot() {
    var idx = 0;
    final initial = widget.initialRoom;
    if (initial != null) {
      final i = _rooms.indexWhere((r) => r.id == initial.id);
      if (i >= 0) idx = i;
    }
    _index = idx;
    _pager = PageController(initialPage: idx);
    _ready = true;
    _chat.open(_rooms[idx]);
  }

  Future<void> _fetchRooms() async {
    if (_fetching) return;
    _fetching = true;
    try {
      final router = RouterScope.of(context, listen: false);
      final rooms = await router.bridge.fetchLiveRooms();
      if (!mounted) return;
      if (rooms.isEmpty) {
        setState(() {
          _booting = false;
          _bootError = '暂时没有正在直播的房间';
        });
        return;
      }
      _rooms = rooms;
      _finishBoot();
      setState(() {
        _booting = false;
        _bootError = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _booting = false;
          _bootError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      _fetching = false;
    }
  }

  Future<void> _loadMore() async {
    if (_fetching || _noMore) return;
    _fetching = true;
    try {
      final router = RouterScope.of(context, listen: false);
      final more = await router.bridge.fetchLiveRooms();
      if (!mounted) return;
      final have = _rooms.map((r) => r.id).toSet();
      final fresh = more.where((r) => !have.contains(r.id)).toList();
      if (fresh.isEmpty) {
        _noMore = true;
      } else {
        setState(() => _rooms.addAll(fresh));
      }
    } catch (_) {
      // 拉取下一页失败不打扰当前观看
    } finally {
      _fetching = false;
    }
  }

  void _onPageChanged(int i) {
    if (i < 0 || i >= _rooms.length) return;
    setState(() => _index = i);
    _chat.open(_rooms[i]);
    if (i >= _rooms.length - 3) _loadMore();
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _pager?.dispose();
    _chat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AweTheme.dark(),
      child: Surface(
        color: AweColors.pageDark,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_bootError != null)
              _LiveBootError(
                message: _bootError!,
                onRetry: () {
                  setState(() {
                    _bootError = null;
                    _booting = true;
                  });
                  _fetchRooms();
                },
              )
            else if (!_ready)
              const Center(
                child: ActivityIndicator(size: 28, color: Colors.white),
              )
            else
              PageView.builder(
                controller: _pager,
                scrollDirection: Axis.vertical,
                itemCount: _rooms.length,
                onPageChanged: _onPageChanged,
                itemBuilder: (context, i) {
                  final room = _rooms[i];
                  return _LivePage(
                    key: ValueKey(room.id),
                    room: room,
                    chat: _chat,
                    active: i == _index,
                    onLoadMore: i == _rooms.length - 1 ? _loadMore : null,
                  );
                },
              ),
            // 隐藏官方直播页：只用来连弹幕服务器和提供发言/点赞入口
            if (_ready)
              Positioned(
                left: -200,
                top: -200,
                width: 1,
                height: 1,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: Opacity(
                      opacity: 0,
                      child: WebViewWidget(controller: _chat.webController),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LiveBootError extends StatelessWidget {
  const _LiveBootError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(AweGlyphs.play, size: 34, color: Color(0x99FFFFFF)),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xCCFFFFFF),
                fontSize: 14,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            AweGlassPill(
              onTap: onRetry,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                child: Text(
                  '重试',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一间直播间
class _LivePage extends StatefulWidget {
  const _LivePage({
    super.key,
    required this.room,
    required this.chat,
    required this.active,
    this.onLoadMore,
  });

  final LiveRoom room;
  final LiveChatController chat;
  final bool active;
  final VoidCallback? onLoadMore;

  @override
  State<_LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<_LivePage> {
  final PokeHeartsController _hearts = PokeHeartsController();
  final TextEditingController _inputCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  bool _isClear = false;
  bool _writing = false;
  bool _sending = false;
  bool _followed = false;
  LiveChatMessage? _gift;
  Timer? _giftTimer;
  String? _lastGiftId;

  LiveChatController get _chat => widget.chat;

  @override
  void initState() {
    super.initState();
    _chat.addListener(_onChat);
    _followed = widget.room.ownerFollow == 1;
  }

  @override
  void didUpdateWidget(covariant _LivePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat != widget.chat) {
      oldWidget.chat.removeListener(_onChat);
      widget.chat.addListener(_onChat);
    }
    if (!widget.active && oldWidget.active) {
      _giftTimer?.cancel();
      _gift = null;
      _writing = false;
      _inputFocus.unfocus();
    }
  }

  @override
  void dispose() {
    _chat.removeListener(_onChat);
    _giftTimer?.cancel();
    _hearts.dispose();
    _inputCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onChat() {
    if (!mounted || !widget.active) return;
    // 礼物横幅动效：最新一条礼物出现/连击累加时弹出，3.2 秒后淡出
    LiveChatMessage? lastGift;
    final msgs = _chat.messages;
    for (var i = msgs.length - 1; i >= 0; i--) {
      if (msgs[i].kind == 'gift') {
        lastGift = msgs[i];
        break;
      }
    }
    if (lastGift != null &&
        (lastGift.id != _lastGiftId ||
            (_gift != null && lastGift.count != _gift!.count))) {
      _lastGiftId = lastGift.id;
      _giftTimer?.cancel();
      setState(() => _gift = lastGift);
      _giftTimer = Timer(const Duration(milliseconds: 3200), () {
        if (mounted) setState(() => _gift = null);
      });
    }
  }

  bool _allowPoke() {
    if (_isClear) return false;
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) {
      router.showNotice('请先登录抖音');
      router.open(AppRoute.login);
      return false;
    }
    return true;
  }

  void _likeAt(Offset point) {
    if (!_allowPoke()) return;
    _hearts.pop(point);
    _chat.like();
    HapticFeedback.lightImpact();
  }

  void _likeButton() {
    final size = MediaQuery.sizeOf(context);
    _likeAt(Offset(size.width - 54, size.height - 170));
  }

  void _toggleClear() {
    if (_writing) {
      setState(() => _writing = false);
      _inputFocus.unfocus();
      return;
    }
    setState(() => _isClear = !_isClear);
  }

  void _openWriting() {
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) {
      router.showNotice('请先登录抖音');
      router.open(AppRoute.login);
      return;
    }
    if (_chat.speaking == LiveSpeaking.unavailable) {
      router.showNotice(_chat.speakingNote ?? '直播间暂不能发言');
      return;
    }
    setState(() => _writing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocus.requestFocus();
    });
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) {
      router.showNotice('请先登录抖音');
      router.open(AppRoute.login);
      return;
    }
    setState(() => _sending = true);
    try {
      await _chat.send(text);
      if (!mounted) return;
      _inputCtrl.clear();
      _inputFocus.unfocus();
      setState(() => _writing = false);
      HapticFeedback.lightImpact();
    } catch (e) {
      if (!mounted) return;
      router.showNotice(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _follow() async {
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) {
      router.showNotice('请先登录抖音');
      router.open(AppRoute.login);
      return;
    }
    if (_followed) return;
    HapticFeedback.lightImpact();
    setState(() => _followed = true);
    await router.toggleFollow(widget.room.toAuthor());
  }

  void _share() async {
    final room = widget.room;
    final ok = await NativeBridge.shareText(
      '${room.title.isEmpty ? '${room.owner} 的直播间' : room.title} ${room.webUrl}',
    );
    if (!mounted) return;
    if (!ok) {
      RouterScope.of(context, listen: false).showNotice('无法打开系统分享');
    }
  }

  String _onlineLabel() {
    if (_chat.online != null) return LiveImParser.shortCount(_chat.online!);
    return widget.room.viewers;
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    final scheme = ColorScheme.of(context);

    return Stack(
      fit: StackFit.expand,
      children: [
        // 直播画面 + 飘心
        RepaintBoundary(
          child: PokeDetector(
            controller: _hearts,
            onSingleTap: _toggleClear,
            onPoke: _likeAt,
            allowPoke: _allowPoke,
            child: _LiveVideo(room: widget.room, active: widget.active),
          ),
        ),
        Positioned.fill(child: HeartLayer(controller: _hearts)),

        AnimatedBuilder(
          animation: _chat,
          builder: (context, _) {
            final online = _onlineLabel();
            final likes = _chat.likes;
            final viewers = _chat.viewers;
            return Stack(
              fit: StackFit.expand,
              children: [
                // 顶部：主播胶囊 + 观众 + 关闭
                if (!_isClear)
                  Positioned(
                    top: topPad + 10,
                    left: 14,
                    right: 14,
                    child: AweGlassFade(
                      visible: true,
                      child: LiquidGlassGroup(
                        child: Row(
                          children: [
                            Flexible(
                              child: LiquidGlass(
                                style: AweGlassStyle.regular(scheme),
                                borderRadius: BorderRadius.circular(22),
                                child: Container(
                                  height: 44,
                                  padding: EdgeInsets.only(
                                    left: 4,
                                    right: _followed ? 14 : 6,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () =>
                                            RouterScope.of(
                                              context,
                                              listen: false,
                                            ).open(
                                              AppRoute.authorPage(
                                                widget.room.toAuthor(),
                                              ),
                                            ),
                                        child: AweAvatar(
                                          author: widget.room.toAuthor(),
                                          size: 36,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              widget.room.owner.isEmpty
                                                  ? '抖音主播'
                                                  : widget.room.owner,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            if (likes != null)
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  AweNumericText(
                                                    LiveImParser.shortCount(
                                                      likes,
                                                    ),
                                                    style: TextStyle(
                                                      color: Colors.white
                                                          .withValues(
                                                            alpha: 0.7,
                                                          ),
                                                      fontSize: 10.5,
                                                    ),
                                                  ),
                                                  Text(
                                                    '本场点赞',
                                                    style: TextStyle(
                                                      color: Colors.white
                                                          .withValues(
                                                            alpha: 0.7,
                                                          ),
                                                      fontSize: 10.5,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (!_followed)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            left: 8,
                                          ),
                                          child: PressRegion(
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            onTap: _follow,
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
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Spacer(),
                            if (online.isNotEmpty)
                              LiquidGlass(
                                style: AweGlassStyle.regular(scheme),
                                borderRadius: BorderRadius.circular(22),
                                child: Container(
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (viewers.isNotEmpty) ...[
                                        SizedBox(
                                          width: viewers.length >= 3
                                              ? 60
                                              : 16.0 +
                                                    (viewers.length - 1) * 16,
                                          height: 28,
                                          child: Stack(
                                            children: [
                                              for (
                                                var i = 0;
                                                i < viewers.length && i < 3;
                                                i++
                                              )
                                                Positioned(
                                                  left: i * 16.0,
                                                  child: _MiniAvatar(
                                                    url: viewers[i],
                                                    size: 28,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      AweNumericText(
                                        online,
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

                // 礼物横幅动效
                if (_gift != null)
                  Positioned(
                    left: 14,
                    top: topPad + 66,
                    child: _GiftBanner(message: _gift!),
                  ),

                // 底部：公屏聊天 + 输入条 / 点赞分享
                if (!_isClear)
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: bottomPad + 12 + kb,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: _writing ? 108 : 190,
                          child: _LiveChatList(chat: _chat),
                        ),
                        if (_chat.hasEnded &&
                            _chat.speaking == LiveSpeaking.loading)
                          const SizedBox(height: 4),
                        const SizedBox(height: 8),
                        if (_writing)
                          _buildWritingBar(scheme)
                        else
                          _buildBottomRow(scheme),
                      ],
                    ),
                  ),

                if (_chat.hasEnded)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x8C000000),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            '直播已结束',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildWritingBar(ColorScheme scheme) {
    return LiquidGlass(
      style: AweGlassStyle.regular(scheme),
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(
        height: 46,
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 8),
          child: Row(
            children: [
              Expanded(
                child: EditableText(
                  controller: _inputCtrl,
                  focusNode: _inputFocus,
                  style: const TextStyle(color: Colors.white, fontSize: 14.5),
                  cursorColor: AweColors.brand,
                  backgroundCursorColor: Colors.white,
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 6),
              PressRegion(
                shape: const CircleBorder(),
                onTap: _sending ? null : _send,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    AweGlyphs.arrowUp,
                    size: 19,
                    color: _sending
                        ? Colors.white.withValues(alpha: 0.45)
                        : AweColors.brand,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomRow(ColorScheme scheme) {
    final pill = AweGlassStyle.regular(scheme);
    return Row(
      children: [
        Expanded(
          child: PressRegion(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            onTap: _openWriting,
            child: LiquidGlass(
              style: pill,
              borderRadius: BorderRadius.circular(22),
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    Text(
                      _chat.speaking == LiveSpeaking.unavailable
                          ? (_chat.speakingNote ?? '暂不能发言')
                          : '说点什么',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: 14,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      AweGlyphs.smile,
                      size: 19,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        PressRegion(
          shape: const CircleBorder(),
          onTap: _likeButton,
          child: LiquidGlass(
            style: pill,
            borderRadius: BorderRadius.circular(22),
            child: const SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Icon(AweGlyphs.heart, size: 20, color: AweColors.brand),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        PressRegion(
          shape: const CircleBorder(),
          onTap: _share,
          child: LiquidGlass(
            style: pill,
            borderRadius: BorderRadius.circular(22),
            child: const SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Icon(AweGlyphs.share, size: 19, color: Colors.white),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 直播拉流：HLS 优先，初始化失败自动尝试下一线路，重新连接/切后台自动释放
class _LiveVideo extends StatefulWidget {
  const _LiveVideo({required this.room, required this.active});

  final LiveRoom room;
  final bool active;

  @override
  State<_LiveVideo> createState() => _LiveVideoState();
}

class _LiveVideoState extends State<_LiveVideo> {
  VideoPlayerController? _ctrl;
  int _urlIndex = 0;
  bool _initializing = false;
  bool _playing = false;
  bool _ended = false;
  bool _trying = false;
  String? _error;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant _LiveVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room.id != widget.room.id) {
      _urlIndex = 0;
      _resetAndStart();
    } else if (widget.active && !oldWidget.active) {
      _resetAndStart();
    } else if (!widget.active && oldWidget.active) {
      _stop();
    }
  }

  void _resetAndStart() {
    _stop();
    if (widget.active) _start();
  }

  void _stop() {
    _epoch++;
    _disposeCtrl();
    if (mounted) {
      setState(() {
        _playing = false;
        _initializing = false;
        _ended = false;
        _error = null;
      });
    }
  }

  Future<void> _disposeCtrl() async {
    final ctrl = _ctrl;
    _ctrl = null;
    if (ctrl == null) return;
    try {
      ctrl.removeListener(_onTick);
      await ctrl.pause();
    } catch (_) {}
    try {
      await ctrl.dispose();
    } catch (_) {}
  }

  List<String>? _resolvedUrls;
  bool _didResolve = false;

  List<String> get _effectiveUrls {
    final r = _resolvedUrls;
    if (r != null && r.isNotEmpty) return r;
    return widget.room.streamUrls;
  }

  Future<bool> _refreshRoomUrls() async {
    if (_didResolve || widget.room.webRid.isEmpty || !mounted) return false;
    _didResolve = true;
    try {
      final fresh = await RouterScope.of(context, listen: false)
          .bridge
          .resolveLiveRoom(widget.room.webRid);
      final urls = fresh?.streamUrls ?? const <String>[];
      if (urls.isNotEmpty && mounted) {
        _resolvedUrls = urls;
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _start() async {
    var urls = _effectiveUrls;
    if (urls.isEmpty) {
      if (await _refreshRoomUrls()) {
        urls = _effectiveUrls;
      }
    }
    if (urls.isEmpty) {
      if (mounted) {
        setState(() {
          _error = '暂时拿不到直播流地址';
          _initializing = false;
        });
      }
      return;
    }
    await _tryPlay(_urlIndex.clamp(0, urls.length - 1));
  }

  Future<void> _tryPlay(int idx) async {
    if (_trying) return;
    _trying = true;
    try {
      await _tryPlayInner(idx);
    } finally {
      _trying = false;
    }
  }

  Future<void> _tryPlayInner(int idx) async {
    final epoch = ++_epoch;
    final urls = _effectiveUrls;
    if (!widget.active || !mounted) return;
    if (idx >= urls.length) {
      if (!_didResolve && widget.room.webRid.isNotEmpty) {
        final refreshed = await _refreshRoomUrls();
        if (refreshed && mounted && epoch == _epoch) {
          await _tryPlayInner(0);
          return;
        }
      }
      if (mounted) {
        setState(() {
          _initializing = false;
          _playing = false;
          _error = '直播流加载失败，请点重试';
        });
      }
      return;
    }
    await _disposeCtrl();
    if (!mounted || epoch != _epoch || !widget.active) return;
    setState(() {
      _initializing = true;
      _playing = false;
      _error = null;
      _ended = false;
      _urlIndex = idx;
    });
    final ctrl = VideoPlayerController.networkUrl(
      Uri.parse(urls[idx]),
      httpHeaders: AppFeed.liveMediaHeaders,
    );
    _ctrl = ctrl;
    try {
      await ctrl.initialize().timeout(const Duration(seconds: 15));
      if (!mounted || epoch != _epoch || !identical(_ctrl, ctrl)) {
        await ctrl.dispose().catchError((_) {});
        return;
      }
      await ctrl.setLooping(false);
      await ctrl.setVolume(1.0);
      ctrl.addListener(_onTick);
      await ctrl.play();
      if (!mounted || epoch != _epoch || !identical(_ctrl, ctrl)) return;
      setState(() {
        _initializing = false;
        _playing = true;
        _error = null;
      });
    } catch (_) {
      if (identical(_ctrl, ctrl)) {
        _ctrl = null;
        try {
          ctrl.removeListener(_onTick);
        } catch (_) {}
        await ctrl.dispose().catchError((_) {});
      }
      if (!mounted || epoch != _epoch) return;
      // 自动尝试下一线路
      _trying = false;
      _trying = true;
      await _tryPlayInner(idx + 1);
    }
  }

  void _onTick() {
    final ctrl = _ctrl;
    if (ctrl == null || !mounted) return;
    final v = ctrl.value;
    if (v.isCompleted && !_ended) {
      setState(() => _ended = true);
    }
    if (v.hasError && _playing && !_trying) {
      _tryPlay(_urlIndex + 1);
    }
  }

  Future<void> _retry() async {
    _didResolve = false;
    _resolvedUrls = null;
    _urlIndex = 0;
    await _start();
  }

  @override
  void dispose() {
    _epoch++;
    _disposeCtrl();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final ctrl = _ctrl;
    final cover = room.cover;
    return Stack(
      fit: StackFit.expand,
      children: [
        // 封面 / 渐变占位（首帧出来前一直留着）
        DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF111827), Color(0xFF1F2937), Color(0xFF030712)],
            ),
          ),
          child: cover != null && cover.isNotEmpty
              ? Image.network(
                  cover,
                  fit: BoxFit.cover,
                  headers: AppFeed.mediaHeaders,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                )
              : const SizedBox.shrink(),
        ),
        if (ctrl != null && _playing && ctrl.value.isInitialized)
          ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: ctrl.value.size.width > 0 ? ctrl.value.size.width : 16,
                height: ctrl.value.size.height > 0 ? ctrl.value.size.height : 9,
                child: VideoPlayer(ctrl),
              ),
            ),
          ),
        if (_initializing && !_playing)
          const Center(child: ActivityIndicator(size: 28, color: Colors.white)),
        if (_error != null && !_playing)
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _error!,
                  style: const TextStyle(
                    color: Color(0xE6FFFFFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 12),
                AweGlassPill(
                  onTap: _retry,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    child: Text(
                      '重试',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _GiftBanner extends StatelessWidget {
  const _GiftBanner({required this.message});

  final LiveChatMessage message;

  @override
  Widget build(BuildContext context) {
    final count = message.count;
    return TweenAnimationBuilder<double>(
      key: ValueKey('${message.id}_$count'),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: AweMotion.springCurve(AweMotion.snappy, seconds: 0.42),
      builder: (context, t, child) {
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(-24 * (1 - t), 0),
            child: Transform.scale(
              scale: 0.86 + 0.14 * t,
              alignment: Alignment.centerLeft,
              child: child,
            ),
          ),
        );
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.fromLTRB(8, 6, 14, 6),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xCC7C2D12), Color(0xCCBE185D)],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0x66FFD166), width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message.image != null && message.image!.isNotEmpty)
              Image.network(
                message.image!,
                width: 34,
                height: 34,
                fit: BoxFit.contain,
                headers: AppFeed.mediaHeaders,
                errorBuilder: (_, __, ___) => const Icon(
                  AweGlyphs.heart,
                  size: 22,
                  color: Color(0xFFFFD166),
                ),
              )
            else
              const Icon(AweGlyphs.heart, size: 22, color: Color(0xFFFFD166)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${message.name} ${message.text}${count > 1 ? ' ×$count' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniAvatar extends StatelessWidget {
  const _MiniAvatar({required this.url, required this.size});

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: Color(0xFF374151),
        shape: BoxShape.circle,
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0x66000000), width: 1.5),
      ),
      child: ClipOval(
        child: Image.network(
          url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 2).round().clamp(48, 160),
          headers: AppFeed.mediaHeaders,
          errorBuilder: (_, __, ___) => fallback,
        ),
      ),
    );
  }
}

/// 公屏聊天列表：新的在最下面，往上翻就停住，回到底部继续跟随
class _LiveChatList extends StatefulWidget {
  const _LiveChatList({required this.chat});

  final LiveChatController chat;

  @override
  State<_LiveChatList> createState() => _LiveChatListState();
}

class _LiveChatListState extends State<_LiveChatList> {
  final ScrollController _scroll = ScrollController();
  bool _stickToBottom = true;
  String _lastId = '';
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    EmoticonService.instance.loadIfNeeded().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _followIfNeeded(List<LiveChatMessage> msgs) {
    if (msgs.isEmpty) return;
    final last = msgs.last;
    if (last.id == _lastId && last.count == _lastCount) return;
    _lastId = last.id;
    _lastCount = last.count;
    if (!_stickToBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final msgs = widget.chat.messages;
    _followIfNeeded(msgs);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.hasContentDimensions) {
          _stickToBottom = n.metrics.pixels >= n.metrics.maxScrollExtent - 36;
        }
        return false;
      },
      child: ListView.builder(
        controller: _scroll,
        padding: EdgeInsets.zero,
        physics: const ClampingScrollPhysics(),
        itemCount: msgs.length,
        itemBuilder: (context, i) => Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: _ChatLine(message: msgs[i]),
        ),
      ),
    );
  }
}

class _ChatLine extends StatelessWidget {
  const _ChatLine({required this.message});

  final LiveChatMessage message;

  static const Color _nameColor = Color(0xFF99E3FF);

  @override
  Widget build(BuildContext context) {
    final m = message;
    final nameWidget = m.name.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(right: 5),
            child: Text(
              m.name,
              style: const TextStyle(
                color: _nameColor,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
          );

    final row = <Widget>[];
    for (final b in m.badges) {
      row.add(
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Image.network(
            b.url,
            width: 15 * b.aspect.clamp(0.6, 3.2),
            height: 15,
            fit: BoxFit.contain,
            headers: AppFeed.mediaHeaders,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      );
    }

    Widget body;
    if (m.kind == 'gift') {
      body = Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 5,
        children: [
          Text(
            m.text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.3,
            ),
          ),
          if (m.image != null && m.image!.isNotEmpty)
            Image.network(
              m.image!,
              width: 22,
              height: 22,
              fit: BoxFit.contain,
              headers: AppFeed.mediaHeaders,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          if (m.count > 1)
            Text(
              '×${m.count}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      );
    } else if (m.kind == 'sticker') {
      body = Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 5,
        children: [
          if (m.text.isNotEmpty)
            Text(
              m.text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                height: 1.3,
              ),
            ),
          if (m.image != null && m.image!.isNotEmpty)
            Image.network(
              m.image!,
              width: 40,
              height: 40,
              fit: BoxFit.contain,
              headers: AppFeed.mediaHeaders,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
        ],
      );
    } else if (m.kind == 'chat') {
      body = _EmojiText(text: m.text, size: 13);
    } else {
      body = Text(
        m.text,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.86),
          fontSize: 12,
          height: 1.3,
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0x5C000000),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ...row,
              if (nameWidget != null) nameWidget,
              Flexible(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

/// 文字里把 `[表情代码]` 渲染成表情图（已下载的表情包），否则保留文字。
class _EmojiText extends StatelessWidget {
  const _EmojiText({required this.text, required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: const Color(0xFFFFFFFF),
      fontSize: size,
      height: 1.3,
    );
    final re = RegExp(r'\[[^\[\]\s]{1,8}\]');
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start)));
      }
      final code = m.group(0)!;
      final path = EmoticonService.instance.pathOf(code);
      if (path != null && File(path).existsSync()) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Image.file(
                File(path),
                width: size + 4,
                height: size + 4,
                fit: BoxFit.contain,
              ),
            ),
          ),
        );
      } else {
        spans.add(TextSpan(text: code));
      }
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return Text.rich(TextSpan(style: style, children: spans));
  }
}
