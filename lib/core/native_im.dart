// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'douyin_bridge.dart';
import 'app_feed.dart';

/// 抖音原生私信客户端（对应 AweCore/Message/DYNativeIM.swift）：
/// 直连 imapi.douyin.com（protobuf over HTTPS，只用 WebView 里已登录的 cookie 鉴权）。
/// 覆盖：会话列表同步、聊天记录分页、已读上报、置顶/免打扰、删除会话/消息、陌生人会话。
/// 发送私信不在原生接口里做（抖音只认官方网页输入框发出的消息，直接发会被判异常）。

class ImException implements Exception {
  ImException(this.message, {this.needsLogin = false});
  final String message;
  final bool needsLogin;
  @override
  String toString() => message;
}

// MARK: - 无 schema protobuf 编解码

class _Pb {
  static List<int> varint(int v) {
    var n = v;
    final out = <int>[];
    do {
      var b = n & 0x7f;
      n = n >>> 7;
      if (n != 0) b |= 0x80;
      out.add(b);
    } while (n != 0);
    return out;
  }

  static List<int> fieldInt(int n, int v) => [...varint(n << 3), ...varint(v)];

  static List<int> fieldBytes(int n, List<int> d) => [
    ...varint((n << 3) | 2),
    ...varint(d.length),
    ...d,
  ];

  static List<int> fieldStr(int n, String s) => fieldBytes(n, utf8.encode(s));

  static List<int> cat(List<List<int>> parts) {
    final b = BytesBuilder(copy: false);
    for (final p in parts) {
      b.add(p);
    }
    return b.toBytes();
  }

  static Map<int, List<Object>>? decode(Uint8List d) {
    final out = <int, List<Object>>{};
    var i = 0;

    int? readVarint() {
      var shift = 0;
      var v = 0;
      while (i < d.length && shift <= 63) {
        final x = d[i++];
        v |= (x & 0x7f) << shift;
        if (x & 0x80 == 0) return v;
        shift += 7;
      }
      return null;
    }

    parse:
    while (i < d.length) {
      final key = readVarint();
      if (key == null) break;
      final n = key >> 3;
      final wire = key & 7;
      if (n <= 0) break;
      switch (wire) {
        case 0:
          final v = readVarint();
          if (v == null) break parse;
          (out[n] ??= []).add(v);
        case 1:
          if (i + 8 > d.length) break parse;
          (out[n] ??= []).add(Uint8List.sublistView(d, i, i + 8));
          i += 8;
        case 2:
          final len = readVarint();
          if (len == null || i + len > d.length) break parse;
          (out[n] ??= []).add(Uint8List.sublistView(d, i, i + len));
          i += len;
        case 5:
          if (i + 4 > d.length) break parse;
          (out[n] ??= []).add(Uint8List.sublistView(d, i, i + 4));
          i += 4;
        default:
          break parse;
      }
    }
    return out.isEmpty && d.isNotEmpty ? null : out;
  }
}

extension _PbFields on Map<int, List<Object>> {
  int? intAt(int n) {
    final l = this[n];
    if (l == null || l.isEmpty) return null;
    final v = l.first;
    return v is int ? v : null;
  }

  Uint8List? dataAt(int n) {
    final l = this[n];
    if (l == null || l.isEmpty) return null;
    final v = l.first;
    return v is Uint8List ? v : null;
  }

  String? stringAt(int n) {
    final d = dataAt(n);
    if (d == null) return null;
    return utf8.decode(d, allowMalformed: true);
  }

  Map<int, List<Object>>? sub(int n) {
    final d = dataAt(n);
    return d == null ? null : _Pb.decode(d);
  }
}

// MARK: - 数据模型

class ImUser {
  const ImUser({
    required this.uid,
    required this.sec,
    required this.name,
    required this.avatar,
    this.follow,
    this.follower,
  });
  final String uid;
  final String sec;
  final String name;
  final String avatar;
  final int? follow;
  final int? follower;
}

class ImMessage {
  ImMessage({
    required this.serverId,
    required this.type,
    required this.sender,
    required this.createdMs,
    required this.content,
    this.secSender = '',
    this.index = 0,
    this.indexV2 = 0,
    this.status = 0,
    this.clientId = '',
    this.ext = const {},
  });

  final int serverId;
  final int type;
  final int sender;
  final int createdMs;
  final String content; // JSON 原文
  final String secSender;
  int index;
  int indexV2;
  int status;
  String clientId;
  Map<String, String> ext;

  bool get isSystem =>
      type == 1 || type == 1006 || ext['a:is_server'] == 'true';

