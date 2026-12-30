// SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

/// 直播间弹幕数据层：1:1 移植 AweCore/Live/DYLiveIM.swift。
/// 网页自己连 WebSocket / 拉 im/fetch（签名随官网走），我们只截原始字节，
/// 在这里解 gzip + 无 schema protobuf，还原文字/表情/礼物/进场/点赞/关注/下播。

class LiveBadge {
  const LiveBadge({required this.url, required this.aspect});
  final String url;
  final double aspect;
}

class LiveImEvent {
  const LiveImEvent({
    required this.id,
    required this.kind,
    required this.user,
    required this.text,
    this.image,
    this.giftName = '',
    this.count = 0,
    this.badges = const [],
  });

  final String id;
  final String kind; // chat / emoji / gift / member / like / social / ended
  final String user;
  final String text;
  final String? image;
  final String giftName;
  final int count;
  final List<LiveBadge> badges;
}

class LiveRoomStats {
  const LiveRoomStats({this.likeTotal, this.online, this.topViewers});
  final int? likeTotal;
  final int? online;
  final List<String>? topViewers;

  bool get isEmpty => likeTotal == null && online == null && topViewers == null;

  LiveRoomStats merged(LiveRoomStats u) => LiveRoomStats(
    likeTotal: u.likeTotal == null
        ? likeTotal
        : (u.likeTotal! > (likeTotal ?? 0) ? u.likeTotal : likeTotal),
    online: u.online ?? online,
    topViewers: u.topViewers ?? topViewers,
  );
}

// MARK: - 无 schema protobuf 读取

class LivePb {
  static Map<int, List<Object>>? decode(Uint8List d) {
    final out = <int, List<Object>>{};
    var i = 0;

    int? varint() {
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

    while (i < d.length) {
      final key = varint();
      if (key == null) return null;
      final field = key >> 3;
      final wire = key & 7;
      if (field <= 0) return null;
      switch (wire) {
        case 0:
          final v = varint();
          if (v == null) return null;
          (out[field] ??= []).add(v);
        case 1:
          if (i + 8 > d.length) return null;
          (out[field] ??= []).add(Uint8List.sublistView(d, i, i + 8));
          i += 8;
        case 2:
          final len = varint();
          if (len == null || len > d.length - i) return null;
          (out[field] ??= []).add(Uint8List.sublistView(d, i, i + len.toInt()));
          i += len.toInt();
        case 5:
          if (i + 4 > d.length) return null;
          (out[field] ??= []).add(Uint8List.sublistView(d, i, i + 4));
          i += 4;
        default:
          return null;
      }
    }
    return out;
  }
}

extension LivePbFields on Map<int, List<Object>> {
  int pbInt(int n) {
    final l = this[n];
    if (l == null || l.isEmpty) return 0;
    final v = l.first;
    return v is int ? v : 0;
  }

  Uint8List? pbData(int n) {
    final l = this[n];
    if (l == null || l.isEmpty) return null;
    final v = l.first;
    return v is Uint8List ? v : null;
  }

