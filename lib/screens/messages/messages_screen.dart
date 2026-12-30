// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app/router.dart';
import '../../core/app_feed.dart';
import '../../core/im_chat_page.dart';
import '../../core/inbox.dart';
import '../../core/native_bridge.dart';
import '../../core/native_im.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

String _two(int v) => v.toString().padLeft(2, '0');

String imTimeLabel(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final hm = '${_two(d.hour)}:${_two(d.minute)}';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  if (day == today) return hm;
  if (day == today.subtract(const Duration(days: 1))) return '昨天 $hm';
  if (d.year == now.year) return '${d.month}月${d.day}日 $hm';
  return '${d.year}年${d.month}月${d.day}日 $hm';
}

String imListTime(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final hm = '${_two(d.hour)}:${_two(d.minute)}';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  if (day == today) return hm;
  if (day == today.subtract(const Duration(days: 1))) return '昨天';
  if (d.year == now.year) return '${d.month}/${d.day}';
  return '${d.year}/${d.month}/${d.day}';
}

/// 消息列表（对应 Awe/Messages/MessagesScreen.swift）：
/// - 会话来自真实抖音私信（DYNativeIM 协议：imapi.douyin.com protobuf）；
/// - 顶部入口 + 置顶/普通会话 + 未读角标；停在这一页每 15 秒轮询一次；
/// - 长按会话：置顶/取消置顶、免打扰、删除会话。
class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  Timer? _timer;
  int _ticks = 0;

  @override
  void initState() {
    super.initState();
    Inbox.instance.addListener(_onInbox);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh(force: true);
    });
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted) return;
      _ticks++;
      _refresh(force: false);
    });
  }

  void _onInbox() {
    if (mounted) setState(() {});
  }

  void _refresh({required bool force}) {
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) return;
    Inbox.instance.refresh(router.bridge, minIntervalSeconds: force ? 0 : 8);
    Inbox.instance.refreshStrangers(
      router.bridge,
      force: force || _ticks % 4 == 0,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    Inbox.instance.removeListener(_onInbox);
    super.dispose();
  }

  void _open(ImConversation c) {
    // 本地先清角标，上报已读在后台做，失败不打扰进入会话
    if (c.unread > 0) {
      c.readBadge = c.badge;
      setState(() {});
      Inbox.instance.markRead(c.id, last: c.last).catchError((_) {});
    }
    RouterScope.of(context, listen: false).open(AppRoute.chat(c));
  }

  void _openStranger(ImStranger s) {
    final inbox = Inbox.instance;
    final u = inbox.userOfStranger(s);
    final c = ImConversation(
      id: s.id,
      shortId: s.shortId,
      type: 1,
      ticket: '',
      name: u?.name ?? '陌生人',
    );
    c.avatar = u?.avatar ?? '';
    c.last = s.last;
    c.badge = s.unread;
    c.peerUid = s.peerUid;
    c.peerSec = s.peerSec;
    inbox.strangers.remove(s);
    inbox.strangerUnread = (inbox.strangerUnread - s.unread).clamp(0, 99999);
    setState(() {});
    RouterScope.of(context, listen: false).open(AppRoute.chat(c));
  }

  Future<void> _delete(ImConversation c) async {
    final router = RouterScope.of(context, listen: false);
    final ok = await showFloatingDialog<bool>(
      context: context,
      child: AlertDialog(
        title: '删除会话',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
        child: Text(
          '从列表里删除和 ${c.displayName} 的会话？',
          style: const TextStyle(fontSize: 14),
        ),
      ),
    );
    if (ok != true) return;
    try {
      await Inbox.instance.deleteConversation(c.id);
      router.showNotice('会话已删除');
    } catch (e) {
      router.showNotice(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _togglePin(ImConversation c) async {
    final router = RouterScope.of(context, listen: false);
    try {
      await Inbox.instance.setSetting(c.id, pin: !c.pinned);
      router.showNotice(c.pinned ? '已置顶' : '已取消置顶');
    } catch (e) {
      router.showNotice(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _toggleMute(ImConversation c) async {
    final router = RouterScope.of(context, listen: false);
    try {
      await Inbox.instance.setSetting(c.id, mute: !c.muted);
      router.showNotice(c.muted ? '已开启免打扰' : '已取消免打扰');
    } catch (e) {
      router.showNotice(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final inbox = Inbox.instance;

    return Surface(
      color: AweColors.page(context),
      child: Stack(
        children: [
          Positioned.fill(
            child: !router.isLoggedIn
                ? _LoggedOut(scheme: scheme, topPad: topPad)
                : _buildList(context, inbox, scheme, topPad),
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
    );
  }

  Widget _buildList(
    BuildContext context,
    Inbox inbox,
    ColorScheme scheme,
    double topPad,
  ) {
    final children = <Widget>[];
    if (inbox.strangers.isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: Row(
            children: [
              Text(
                '陌生人消息',
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (inbox.strangerUnread > 0) ...[
                const SizedBox(width: 6),
                _UnreadBadge(count: inbox.strangerUnread),
              ],
            ],
          ),
        ),
      );
      for (final s in inbox.strangers) {
        final u = inbox.userOfStranger(s);
        final name = (u?.name.isNotEmpty ?? false) ? u!.name : '陌生人';
        children.add(
          _ConversationRow(
            name: name,
            avatar: u?.avatar ?? '',
            preview: s.last?.preview ?? '',
            time: imListTime(s.last?.createdMs ?? 0),
            unread: s.unread,
            onTap: () => _openStranger(s),
          ),
        );
      }
      children.add(const SizedBox(height: 8));
    }

    if (inbox.error != null && inbox.conversations.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 24),
          child: Column(
            children: [
              Text(
                inbox.error!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              AweGlassPill(
                height: 42,
                onTap: inbox.needsLogin
                    ? () => RouterScope.of(
                        context,
                        listen: false,
                      ).open(AppRoute.login)
                    : () => _refresh(force: true),
                child: Text(
                  inbox.needsLogin ? '去登录' : '重试',
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (!inbox.hasLoaded && inbox.loading) {
      children.add(
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 96),
          child: Center(child: ActivityIndicator(size: 24)),
        ),
      );
    } else if (inbox.conversations.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 96),
          child: Center(
            child: Text(
              inbox.loading ? '正在加载私信…' : '暂无私信',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14),
            ),
          ),
        ),
      );
    } else {
      var gapInserted = false;
      var seenUnpinned = false;
      for (final c in inbox.conversations) {
        if (!c.pinned) seenUnpinned = true;
        if (c.pinned &&
            inbox.conversations.any((e) => !e.pinned) &&
            !gapInserted) {
          // 置顶块结束的间隔
          gapInserted = true;
        }
        children.add(
          ContextMenuRegion(
            menuBuilder: (_) => [
              PopupMenuItem(
                label: c.pinned ? '取消置顶' : '置顶会话',
                onPressed: () => _togglePin(c),
              ),
              PopupMenuItem(
                label: c.muted ? '取消免打扰' : '免打扰',
                onPressed: () => _toggleMute(c),
              ),
              PopupMenuItem(
                label: '删除会话',
                danger: true,
                onPressed: () => _delete(c),
              ),
            ],
            child: _ConversationRow(
              name: c.displayName,
              avatar: c.avatar,
              preview: c.last?.preview ?? (c.onlySystem ? '' : ''),
              time: imListTime(c.last?.createdMs ?? 0),
              unread: c.unread,
              pinned: c.pinned,
              muted: c.muted,
              onTap: () => _open(c),
            ),
          ),
        );
        if (c.pinned && seenUnpinned && !gapInserted) {
          gapInserted = true;
          children.add(const SizedBox(height: 8));
        }
      }
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(16, topPad + 70, 16, 28),
      children: children,
    );
  }
}

class _LoggedOut extends StatelessWidget {
  const _LoggedOut({required this.scheme, required this.topPad});

  final ColorScheme scheme;
  final double topPad;

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context, listen: false);
    return Padding(
      padding: EdgeInsets.only(top: topPad + 120),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AweGlyphs.message, size: 40, color: scheme.onSurfaceVariant),
          const SizedBox(height: 14),
          Text(
            '未登录',
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '登录抖音后查看私信和会话',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5),
          ),
          const SizedBox(height: 18),
          AweGlassPill(
            height: 42,
            onTap: () => router.open(AppRoute.login),
            child: const Text(
              '登录',
              style: TextStyle(
                color: Color(0xFFFFFFFF),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AweColors.brand,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          height: 1.1,
        ),
      ),
    );
  }
}

class _ConversationRow extends StatelessWidget {
  const _ConversationRow({
    required this.name,
    required this.avatar,
    required this.preview,
    required this.time,
    required this.unread,
    required this.onTap,
    this.pinned = false,
    this.muted = false,
  });

  final String name;
  final String avatar;
  final String preview;
  final String time;
  final int unread;
  final VoidCallback onTap;
  final bool pinned;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final initial = name.isNotEmpty ? name.characters.first : '抖';
    final fallback = Container(
      width: 48,
      height: 48,
      decoration: const BoxDecoration(
        color: Color(0xFF4F46E5),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final avatarWidget = avatar.isNotEmpty
        ? ClipOval(
            child: SizedBox(
              width: 48,
              height: 48,
              child: Image.network(
                avatar,
                width: 48,
                height: 48,
                fit: BoxFit.cover,
                cacheWidth: 144,
                headers: AppFeed.mediaHeaders,
                errorBuilder: (_, __, ___) => fallback,
              ),
            ),
          )
        : fallback;

    return PressRegion(
      shape: const RoundedRectangleBorder(),
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: scheme.outlineVariant, width: 0.5),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13),
          child: Row(
            children: [
              avatarWidget,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (pinned) ...[
                          Icon(
                            AweGlyphs.arrowUpToLine,
                            size: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (muted) ...[
                          const SizedBox(width: 5),
                          Icon(
                            AweGlyphs.bellSlash,
                            size: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      preview,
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
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    time,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
                  if (unread > 0) ...[
                    const SizedBox(height: 6),
                    _UnreadBadge(count: unread),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 私信会话页（对应 iOS ChatScreen）：真实消息分页/轮询/已读/删除 + 长按菜单；
/// 发送走隐藏的官方私信网页输入框（ImChatPage），只发一次不自动重发。
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, this.conversation, this.title = '私信'});

  final ImConversation? conversation;
  final String title;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  final GlobalKey<State<StatefulWidget>> _listKey = GlobalKey();

  List<ImMessage> _messages = [];

  /// 还没被服务器确认的本地消息（发送中 / 失败 / 未确认）
  final List<ImMessage> _local = [];
  final Map<String, Uint8List> _localImages = {};
  late final ImChatPage _web;
  bool _loading = true;
  bool _loadingOlder = false;
  bool _hasMore = false;
  int _nextCursor = 0;
  String? _error;
  bool _needsLogin = false;
  Timer? _poll;
  bool _atBottom = true;
  bool _deletingLock = false;
  bool _sending = false;
  bool _picking = false;
  String? _sessionUid;
  int _sessionEpoch = 0;

  ImConversation? get _conv => widget.conversation;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uid = RouterScope.of(context).bridge.selfUid ?? '';
    if (_sessionUid == null) {
      _sessionUid = uid;
      return;
    }
    if (_sessionUid == uid) return;

    // 账号退出/切换后，当前会话详情已不属于新账号：立即清除已显示的
    // 旧消息、乐观发送内容和图片缓存，且使页面内正在等待的请求失效。
    _sessionUid = uid;
    _sessionEpoch++;
    _messages.clear();
    _local.clear();
    _localImages.clear();
    _hasMore = false;
    _nextCursor = 0;
    _loading = false;
    _loadingOlder = false;
    _deletingLock = false;
    _sending = false;
    _picking = false;
    _error = uid.isEmpty
        ? '账号已退出，请返回消息列表'
        : '账号已切换，请返回消息列表重新打开会话';
    _needsLogin = uid.isEmpty;
    _web.dispose();
    _focus.unfocus();
  }

  /// 服务器消息 + 本地乐观消息，按时间排序
  List<ImMessage> get _allMessages {
    if (_local.isEmpty) return _messages;
    return [..._messages, ..._local]
      ..sort((a, b) => a.createdMs.compareTo(b.createdMs));
  }

  @override
  void initState() {
    super.initState();
    _web = ImChatPage();
    _focus.addListener(_onFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadInitial();
      final router = RouterScope.of(context, listen: false);
      if (router.isLoggedIn) _web.open();
    });
    _poll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (mounted) _pollLatest();
    });
  }

  void _onFocusChanged() {
    if (!mounted) return;
    final router = RouterScope.of(context, listen: false);
    if (_focus.hasFocus && router.isLoggedIn) {
      // 官方网页提前开着，按发送时不用等加载
      _web.open();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _web.dispose();
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  NativeIm _bindIm() {
    final bridge = RouterScope.of(context, listen: false).bridge;
    final im = NativeIm.instance..bind(bridge);
    final uid = int.tryParse(bridge.selfUid ?? '');
    if (uid != null && uid > 0) im.seedSelf(uid);
    return im;
  }

  Future<void> _loadInitial() async {
    final conv = _conv;
    if (conv == null) {
      setState(() {
        _loading = false;
        _error = '找不到会话';
      });
      return;
    }
    final im = _bindIm();
    final sessionEpoch = _sessionEpoch;
    final accountUid = RouterScope.of(context, listen: false).bridge.selfUid ?? '';
    setState(() {
      _loading = true;
      _error = null;
      _needsLogin = false;
    });
    try {
      final page = await im.messagePage(conv, before: 0, limit: 30);
      if (!mounted ||
          sessionEpoch != _sessionEpoch ||
          accountUid != (RouterScope.of(context, listen: false).bridge.selfUid ?? '')) {
        return;
      }
      final me = im.selfUid;
      final msgs = page.messages.where((m) => m.visible(me)).toList()
        ..sort((a, b) => a.createdMs.compareTo(b.createdMs));
      setState(() {
        _messages = msgs;
        _hasMore = page.hasMore;
        _nextCursor = page.next;
        _loading = false;
      });
      _scrollToBottom(animated: false);
      _markRead();
    } on ImException catch (e) {
      if (!mounted || sessionEpoch != _sessionEpoch) return;
      setState(() {
        _loading = false;
        _error = e.message;
        _needsLogin = e.needsLogin;
      });
    } catch (e) {
      if (!mounted || sessionEpoch != _sessionEpoch) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _loadOlder() async {
    final conv = _conv;
    if (conv == null || _loadingOlder || !_hasMore || _messages.isEmpty) return;
    final im = NativeIm.instance;
    final sessionEpoch = _sessionEpoch;
    final accountUid = RouterScope.of(context, listen: false).bridge.selfUid ?? '';
    final before = _nextCursor > 0 ? _nextCursor : _messages.first.index;
    if (before <= 0) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await im.messagePage(conv, before: before, limit: 30);
      if (!mounted ||
          sessionEpoch != _sessionEpoch ||
          accountUid != (RouterScope.of(context, listen: false).bridge.selfUid ?? '')) {
        return;
      }
      final me = im.selfUid;
      final older = page.messages.where((m) => m.visible(me)).toList()
        ..sort((a, b) => a.createdMs.compareTo(b.createdMs));
      final keys = _messages.map((m) => m.rowKey).toSet();
      final fresh = older.where((m) => !keys.contains(m.rowKey)).toList();
      setState(() {
        _messages = [...fresh, ..._messages];
        _hasMore = page.hasMore;
        _nextCursor = page.next;
      });
    } on ImException catch (e) {
      if (mounted && sessionEpoch == _sessionEpoch) {
        RouterScope.of(context, listen: false).showNotice(e.message);
      }
    } catch (_) {
      // 忽略单次翻页失败
    } finally {
      if (mounted && sessionEpoch == _sessionEpoch) {
        setState(() => _loadingOlder = false);
      }
    }
  }

  Future<void> _pollLatest() async {
    final conv = _conv;
    if (conv == null || _loading || _error != null) return;
    final im = NativeIm.instance;
    final sessionEpoch = _sessionEpoch;
    final accountUid = RouterScope.of(context, listen: false).bridge.selfUid ?? '';
    try {
      final page = await im.messagePage(conv, before: 0, limit: 30);
      if (!mounted ||
          sessionEpoch != _sessionEpoch ||
          accountUid != (RouterScope.of(context, listen: false).bridge.selfUid ?? '')) {
        return;
      }
      final me = im.selfUid;
      final fresh = page.messages
          .where((m) => m.visible(me))
          .where((m) => !_messages.any((e) => e.rowKey == m.rowKey))
          .toList();
      if (fresh.isEmpty) return;
      final merged = [..._messages, ...fresh]
        ..sort((a, b) => a.createdMs.compareTo(b.createdMs));
      setState(() {
        _messages = merged;
        if (page.next > 0 && _nextCursor == 0) _nextCursor = page.next;
        _pruneLocal();
      });
      if (_atBottom) _scrollToBottom(animated: true);
      _markRead();
    } catch (_) {
      // 轮询失败下一轮再试
    }
  }

  void _markRead() {
    final conv = _conv;
    if (conv == null || _messages.isEmpty) return;
    Inbox.instance.markRead(conv.id, last: _messages.last).catchError((_) {});
  }

  void _scrollToBottom({bool animated = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animated) {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 240),
          curve: AweMotion.springCurve(AweMotion.snappy, seconds: 0.24),
        );
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  void _pruneLocal() {
    if (_local.isEmpty) return;
    _local.removeWhere((l) {
      final kind = l.body.kind;
      if (kind == ImBodyKind.image) {
        return _messages.any(
          (m) =>
              m.serverId > 0 &&
              m.sender == l.sender &&
              m.body.kind == ImBodyKind.image &&
              (m.createdMs - l.createdMs).abs() < 120000,
        );
      }
      final t = l.text;
      if (t == null) return false;
      return _messages.any(
        (m) =>
            m.serverId > 0 &&
            m.sender == l.sender &&
            m.text == t &&
            (m.createdMs - l.createdMs).abs() < 120000,
      );
    });
  }

  void _markLocal(ImMessage local, int status) {
    if (!mounted) return;
    setState(() {
      final i = _local.indexWhere((e) => e.clientId == local.clientId);
      if (i >= 0) _local[i].status = status;
    });
  }

  int _myUid(AppRouter router) {
    final uid = int.tryParse(router.bridge.selfUid ?? '') ?? 0;
    return uid > 0 ? uid : NativeIm.instance.selfUid;
  }

  bool _ensureLoggedIn(AppRouter router) {
    if (router.isLoggedIn) return true;
    router.showNotice('请先登录抖音');
    router.open(AppRoute.login);
    return false;
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    final router = RouterScope.of(context, listen: false);
    if (!_ensureLoggedIn(router)) return;
    final conv = _conv;
    if (conv == null) {
      router.showNotice('找不到会话');
      return;
    }
    _input.clear();
    final uid = _myUid(router);
    final local = ImMessage(
      serverId: 0,
      type: 7,
      sender: uid > 0 ? uid : 1,
      createdMs: DateTime.now().millisecondsSinceEpoch,
      content: jsonEncode({'aweType': 700, 'text': text}),
      clientId: 'local-${DateTime.now().microsecondsSinceEpoch}',
      status: -1,
    );
    setState(() {
      _local.add(local);
      _atBottom = true;
    });
    _scrollToBottom();
    unawaited(
      _deliver(
        conv,
        local,
        _web.sendText(text, conversationId: conv.id, peerUid: conv.peerUid),
        router,
      ),
    );
  }

  Future<void> _sendImage() async {
    if (_picking || _sending) return;
    final router = RouterScope.of(context, listen: false);
    if (!_ensureLoggedIn(router)) return;
    final conv = _conv;
    if (conv == null) return;
    final sessionEpoch = _sessionEpoch;
    final accountUid = router.bridge.selfUid ?? '';
    _picking = true;
    try {
      final picked = await NativeBridge.pickImage();
      if (!mounted ||
          sessionEpoch != _sessionEpoch ||
          accountUid != (router.bridge.selfUid ?? '')) {
        return;
      }
      if (picked == null) return;
      final uid = _myUid(router);
      final now = DateTime.now().millisecondsSinceEpoch;
      final clientId = 'local-img-$now';
      final local = ImMessage(
        serverId: 0,
        type: 7,
        sender: uid > 0 ? uid : 1,
        createdMs: now,
        content: jsonEncode({'aweType': 2702}),
        clientId: clientId,
        status: -1,
      );
      _localImages[clientId] = picked.bytes;
      setState(() {
        _local.add(local);
        _atBottom = true;
      });
      _scrollToBottom();
      final png = picked.format == 'png';
      unawaited(
        _deliver(
          conv,
          local,
          _web.sendImage(
            picked.bytes,
            conversationId: conv.id,
            peerUid: conv.peerUid,
            mime: png ? 'image/png' : 'image/jpeg',
            name: 'IMG_$now.${png ? 'png' : 'jpg'}',
          ),
          router,
        ),
      );
    } catch (e) {
      if (mounted &&
          sessionEpoch == _sessionEpoch &&
          accountUid == (router.bridge.selfUid ?? '')) {
        router.showNotice('选择图片失败：$e');
      }
    } finally {
      if (mounted && sessionEpoch == _sessionEpoch) _picking = false;
    }
  }

  /// 发送结果处理：确定失败标红可重发；提交/未确认则轮询服务器消息确认，绝不自动重发
  Future<void> _deliver(
    ImConversation conv,
    ImMessage local,
    Future<ImSendOutcome> send,
    AppRouter router,
  ) async {
    final sessionEpoch = _sessionEpoch;
    final accountUid = router.bridge.selfUid ?? '';
    _sending = true;
    try {
      ImSendOutcome outcome;
      try {
        outcome = await send;
      } catch (e) {
        outcome = ImSendOutcome.notSent('$e');
      }
      if (!mounted ||
          sessionEpoch != _sessionEpoch ||
          accountUid != (router.bridge.selfUid ?? '')) {
        return;
      }
      if (outcome.result == ImSendResult.notSent) {
        _markLocal(local, -2);
        router.showNotice('发送失败：${outcome.reason ?? '未知原因'}');
        return;
      }
      var confirmed = false;
      for (var i = 0; i < 5 && mounted; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (!mounted ||
            sessionEpoch != _sessionEpoch ||
            accountUid != (router.bridge.selfUid ?? '')) {
          return;
        }
        try {
          final page = await NativeIm.instance.messagePage(
            conv,
            before: 0,
            limit: 30,
          );
          if (!mounted ||
              sessionEpoch != _sessionEpoch ||
              accountUid != (router.bridge.selfUid ?? '')) {
            return;
          }
          final me = NativeIm.instance.selfUid;
          final fresh = page.messages.where((m) => m.visible(me)).toList()
            ..sort((a, b) => a.createdMs.compareTo(b.createdMs));
          final keys = _messages.map((m) => m.rowKey).toSet();
          final added = fresh.where((m) => !keys.contains(m.rowKey)).toList();
          setState(() {
            if (added.isNotEmpty) {
              _messages = [..._messages, ...added]
                ..sort((a, b) => a.createdMs.compareTo(b.createdMs));
            }
            _pruneLocal();
          });
          if (!_local.contains(local)) {
            confirmed = true;
            break;
          }
        } catch (_) {
          // 下一轮再确认
        }
      }
      if (!mounted) return;
      if (!confirmed && _local.contains(local)) {
        _markLocal(local, -3);
        router.showNotice('已提交，但聊天记录里还没确认，请稍后查看，勿重复发送');
      }
      if (_atBottom) _scrollToBottom();
      unawaited(Inbox.instance.refresh(router.bridge));
    } finally {
      if (mounted && sessionEpoch == _sessionEpoch) _sending = false;
    }
  }

  void _retryLocal(ImMessage m) {
    if (_sending || m.status != -2) return;
    final conv = _conv;
    if (conv == null) return;
    final router = RouterScope.of(context, listen: false);
    if (!_ensureLoggedIn(router)) return;
    setState(() => m.status = -1);
    if (m.body.kind == ImBodyKind.image) {
      final bytes = _localImages[m.clientId];
      if (bytes == null) {
        setState(() => _local.remove(m));
        router.showNotice('图片已丢失，请重新选择');
        return;
      }
      unawaited(
        _deliver(
          conv,
          m,
          _web.sendImage(bytes, conversationId: conv.id, peerUid: conv.peerUid),
          router,
        ),
      );
      return;
    }
    final text = m.text ?? '';
    unawaited(
      _deliver(
        conv,
        m,
        _web.sendText(text, conversationId: conv.id, peerUid: conv.peerUid),
        router,
      ),
    );
  }

  void _deleteLocal(ImMessage m) {
    setState(() {
      _local.removeWhere((e) => e.clientId == m.clientId);
      _localImages.remove(m.clientId);
    });
  }

  Future<void> _deleteMessage(ImMessage m) async {
    if (_deletingLock) return;
    final conv = _conv;
    if (conv == null) return;
    final router = RouterScope.of(context, listen: false);
    if (m.serverId <= 0) {
      router.showNotice('这条消息尚未同步，无法删除');
      return;
    }
    final sessionEpoch = _sessionEpoch;
    final accountUid = router.bridge.selfUid ?? '';
    _deletingLock = true;
    try {
      await NativeIm.instance.deleteMessage(conv.id, m.serverId);
      if (!mounted ||
          sessionEpoch != _sessionEpoch ||
          accountUid != (router.bridge.selfUid ?? '')) {
        return;
      }
      setState(() => _messages.removeWhere((e) => e.rowKey == m.rowKey));
    } catch (e) {
      if (mounted &&
          sessionEpoch == _sessionEpoch &&
          accountUid == (router.bridge.selfUid ?? '')) {
        router.showNotice(e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted && sessionEpoch == _sessionEpoch) {
        _deletingLock = false;
      }
    }
  }

  void _copyMessage(ImMessage m) {
    final b = m.body;
    if (b.kind != ImBodyKind.text && b.kind != ImBodyKind.system) return;
    Clipboard.setData(ClipboardData(text: b.text));
    RouterScope.of(context, listen: false).showNotice('已复制');
  }

  List<PopupMenuItem> _menuItems(ImMessage m) {
    final b = m.body;
    if (m.serverId <= 0) {
      return [
        if (m.status == -2)
          PopupMenuItem(label: '重新发送', onPressed: () => _retryLocal(m)),
        if (b.kind == ImBodyKind.text && b.text.isNotEmpty)
          PopupMenuItem(label: '拷贝', onPressed: () => _copyMessage(m)),
        PopupMenuItem(
          label: '删除',
          danger: true,
          onPressed: () => _deleteLocal(m),
        ),
      ];
    }
    return [
      if (b.kind == ImBodyKind.text || b.kind == ImBodyKind.system)
        PopupMenuItem(label: '拷贝', onPressed: () => _copyMessage(m)),
      PopupMenuItem(
        label: '删除',
        danger: true,
        onPressed: () => _deleteMessage(m),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    final conv = _conv;

    return Theme(
      data: AweTheme.dark(),
      child: Surface(
        color: AweColors.pageDark,
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.only(bottom: kb),
                child: Column(
                  children: [
                    SizedBox(height: topPad + 64),
                    Expanded(child: _buildBody(context, conv)),
                    Padding(
                      padding: EdgeInsets.fromLTRB(12, 8, 12, bottomPad + 12),
                      child: LiquidGlassGroup(
                        child: Row(
                          children: [
                            Expanded(
                              child: AweGlassPill(
                                height: 44,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                style: AweGlassStyle.regular(scheme),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Stack(
                                    alignment: Alignment.centerLeft,
                                    children: [
                                      if (_input.text.isEmpty)
                                        Text(
                                          '发消息',
                                          style: TextStyle(
                                            color: Colors.white.withValues(
                                              alpha: 0.5,
                                            ),
                                            fontSize: 14.5,
                                          ),
                                        ),
                                      EditableText(
                                        controller: _input,
                                        focusNode: _focus,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14.5,
                                        ),
                                        cursorColor: AweColors.brand,
                                        backgroundCursorColor: const Color(
                                          0x66FFFFFF,
                                        ),
                                        onSubmitted: (_) => _send(),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            AweGlassPill(
                              height: 44,
                              padding: EdgeInsets.zero,
                              style: AweGlassStyle.regular(scheme),
                              onTap: _picking ? null : _sendImage,
                              child: SizedBox(
                                width: 46,
                                height: 44,
                                child: Center(
                                  child: _picking
                                      ? const ActivityIndicator(size: 16)
                                      : const Icon(
                                          AweGlyphs.photo,
                                          size: 19,
                                          color: Colors.white,
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            AweGlassPill(
                              height: 44,
                              padding: EdgeInsets.zero,
                              style: AweGlassStyle.regular(scheme),
                              onTap: _send,
                              child: const SizedBox(
                                width: 54,
                                height: 44,
                                child: Center(
                                  child: Icon(
                                    AweGlyphs.forward,
                                    size: 20,
                                    color: Colors.white,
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
            // 隐藏的官方私信网页：发消息借官方输入框的手，避免接口直发被判异常
            Positioned(
              left: -200,
              top: -200,
              width: 1,
              height: 1,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: Opacity(
                    opacity: 0,
                    child: WebViewWidget(controller: _web.webController),
                  ),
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
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: BarItemPresence.title(
                        child: Text(
                          conv?.displayName.isNotEmpty == true
                              ? conv!.displayName
                              : widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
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
    );
  }

  Widget _buildBody(BuildContext context, ImConversation? conv) {
    if (_loading) {
      return const Center(child: ActivityIndicator(size: 24));
    }
    if (_error != null) {
      final router = RouterScope.of(context, listen: false);
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xCCFFFFFF),
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              AweGlassPill(
                height: 42,
                onTap: _needsLogin
                    ? () => router.open(AppRoute.login)
                    : _loadInitial,
                child: Text(
                  _needsLogin ? '登录' : '重试',
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final list = _allMessages;
    if (list.isEmpty) {
      return Center(
        child: Text(
          '还没有消息',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.55),
            fontSize: 13.5,
          ),
        ),
      );
    }
    final im = NativeIm.instance;
    final me = im.selfUid;
    final peer = conv?.peerUid ?? 0;
    bool isMine(ImMessage m) {
      if (m.sender == 0) return false;
      if (me > 0) return m.sender == me;
      if (peer > 0) return m.sender != peer;
      return false;
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.hasContentDimensions) {
          _atBottom = n.metrics.pixels >= n.metrics.maxScrollExtent - 48;
        }
        if (n is ScrollUpdateNotification &&
            n.metrics.pixels < 80 &&
            _hasMore &&
            !_loadingOlder) {
          _loadOlder();
        }
        return false;
      },
      child: ListView.builder(
        key: _listKey,
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        itemCount: list.length + (_hasMore ? 1 : 0),
        itemBuilder: (context, i) {
          if (_hasMore && i == 0) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Center(
                child: _loadingOlder
                    ? const ActivityIndicator(size: 16)
                    : PressRegion(
                        onTap: _loadOlder,
                        child: const Text(
                          '加载更早的消息',
                          style: TextStyle(
                            color: Color(0x99FFFFFF),
                            fontSize: 12,
                          ),
                        ),
                      ),
              ),
            );
          }
          final idx = i - (_hasMore ? 1 : 0);
          final m = list[idx];
          final prev = idx > 0 ? list[idx - 1] : null;
          final breaks =
              prev == null || m.createdMs - prev.createdMs > 300 * 1000;
          final mine = isMine(m);
          final body = m.body;

          Widget row;
          if (body.kind == ImBodyKind.system) {
            row = Padding(
              padding: EdgeInsets.only(
                top: breaks && prev != null ? 14 : 4,
                bottom: 4,
              ),
              child: Center(
                child: Text(
                  body.text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 12,
                  ),
                ),
              ),
            );
          } else {
            Widget bubble = _ChatBubble(
              message: m,
              mine: mine,
              avatar: conv?.avatar ?? '',
              name: mine ? '' : (conv?.displayName ?? ''),
              localImage: _localImages[m.clientId],
            );
            if (m.serverId <= 0) {
              bubble = Column(
                crossAxisAlignment: mine
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  bubble,
                  Padding(
                    padding: const EdgeInsets.only(top: 3, left: 4, right: 4),
                    child: Text(
                      m.status == -2
                          ? '发送失败，长按可重新发送'
                          : m.status == -3
                          ? '未确认是否送达'
                          : '发送中…',
                      style: TextStyle(
                        color: m.status == -2
                            ? const Color(0xFFFF6B6B)
                            : Colors.white.withValues(alpha: 0.45),
                        fontSize: 10.5,
                      ),
                    ),
                  ),
                ],
              );
            }
            row = Padding(
              padding: EdgeInsets.only(top: breaks && prev != null ? 12 : 5),
              child: ContextMenuRegion(
                menuBuilder: (_) => _menuItems(m),
                child: bubble,
              ),
            );
          }
          if (breaks) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 6),
                  child: Center(
                    child: Text(
                      imTimeLabel(m.createdMs),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.42),
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ),
                row,
              ],
            );
          }
          return row;
        },
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({
    required this.message,
    required this.mine,
    required this.avatar,
    required this.name,
    this.localImage,
  });

  final ImMessage message;
  final bool mine;
  final String avatar;
  final String name;
  final Uint8List? localImage;

  @override
  Widget build(BuildContext context) {
    final body = message.body;
    final maxW = MediaQuery.sizeOf(context).width * 0.72;
    Widget content;
    switch (body.kind) {
      case ImBodyKind.text:
        content = Container(
          constraints: BoxConstraints(maxWidth: maxW),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: mine ? AweColors.brand : const Color(0xFF252833),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            body.text,
            style: const TextStyle(
              color: Color(0xFFFFFFFF),
              fontSize: 14.5,
              height: 1.35,
            ),
          ),
        );
      case ImBodyKind.sticker:
        final url = body.url;
        content = (url == null || url.isEmpty)
            ? _plain('暂不支持显示这条消息', mine, maxW)
            : ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.network(
                  url,
                  width: 110,
                  height: 110,
                  fit: BoxFit.contain,
                  headers: AppFeed.mediaHeaders,
                  errorBuilder: (_, __, ___) =>
                      _plain('暂不支持显示这条消息', mine, maxW),
                ),
              );
      case ImBodyKind.video:
        content = Container(
          width: 200,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: const Color(0xFF252833),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (body.url != null && body.url!.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    body.url!,
                    width: 64,
                    height: 84,
                    fit: BoxFit.cover,
                    headers: AppFeed.mediaHeaders,
                    errorBuilder: (_, __, ___) => const SizedBox(
                      width: 64,
                      height: 84,
                      child: ColoredBox(color: Color(0xFF111827)),
                    ),
                  ),
                )
              else
                const Icon(AweGlyphs.play, size: 24, color: Color(0x99FFFFFF)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      body.title.isEmpty ? '视频' : body.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        height: 1.3,
                      ),
                    ),
                    if (body.author.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        body.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      case ImBodyKind.image:
        final bytes = localImage;
        content = bytes == null
            ? _plain('暂不支持直接显示图片消息', mine, maxW)
            : ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(
                  bytes,
                  width: 160,
                  height: 200,
                  fit: BoxFit.cover,
                ),
              );
      case ImBodyKind.system:
      case ImBodyKind.unsupported:
        content = _plain('暂不支持显示这条消息', mine, maxW);
    }

    return Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!mine) ...[
          _ChatAvatar(url: avatar, name: name, size: 36),
          const SizedBox(width: 8),
        ],
        Flexible(child: content),
        if (mine) const SizedBox(width: 4),
      ],
    );
  }

  Widget _plain(String text, bool mine, double maxW) {
    return Container(
      constraints: BoxConstraints(maxWidth: maxW),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
      decoration: BoxDecoration(
        color: mine ? AweColors.brand : const Color(0xFF252833),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.7),
          fontSize: 13.5,
        ),
      ),
    );
  }
}

class _ChatAvatar extends StatelessWidget {
  const _ChatAvatar({
    required this.url,
    required this.name,
    required this.size,
  });

  final String url;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initial = name.isNotEmpty ? name.characters.first : '抖';
    final fallback = Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: Color(0xFF4F46E5),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.42,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    if (url.isEmpty) return fallback;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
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