  /// 同官方 Message.visible：服务端禁用/特殊消息不显示；s:visible / s:invisible 按自己 uid 判断
  bool visible(int me) {
    if (status == 1 || type >= 50000) return false;
    if (me <= 0) return true;
    final mine = '$me';
    final v = ext['s:visible'];
    if (v != null && v.isNotEmpty) {
      return v.split(',').any((e) => e.trim() == mine);
    }
    final inv = ext['s:invisible'];
    if (inv != null && inv.isNotEmpty) {
      return !inv.split(',').any((e) => e.trim() == mine);
    }
    return true;
  }

  String get id => serverId > 0 ? '$serverId' : clientId;

  String get rowKey => clientId.isEmpty ? id : 'c:$clientId';

  Map<String, dynamic> get json {
    try {
      final o = jsonDecode(content);
      return o is Map<String, dynamic> ? o : const {};
    } catch (_) {
      return const {};
    }
  }

  String? get text {
    final t = json['text'];
    return t is String ? t : null;
  }

  ImBody get body {
    final o = json;
    final awe = (o['aweType'] as num?)?.toInt() ?? 0;
    String? firstUrl(String key) {
      final d = o[key];
      if (d is Map) {
        final l = d['url_list'];
        if (l is List && l.isNotEmpty) return l.first?.toString();
      }
      return null;
    }

    int iv(String key) => (o[key] as num?)?.toInt() ?? 0;
    if (isSystem) {
      var t = (o['text'] ?? o['tips'] ?? o['hint_content'] ?? '').toString();
      t = t.replaceAll(RegExp(r'\s*\{\{\d+\}\}'), '');
      return ImBody(kind: ImBodyKind.system, text: t.isEmpty ? '[系统消息]' : t);
    }
    if ((type == 7 || awe == 700 || awe == 0) && o['text'] is String) {
      return ImBody(kind: ImBodyKind.text, text: o['text'] as String);
    }
    if (awe >= 500 && awe <= 599) {
      return ImBody(
        kind: ImBodyKind.sticker,
        text: '',
        url: firstUrl('url'),
        width: iv('width'),
        height: iv('height'),
      );
    }
    if (awe == 800 || awe == 801 || awe == 802 || awe == 803) {
      final id = (o['itemId'] ?? '').toString();
      return ImBody(
        kind: ImBodyKind.video,
        text: '',
        itemId: id,
        url: firstUrl('cover_url') ?? firstUrl('content_thumb'),
        title: (o['content_title'] ?? '').toString(),
        author: (o['content_name'] ?? '').toString(),
        width: iv('cover_width'),
        height: iv('cover_height'),
      );
    }
    if (awe == 11054 || awe == 11055) {
      final cover = o['cover_url'];
      String? url;
      if (cover is Map && cover['url_list'] is List) {
        final l = cover['url_list'] as List;
        if (l.isNotEmpty) url = l.first?.toString();
      }
      return ImBody(
        kind: ImBodyKind.video,
        text: '',
        itemId: (o['item_id'] ?? '').toString(),
        url: url,
        title: (o['description'] ?? '').toString(),
        width: cover is Map ? (cover['width'] as num?)?.toInt() ?? 0 : 0,
        height: cover is Map ? (cover['height'] as num?)?.toInt() ?? 0 : 0,
      );
    }
    if (awe == 2702 || awe == 2701 || awe == 2703 || awe == 2704) {
      return const ImBody(kind: ImBodyKind.image, text: '');
    }
    if (awe == 10500) {
      final comment = (o['comment'] ?? '').toString();
      return ImBody(
        kind: ImBodyKind.video,
        text: '',
        itemId: (o['itemId'] ?? '').toString(),
        url: firstUrl('cover_url') ?? firstUrl('content_thumb'),
        title: comment.isEmpty
            ? (o['aweme_title'] ?? '').toString()
            : '评论：$comment',
        author: (o['comment_user_name'] ?? '').toString(),
        width: 9,
        height: 16,
      );
    }
    if (awe == 100140) {
      final res = o['locale_resources'];
      final first = res is List && res.isNotEmpty ? res.first : null;
      final tpl = first is Map ? (first['text'] ?? '').toString() : '';
      if (tpl.isEmpty) {
        return const ImBody(kind: ImBodyKind.system, text: '[群通知]');
      }
      String names(String key) {
        final l = o[key];
        if (l is! List) return '';
        return l
            .whereType<Map>()
            .map((e) => (e['nickname'] ?? '').toString())
            .where((e) => e.isNotEmpty)
            .join('、');
      }

      return ImBody(
        kind: ImBodyKind.system,
        text: tpl
            .replaceAll('{0}', names('active_users'))
            .replaceAll('{1}', names('passive_users')),
      );
    }
    if (type == 15) {
      final hello = o['hello_text'];
      if (hello is String) {
        return ImBody(kind: ImBodyKind.system, text: '[打招呼] $hello');
      }
      final hint = o['hint_text'];
      if (hint is String && hint.isNotEmpty) {
        return ImBody(kind: ImBodyKind.system, text: hint);
      }
    }
    final itemId = (o['itemId'] ?? '').toString();
    if (itemId.isNotEmpty &&
        (o['content_title'] != null || o['cover_url'] != null)) {
      return ImBody(
        kind: ImBodyKind.video,
        text: '',
        itemId: itemId,
        url: firstUrl('cover_url') ?? firstUrl('content_thumb'),
        title: (o['content_title'] ?? '').toString(),
        author: (o['content_name'] ?? '').toString(),
        width: iv('cover_width'),
        height: iv('cover_height'),
      );
    }
    if (o['room_id'] != null) {
      final owner = (o['room_owner_name'] ?? '').toString();
      final title = (o['push_detail'] ?? '').toString();
      final s = [owner, title].where((e) => e.isNotEmpty).join('：');
      return ImBody(kind: ImBodyKind.system, text: '[直播] $s');
    }
    final desc = (o['description'] ?? o['push_detail'] ?? '').toString();
    if (desc.isNotEmpty) {
      return ImBody(kind: ImBodyKind.system, text: desc);
    }
    final t = (o['text'] ?? '').toString();
    if (t.isNotEmpty) return ImBody(kind: ImBodyKind.text, text: t);
    final tip = (o['tips'] ?? o['hint_content'] ?? '').toString();
    if (tip.isNotEmpty) return ImBody(kind: ImBodyKind.system, text: tip);
    return ImBody(kind: ImBodyKind.unsupported, text: '', awe: awe);
  }