  String pbString(int n) {
    final b = pbData(n);
    if (b == null) return '';
    try {
      return utf8.decode(b, allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  Map<int, List<Object>>? pbSub(int n) {
    final b = pbData(n);
    return b == null ? null : LivePb.decode(b);
  }

  List<Map<int, List<Object>>> pbSubs(int n) {
    final l = this[n];
    if (l == null) return const [];
    final out = <Map<int, List<Object>>>[];
    for (final v in l) {
      if (v is Uint8List) {
        final d = LivePb.decode(v);
        if (d != null) out.add(d);
      }
    }
    return out;
  }
}

// MARK: - 解析

class LiveImParser {
  static bool _isGzip(Uint8List d) =>
      d.length > 18 && d[0] == 0x1f && d[1] == 0x8b;

  static List<String> _imageUrls(Map<int, List<Object>>? image) {
    if (image == null) return const [];
    final out = <String>[];
    for (final v in image[1] ?? const []) {
      if (v is Uint8List) {
        final s = utf8.decode(v, allowMalformed: true);
        if (s.startsWith('http')) out.add(s);
      }
    }
    return out;
  }

  static String? imageUrl(Map<int, List<Object>>? image) {
    final urls = _imageUrls(image);
    return urls.isEmpty ? null : urls.first;
  }

  static List<LiveBadge> _badges(Map<int, List<Object>>? user) {
    if (user == null) return const [];
    final list = user.pbSubs(21);
    final out = <LiveBadge>[];
    for (final img in list) {
      final url = imageUrl(img);
      if (url == null) continue;
      final h = img.pbInt(3).toDouble();
      final w = img.pbInt(4).toDouble();
      out.add(LiveBadge(url: url, aspect: h > 0 && w > 0 ? w / h : 1));
      if (out.length >= 3) break;
    }
    return out;
  }

  static String _nickname(Map<int, List<Object>>? user) =>
      user?.pbString(3) ?? '';

  static LiveRoomStats? _roomStats(String method, Map<int, List<Object>> p) {
    switch (method) {
      case 'WebcastLikeMessage':
        final total = p.pbInt(3);
        return total > 0 ? LiveRoomStats(likeTotal: total) : null;
      case 'WebcastRoomStatsMessage':
        final n = p.pbInt(5);
        return n > 0 ? LiveRoomStats(online: n) : null;
      case 'WebcastRoomUserSeqMessage':
        final n = p.pbInt(3);
        return n > 0 ? LiveRoomStats(online: n) : null;
      case 'WebcastRoomRankMessage':
        final avatars = <String>[];
        for (final item in p.pbSubs(2)) {
          final url = imageUrl(item.pbSub(1)?.pbSub(9));
          if (url != null) avatars.add(url);
          if (avatars.length >= 3) break;
        }
        return LiveRoomStats(topViewers: avatars);
      default:
        return null;
    }
  }

  static LiveImEvent? _event(
    String method,
    int msgId,
    Map<int, List<Object>> p,
  ) {
    final id = '$msgId';
    switch (method) {
      case 'WebcastChatMessage':
        final text = p.pbString(3);
        if (text.isEmpty) return null;
        final user = p.pbSub(2);
        return LiveImEvent(
          id: id,
          kind: 'chat',
          user: _nickname(user),
          text: text,
          badges: _badges(user),
        );
      case 'WebcastEmojiChatMessage':
        String? url;
        for (final piece in p.pbSub(4)?.pbSubs(4) ?? const []) {
          final u = imageUrl(piece.pbSub(8)?.pbSub(1));
          if (u != null) {
            url = u;
            break;
          }
        }
        return LiveImEvent(
          id: id,
          kind: 'emoji',
          user: _nickname(p.pbSub(2)),
          text: p.pbString(5),
          image: url,
        );
      case 'WebcastGiftMessage':
        final gift = p.pbSub(15);
        final name = gift?.pbString(16) ?? '';
        final user = p.pbSub(7);
        var count = 1;
        for (final v in [p.pbInt(29), p.pbInt(5), p.pbInt(6)]) {
          if (v > count) count = v;
        }
        final key = 'gift:${user?.pbInt(1) ?? 0}:${p.pbInt(2)}:${p.pbInt(11)}';
        return LiveImEvent(
          id: key,
          kind: 'gift',
          user: _nickname(user),
          text: '送出了 ${name.isEmpty ? '礼物' : name}',
          image: imageUrl(gift?.pbSub(1)) ?? imageUrl(gift?.pbSub(21)),
          giftName: name,
          count: count,
          badges: _badges(user),
        );
      case 'WebcastMemberMessage':
        final user = _nickname(p.pbSub(2));
        if (user.isEmpty) return null;
        return LiveImEvent(id: id, kind: 'member', user: user, text: '来了');
      case 'WebcastLikeMessage':
        final user = _nickname(p.pbSub(5));
        if (user.isEmpty) return null;
        return LiveImEvent(
          id: id,
          kind: 'like',
          user: user,
          text: '为主播点赞了',
          count: p.pbInt(2),
        );
      case 'WebcastSocialMessage':
        final user = _nickname(p.pbSub(2));
        if (user.isEmpty) return null;
        final action = p.pbInt(4);
        return LiveImEvent(
          id: id,
          kind: 'social',
          user: user,
          text: action == 1 ? '关注了主播' : '分享了直播间',
        );
      case 'WebcastControlMessage':
        return p.pbInt(2) == 3
            ? const LiveImEvent(id: '', kind: 'ended', user: '', text: '直播已结束')
            : null;
      default:
        return null;
    }
  }

  static LiveParseResult parseFrame(Uint8List raw, String kind) {
    var body = raw;
    if (kind == 'ws') {
      final frame = LivePb.decode(raw);
      final payload = frame?.pbData(8);
      if (frame == null || payload == null) {
        return const LiveParseResult(events: [], stats: LiveRoomStats());
      }
      final type = frame.pbString(7);
      if (type.isNotEmpty && type != 'msg') {
        return const LiveParseResult(events: [], stats: LiveRoomStats());
      }
      body = payload;
    }
    if (_isGzip(body)) {
      try {
        body = Uint8List.fromList(gzip.decode(body));
      } catch (_) {
        return const LiveParseResult(events: [], stats: LiveRoomStats());
      }
    }
    final response = LivePb.decode(body);
    if (response == null) {
      return const LiveParseResult(events: [], stats: LiveRoomStats());
    }
    final out = <LiveImEvent>[];
    var stats = const LiveRoomStats();
    for (final m in response.pbSubs(1)) {
      final method = m.pbString(1);
      final payload = m.pbData(2);
      if (payload == null) continue;
      final p = LivePb.decode(payload);
      if (p == null) continue;
      final e = _event(method, m.pbInt(3), p);
      if (e != null) out.add(e);
      final s = _roomStats(method, p);
      if (s != null) stats = stats.merged(s);
    }
    return LiveParseResult(events: out, stats: stats);
  }

  /// 进场 / 点赞不进聊天列表，只留最新一条当滚动提示
  static ({List<LiveImEvent> list, LiveImEvent? ticker}) split(
    List<LiveImEvent> events,
  ) {
    bool passing(LiveImEvent e) => e.kind == 'member' || e.kind == 'like';
    LiveImEvent? ticker;
    final list = <LiveImEvent>[];
    for (final e in events) {
      if (passing(e)) {
        ticker = e;
      } else {
        list.add(e);
      }
    }
    return (list: list, ticker: ticker);
  }

  /// 并进已有列表：礼物连击更新同一条（个数取大、挪到最后）；其它按 id 去重。只留最近 limit 条。
  static List<LiveImEvent> merge(
    List<LiveImEvent> list,
    List<LiveImEvent> fresh, {
    int limit = 60,
  }) {
    final out = List<LiveImEvent>.from(list);
    for (final e in fresh) {
      final i = out.indexWhere((x) => x.id == e.id);
      if (i >= 0) {
        if (e.kind != 'gift') continue;
        final g = out.removeAt(i);
        final merged = LiveImEvent(
          id: g.id,
          kind: g.kind,
          user: g.user,
          text: g.text,
          image: g.image,
          giftName: g.giftName,
          count: e.count > g.count ? e.count : g.count,
          badges: g.badges,
        );
        out.add(merged);
      } else {
        out.add(e);
      }
    }
    if (out.length > limit) {
      return out.sublist(out.length - limit);
    }
    return out;
  }

  /// 官方写法：一万以下原数，以上「1.2万」
  static String shortCount(int n) {
    if (n < 10000) return '$n';
    final w = n / 10000;
    var s = w >= 100 ? w.toStringAsFixed(0) : w.toStringAsFixed(1);
    if (s.endsWith('.0')) s = s.substring(0, s.length - 2);
    return '$s万';
  }
}

class LiveParseResult {
  const LiveParseResult({required this.events, required this.stats});
  final List<LiveImEvent> events;
  final LiveRoomStats stats;
}