  /// 会话列表里的一行预览
  String get preview {
    final b = body;
    switch (b.kind) {
      case ImBodyKind.text:
        return b.text;
      case ImBodyKind.sticker:
        return '[表情]';
      case ImBodyKind.image:
        return '[图片]';
      case ImBodyKind.video:
        return b.title.isEmpty ? '[视频]' : '[视频] ${b.title}';
      case ImBodyKind.system:
        return b.text;
      case ImBodyKind.unsupported:
        return '[消息]';
    }
  }
}

enum ImBodyKind { text, sticker, image, video, system, unsupported }

class ImBody {
  const ImBody({
    required this.kind,
    required this.text,
    this.url,
    this.itemId = '',
    this.title = '',
    this.author = '',
    this.width = 0,
    this.height = 0,
    this.awe = 0,
  });

  final ImBodyKind kind;
  final String text;
  final String? url;
  final String itemId;
  final String title;
  final String author;
  final int width;
  final int height;
  final int awe;
}

class ImConversation {
  ImConversation({
    required this.id,
    required this.shortId,
    required this.type,
    required this.ticket,
    required this.name,
  });

  final String id;
  final int shortId;
  final int type;
  final String ticket;
  String name;
  String avatar = '';
  int badge = 0;
  int readBadge = 0;
  bool pinned = false;
  bool muted = false;
  int peerUid = 0;
  String peerSec = '';
  ImMessage? last;
  List<({int uid, String sec})> participants = const [];
  int mode = 0;
  Map<String, String> coreExt = const {};
  Map<String, String> settingExt = const {};
  bool onlySystem = true;

  /// 官方私信页主列表过滤：折叠箱 / 非本 App 可见 / 陌生人待回复且只有系统提示
  bool get hiddenInMainList {
    if (settingExt['a:s_is_folded'] == '1') return true;
    final apps = coreExt['a:visible_app_id'];
    if (apps != null && apps.isNotEmpty) {
      final list = apps.split(',').map((e) => e.trim());
      if (!list.contains('6383')) return true;
    }
    if (type == 1 && mode != 0 && onlySystem) return true;
    return false;
  }

  int get unread {
    final n = badge - readBadge;
    return n < 0 ? 0 : n;
  }

  String get displayName => name.isEmpty ? '抖音用户' : name;
}

class ImStranger {
  ImStranger({
    required this.id,
    required this.shortId,
    required this.unread,
    this.last,
    this.peerUid = 0,
    this.peerSec = '',
  });
  final String id;
  final int shortId;
  final int unread;
  final ImMessage? last;
  int peerUid;
  String peerSec;
}

// MARK: - 客户端

class NativeIm {
  NativeIm._();
  static final NativeIm instance = NativeIm._();

  static const String _host = 'https://imapi.douyin.com';

  static const Map<int, String> _paths = {
    301: '/v1/message/get_by_conversation',
    610: '/v2/conversation/get_info_list',
    2043: '/v1/message/get_message_by_init',
    603: '/v1/conversation/delete',
    701: '/v1/message/delete',
    921: '/v1/conversation/set_setting_info',
    2002: '/v3/conversation/mark_read',
    1001: '/v1/stranger/get_conversation_list',
  };

  static int _bodyField(int cmd) {
    if (cmd == 2002) return 604;
    if (cmd == 1001) return 1000;
    return cmd;
  }

  int _seq = 10000 + DateTime.now().millisecondsSinceEpoch ~/ 1000 % 50000;
  int selfUid = 0;
  final Map<String, ImConversation> conversations = {};
  final Map<String, ImUser> _userCache = {};
  DouyinBridge? _bridge;
  int _sessionEpoch = 0;
  final Set<HttpClient> _activeClients = {};

  void bind(DouyinBridge bridge) {
    _bridge = bridge;
  }

  /// 换账号时清掉上一个账号的会话/用户缓存
  void reset() {
    _sessionEpoch++;
    selfUid = 0;
    _bridge = null;
    conversations.clear();
    _userCache.clear();
    // 真正中止旧账号仍在途的网络请求，而不是只在响应回来后丢弃结果。
    for (final client in _activeClients.toList()) {
      client.close(force: true);
    }
    _activeClients.clear();
  }

  void seedSelf(int uid) {
    if (selfUid == 0 && uid > 0) selfUid = uid;
  }

  void _ensureSession(int epoch) {
    if (epoch != _sessionEpoch) {
      throw ImException('账号已切换，请重新加载消息');
    }
  }

  // ---- 底层收发 ----

  List<int> _envelope(int cmd, List<int> payload) {
    _seq++;
    final ua = AppFeed.userAgent;
    final b = BytesBuilder(copy: false);
    b.add(_Pb.fieldInt(1, cmd));
    b.add(_Pb.fieldInt(2, _seq));
    b.add(_Pb.fieldStr(3, '0.1.8'));
    b.add(_Pb.fieldStr(4, ''));
    b.add(_Pb.fieldInt(5, 3));
    b.add(_Pb.fieldInt(6, 0));
    b.add(_Pb.fieldStr(7, '0d50935:feat/pc-im-group'));
    b.add(_Pb.fieldBytes(8, _Pb.fieldBytes(_bodyField(cmd), payload)));
    b.add(_Pb.fieldStr(9, '0'));
    b.add(_Pb.fieldStr(11, 'douyin_pc'));
    b.add(_Pb.fieldStr(14, '360000'));
    final meta = <(String, String)>[
      ('session_aid', '6383'),
      ('session_did', '0'),
      ('app_name', 'douyin_pc'),
      ('priority_region', 'cn'),
      ('user_agent', ua),
      ('cookie_enabled', 'true'),
      ('browser_language', 'zh-CN'),
      ('browser_platform', 'MacIntel'),
      ('browser_name', 'Mozilla'),
      ('browser_version', ua.startsWith('Mozilla/') ? ua.substring(8) : ua),
      ('browser_online', 'true'),
      ('screen_width', '390'),
      ('screen_height', '844'),
      ('referer', ''),
      ('timezone_name', 'Asia/Shanghai'),
      ('deviceId', '0'),
      ('is-retry', '0'),
    ];
    for (final e in meta) {
      b.add(
        _Pb.fieldBytes(
          15,
          _Pb.cat([_Pb.fieldStr(1, e.$1), _Pb.fieldStr(2, e.$2)]),
        ),
      );
    }
    b.add(_Pb.fieldInt(18, 1));
    b.add(_Pb.fieldStr(21, 'douyin_web'));
    b.add(_Pb.fieldStr(22, 'web_sdk'));
    return b.toBytes();
  }

  Future<Map<int, List<Object>>> _call(int cmd, List<int> payload) async {
    final sessionEpoch = _sessionEpoch;
    final bridge = _bridge;
    if (bridge == null) {
      throw ImException('私信通道未初始化', needsLogin: true);
    }
    final cookie = await bridge.cookieHeader();
    if (sessionEpoch != _sessionEpoch) {
      throw ImException('账号已切换，请重新加载消息');
    }
    if (cookie.isEmpty || !cookie.contains('sessionid=')) {
      throw ImException('未登录抖音', needsLogin: true);
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 10);
    _activeClients.add(client);
    try {
      final req = await client.postUrl(Uri.parse('$_host${_paths[cmd]}'));
      if (sessionEpoch != _sessionEpoch) {
        throw ImException('账号已切换，请重新加载消息');
      }
      req.headers.set('Accept', 'application/x-protobuf');
      req.headers.set('Content-Type', 'application/x-protobuf');
      req.headers.set('Origin', 'https://www.douyin.com');
      req.headers.set('Referer', 'https://www.douyin.com/');
      req.headers.set('User-Agent', AppFeed.userAgent);
      req.headers.set('Cookie', cookie);
      req.add(_envelope(cmd, payload));
      if (sessionEpoch != _sessionEpoch) {
        throw ImException('账号已切换，请重新加载消息');
      }
      final resp = await req.close().timeout(const Duration(seconds: 15));
      final bytes = await resp
          .fold<BytesBuilder>(
            BytesBuilder(copy: false),
            (b, chunk) => b..add(chunk),
          )
          .then((b) => b.toBytes());
      final http = resp.statusCode;
      if (bytes.isNotEmpty && bytes.length <= 128) {
        try {
          final o = jsonDecode(utf8.decode(bytes));
          if (o is Map && (o['decision']?.toString().toUpperCase() == 'KICK')) {
            // 旧账号请求可能在切号后才返回；只有仍属于当前会话的 KICK
            // 才能重置 NativeIm，防止迟到响应清空新账号刚建立的连接与缓存。
            _ensureSession(sessionEpoch);
            reset();
            throw ImException('登录已失效，请重新登录', needsLogin: true);
          }
        } catch (e) {
          if (e is ImException) rethrow;
        }
      }
      if (http != 200) {
        throw ImException('消息加载失败（HTTP $http）');
      }
      if (sessionEpoch != _sessionEpoch) {
        throw ImException('账号已切换，请重新加载消息');
      }
      final top = _Pb.decode(bytes);
      if (top == null) throw ImException('消息加载失败（响应无法解析）');
      final status = top.intAt(3) ?? 0;
      final msg = top.stringAt(4) ?? '';
      if (status != 0) {
        if (msg.toLowerCase().contains('session')) {
          throw ImException('登录已失效，请重新登录', needsLogin: true);
        }
        final short = msg.length > 60 ? msg.substring(0, 60) : msg;
        throw ImException('操作失败（$status $short）');
      }
      final uid = top.intAt(13);
      if (sessionEpoch == _sessionEpoch && uid != null && uid > 0) {
        selfUid = uid;
      }
      return top.sub(6)?.sub(_bodyField(cmd)) ?? {};
    } on ImException {
      rethrow;
    } on TimeoutException {
      throw ImException('消息加载超时，请稍后重试');
    } catch (e) {
      throw ImException('消息加载失败（$e）');
    } finally {
      _activeClients.remove(client);
      client.close(force: sessionEpoch != _sessionEpoch);
    }
  }

  // ---- 解析 ----

  static int _count(int? v) {
    if (v == null || v < 0) return 0;
    return v > 99999 ? 99999 : v;
  }

  static Map<String, String> _map(List<Object>? values) {
    final out = <String, String>{};
    for (final e in values ?? const <Object>[]) {
      if (e is! Uint8List) continue;
      final kv = _Pb.decode(e);
      if (kv == null) continue;
      final k = kv.stringAt(1);
      if (k == null) continue;
      out[k] = kv.stringAt(2) ?? '';
    }
    return out;
  }

  static List<({int uid, String sec})> _participants(
    Map<int, List<Object>>? page,
  ) {
    if (page == null) return const [];
    final out = <({int uid, String sec})>[];
    for (final v in page[1] ?? const <Object>[]) {
      if (v is! Uint8List) continue;
      final p = _Pb.decode(v);
      final uid = p?.intAt(1);
      if (p == null || uid == null) continue;
      out.add((uid: uid, sec: p.stringAt(5) ?? ''));
    }
    return out;
  }

  static ImConversation? _parseConversation(Uint8List raw) {
    final f = _Pb.decode(raw);
    if (f == null) return null;
    final id = f.stringAt(1) ?? '';
    if (id.isEmpty) return null;
    final core = f.sub(50);
    final setting = f.sub(51);
    final c = ImConversation(
      id: id,
      shortId: f.intAt(2) ?? 0,
      type: f.intAt(3) ?? 0,
      ticket: f.stringAt(4) ?? '',
      name: core?.stringAt(5) ?? '',
    );
    c.avatar = core?.stringAt(7) ?? '';
    c.badge = _count(f.intAt(10));
    c.readBadge = _count(setting?.intAt(16));
    c.pinned = (setting?.intAt(7) ?? 0) != 0;
    c.muted = (setting?.intAt(6) ?? 0) != 0;
    c.mode = core?.intAt(16) ?? 0;
    c.coreExt = _map(core?[11]);
    c.settingExt = _map(setting?[9]);
    c.participants = _participants(f.sub(6));
    return c;
  }

  static ImMessage? _parseMessage(Uint8List raw) {
    final f = _Pb.decode(raw);
    if (f == null) return null;
    final m = ImMessage(
      serverId: f.intAt(3) ?? 0,
      type: f.intAt(6) ?? 0,
      sender: f.intAt(7) ?? 0,
      createdMs: f.intAt(10) ?? 0,
      content: f.stringAt(8) ?? '',
      secSender: f.stringAt(14) ?? '',
      index: f.intAt(4) ?? 0,
      indexV2: f.intAt(17) ?? 0,
      status: f.intAt(12) ?? 0,
      ext: _map(f[9]),
    );
    m.clientId = m.ext['s:client_message_id'] ?? '';
    return m;
  }

  int peerOf(String conversationId) {
    final parts = conversationId
        .split(':')
        .map((e) => int.tryParse(e))
        .whereType<int>()
        .toList();
    if (parts.length < 4) return 0;
    final a = parts[2];
    final b = parts[3];
    if (a == selfUid) return b;
    if (b == selfUid) return a;
    return selfUid == 0 ? 0 : a;
  }

  // ---- 读接口 ----

  /// 全部会话（分页同步，最多 maxPages 页）
  Future<List<ImConversation>> loadConversations({int maxPages = 20}) async {
    final sessionEpoch = _sessionEpoch;
    final out = <ImConversation>[];
    final seen = <String>{};
    var cursor = 0;
    for (var page = 0; page < maxPages; page++) {
      final payload = _Pb.cat([
        if (cursor > 0) _Pb.fieldInt(1, cursor),
        _Pb.fieldInt(2, page),
        _Pb.fieldInt(3, 50),
        _Pb.fieldInt(4, 5),
      ]);
      final body = await _call(2043, payload);
      _ensureSession(sessionEpoch);
      final raws = (body[1] ?? const <Object>[])
          .whereType<Uint8List>()
          .toList();
      final me = selfUid;
      for (final raw in raws) {
        final entry = _Pb.decode(raw);
        if (entry == null) continue;
        final head = entry.dataAt(1);
        if (head == null) continue;
        final c = _parseConversation(head);
        if (c == null) continue;
        if (!seen.add(c.id)) continue;
        final msgs = (entry[2] ?? const <Object>[])
            .whereType<Uint8List>()
            .map(_parseMessage)
            .whereType<ImMessage>()
            .toList();
        final shown = msgs.where((m) => m.visible(me)).toList();
        if (shown.isNotEmpty) {
          shown.sort((a, b) => a.createdMs.compareTo(b.createdMs));
          c.last = shown.last;
        }
        c.onlySystem = !shown.any((m) => !m.isSystem);
        if (c.type == 1) {
          c.peerUid = peerOf(c.id);
          final p = c.participants.where((e) => e.uid == c.peerUid).toList();
          if (p.isNotEmpty && p.first.sec.isNotEmpty) {
            c.peerSec = p.first.sec;
          } else if (c.last != null &&
              c.last!.sender == c.peerUid &&
              c.last!.secSender.isNotEmpty) {
            c.peerSec = c.last!.secSender;
          }
        }
        out.add(c);
      }
      final more = body.intAt(2) ?? 0;
      final next = body.intAt(3) ?? 0;
      cursor = next;
      if (more == 0 || cursor == 0) break;
    }
    _ensureSession(sessionEpoch);
    for (final c in out) {
      conversations[c.id] = c;
    }
    return out;
  }

  Future<ImConversation?> conversation(String id) async {
    final sessionEpoch = _sessionEpoch;
    final cached = conversations[id];
    if (cached != null) return cached;
    await loadConversations();
    _ensureSession(sessionEpoch);
    return conversations[id];
  }

  /// 某会话最近 limit 条消息（新→旧）
  Future<List<ImMessage>> recentMessages(
    ImConversation c, {
    int limit = 30,
  }) async {
    final page = await messagePage(c, before: 0, limit: limit);
    return page.messages;
  }

  /// 一页消息（新→旧）。before = 0 取最新一页；否则取 index 更小的一页。
  Future<({List<ImMessage> messages, bool hasMore, int next})> messagePage(
    ImConversation c, {
    required int before,
    int limit = 30,
  }) async {
    final sessionEpoch = _sessionEpoch;
    final payload = _Pb.cat([
      _Pb.fieldStr(1, c.id),
      _Pb.fieldInt(2, c.type),
      _Pb.fieldInt(3, c.shortId),
      _Pb.fieldInt(4, 0),
      _Pb.fieldInt(5, before),
      _Pb.fieldInt(6, limit),
    ]);
    final body = await _call(301, payload);
    _ensureSession(sessionEpoch);
    final list = (body[1] ?? const <Object>[])
        .whereType<Uint8List>()
        .map(_parseMessage)
        .whereType<ImMessage>()
        .toList();
    var next = body.intAt(2) ?? 0;
    if (next == 0) {
      final indexes = list.map((m) => m.index).toList()..sort();
      next = indexes.isEmpty ? 0 : indexes.first;
    }
    return (messages: list, hasMore: (body.intAt(3) ?? 0) != 0, next: next);
  }

  // ---- 写接口 ----

  Future<ImConversation> _refresh(ImConversation c) async {
    final sessionEpoch = _sessionEpoch;
    final body = await _call(
      610,
      _Pb.fieldBytes(
        1,
        _Pb.cat([
          _Pb.fieldStr(1, c.id),
          _Pb.fieldInt(2, c.shortId),
          _Pb.fieldInt(3, c.type),
        ]),
      ),
    );
    _ensureSession(sessionEpoch);
    final raw = body.dataAt(1);
    final fresh = raw == null ? null : _parseConversation(raw);
    if (fresh == null || fresh.id != c.id || fresh.ticket.isEmpty) {
      throw ImException('会话信息刷新失败');
    }
    fresh.last ??= c.last;
    fresh.peerUid = c.peerUid;
    fresh.peerSec = c.peerSec;
    conversations[c.id] = fresh;
    return fresh;
  }

  /// 已读上报
  Future<void> markRead(String id, ImMessage? seen) async {
    final sessionEpoch = _sessionEpoch;
    final c = await _refreshFromCache(id);
    _ensureSession(sessionEpoch);
    final candidates = [
      seen,
      c.last,
    ].whereType<ImMessage>().where((m) => m.serverId > 0).toList();
    if (candidates.isEmpty) return;
    candidates.sort((a, b) => a.index.compareTo(b.index));
    final last = candidates.last;
    if (last.index <= 0) return;
    final payload = _Pb.cat([
      _Pb.fieldStr(1, c.id),
      _Pb.fieldInt(2, c.shortId),
      _Pb.fieldInt(3, c.type),
      _Pb.fieldInt(4, last.index),
      _Pb.fieldInt(5, 0),
      if (last.indexV2 > 0) _Pb.fieldInt(7, last.indexV2),
      _Pb.fieldInt(8, c.badge < 0 ? 0 : c.badge),
      _Pb.fieldStr(9, c.ticket),
      _Pb.fieldInt(10, last.serverId),
    ]);
    await _call(2002, payload);
    _ensureSession(sessionEpoch);
    final cur = conversations[c.id];
    if (cur != null) cur.readBadge = cur.badge;
  }

  Future<ImConversation> _refreshFromCache(String id) async {
    final sessionEpoch = _sessionEpoch;
    var c = conversations[id];
    if (c == null) {
      final got = await conversation(id);
      _ensureSession(sessionEpoch);
      if (got == null) throw ImException('找不到会话');
      c = got;
    }
    if (c.ticket.isEmpty) {
      c = await _refresh(c);
      _ensureSession(sessionEpoch);
    }
    return c;
  }

  /// 删除会话
  Future<void> deleteConversation(String id) async {
    final sessionEpoch = _sessionEpoch;
    final c = await conversation(id);
    _ensureSession(sessionEpoch);
    if (c == null) throw ImException('找不到会话');
    final payload = _Pb.cat([
      _Pb.fieldStr(1, c.id),
      _Pb.fieldInt(2, c.shortId),
      _Pb.fieldInt(3, c.type),
      _Pb.fieldInt(4, c.last?.index ?? 0),
      _Pb.fieldInt(6, c.badge < 0 ? 0 : c.badge),
    ]);
    await _call(603, payload);
    _ensureSession(sessionEpoch);
    conversations.remove(c.id);
  }

  /// 删除一条消息（只从自己这边删）
  Future<void> deleteMessage(String id, int serverId) async {
    if (serverId <= 0) throw ImException('这条消息尚未同步，无法删除');
    final sessionEpoch = _sessionEpoch;
    final c = await conversation(id);
    _ensureSession(sessionEpoch);
    if (c == null) throw ImException('找不到会话');
    final payload = _Pb.cat([
      _Pb.fieldStr(1, c.id),
      _Pb.fieldInt(2, c.shortId),
      _Pb.fieldInt(3, c.type),
      _Pb.fieldInt(4, serverId),
    ]);
    await _call(701, payload);
    _ensureSession(sessionEpoch);
  }

  /// 置顶 / 免打扰
  Future<void> setConversationSetting(
    String id, {
    bool? pin,
    bool? mute,
  }) async {
    final sessionEpoch = _sessionEpoch;
    final c = await conversation(id);
    _ensureSession(sessionEpoch);
    if (c == null) throw ImException('找不到会话');
    final payload = _Pb.cat([
      _Pb.fieldStr(1, c.id),
      _Pb.fieldInt(2, c.shortId),
      _Pb.fieldInt(3, c.type),
      if (pin != null) _Pb.fieldInt(4, pin ? 1 : 0),
      if (mute != null) _Pb.fieldInt(5, mute ? 1 : 0),
    ]);
    await _call(921, payload);
    _ensureSession(sessionEpoch);
    if (pin != null) c.pinned = pin;
    if (mute != null) c.muted = mute;
  }

  /// 陌生人会话列表
  Future<({List<ImStranger> items, int total})> strangerConversations({
    int maxPages = 3,
  }) async {
    final sessionEpoch = _sessionEpoch;
    final out = <ImStranger>[];
    var cursor = 0;
    var total = 0;
    for (var page = 0; page < maxPages; page++) {
      Map<int, List<Object>> body;
      try {
        body = await _call(
          1001,
          _Pb.cat([
            _Pb.fieldInt(1, cursor),
            _Pb.fieldInt(2, 50),
            _Pb.fieldInt(3, 1),
          ]),
        );
        _ensureSession(sessionEpoch);
      } catch (_) {
        _ensureSession(sessionEpoch);
        if (page == 0) rethrow;
        break;
      }
      total = _count(body.intAt(3));
      for (final v in body[4] ?? const <Object>[]) {
        if (v is! Uint8List) continue;
        final f = _Pb.decode(v);
        if (f == null) continue;
        final id = f.stringAt(4) ?? '';
        if (id.isEmpty) continue;
        final rawLast = f.dataAt(3);
        final s = ImStranger(
          id: id,
          shortId: f.intAt(1) ?? 0,
          unread: _count(f.intAt(2)),
          last: rawLast == null ? null : _parseMessage(rawLast),
        );
        final people = <({int uid, String sec})>[];
        for (final p in f[5] ?? const <Object>[]) {
          if (p is! Uint8List) continue;
          final pf = _Pb.decode(p);
          final uid = pf?.intAt(1);
          if (pf == null || uid == null) continue;
          people.add((uid: uid, sec: pf.stringAt(5) ?? ''));
        }
        final other = people.where((p) => p.uid != selfUid).toList();
        if (other.isNotEmpty) {
          s.peerUid = other.first.uid;
          s.peerSec = other.first.sec.isNotEmpty
              ? other.first.sec
              : (s.last != null && s.last!.sender == s.peerUid
                    ? s.last!.secSender
                    : '');
        } else {
          s.peerUid = peerOf(id);
        }
        out.add(s);
      }
      final more = body.intAt(2) ?? 0;
      final next = body.intAt(1);
      if (more == 0 || next == null || next == cursor) break;
      cursor = next;
    }
    return (items: out, total: total);
  }

  // ---- 用户资料 ----

  /// 批量补头像昵称：先查内存缓存，缺的走网页版 im/user/info（同官方私信页按 sec_uid 批量）。
  Future<Map<String, ImUser>> users(
    List<({int uid, String sec})> people, {
    bool refresh = false,
  }) async {
    final sessionEpoch = _sessionEpoch;
    final bridge = _bridge;
    if (bridge == null) return const {};
    final secOf = <String, String>{};
    for (final p in people) {
      if (p.uid > 0 && p.sec.isNotEmpty) secOf['${p.uid}'] = p.sec;
    }
    final missing = <String>[];
    for (final e in secOf.entries) {
      final cached = _userCache[e.key];
      if (refresh || cached == null || cached.follow == null) {
        missing.add(e.value);
      }
    }
    for (var i = 0; i < missing.length; i += 20) {
      final chunk = missing.sublist(
        i,
        i + 20 > missing.length ? missing.length : i + 20,
      );
      try {
        final got = await bridge.fetchImUsers(chunk);
        _ensureSession(sessionEpoch);
        for (final u in got) {
          final uid = u.uid.isNotEmpty
              ? u.uid
              : secOf.entries
                        .where((e) => e.value == u.sec)
                        .map((e) => e.key)
                        .firstOrNull ??
                    '';
          if (uid.isEmpty) continue;
          _userCache[uid] = ImUser(
            uid: uid,
            sec: u.sec,
            name: u.name,
            avatar: u.avatar,
            follow: u.follow,
            follower: u.follower,
          );
        }
      } on ImException {
        rethrow;
      } catch (_) {
        // 资料拉取失败不阻断会话列表；账号切换异常必须向上抛出。
      }
    }
    _ensureSession(sessionEpoch);
    final out = <String, ImUser>{};
    for (final p in people) {
      final u = _userCache['${p.uid}'];
      if (u != null) out['${p.uid}'] = u;
    }
    return out;
  }
}
