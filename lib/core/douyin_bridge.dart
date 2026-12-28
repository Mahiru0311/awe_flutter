// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../app/models.dart';
import 'app_feed.dart';

/// 写操作结果（1:1 对齐 DouyinBridge.swift:135 DYActionResult）
enum ActionStatus { ok, notLoggedIn, failed }

class ActionResult {
  const ActionResult(this.status, [this.message = '']);
  const ActionResult.ok() : this(ActionStatus.ok);
  const ActionResult.notLoggedIn() : this(ActionStatus.notLoggedIn, '请先登录抖音');
  factory ActionResult.failed(String msg) => ActionResult(ActionStatus.failed, msg);

  final ActionStatus status;
  final String message;

  bool get isOk => status == ActionStatus.ok;
  bool get needsLogin => status == ActionStatus.notLoggedIn;
}

class CommentPage {
  const CommentPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
    required this.total,
  });

  final List<CommentItem> items;
  final int cursor;
  final bool hasMore;
  final int total;
}

/// 1:1 复刻 AweCore/Bridge/DouyinBridge.swift：
/// - 挂载一个 1x1 不可见 WebView（共享 Android CookieManager 登录态）；
/// - 注入 noMediaJS 静音并禁止网页抢全屏；
/// - 内部发 XHR 请求由抖音自己的安全 SDK 自动补全 a_bogus 等签名；
/// - 通过 JavaScriptChannel('AweBridge') 回传异步 Promise JSON 结果；
/// - 提供：推荐流 (tab/feed)、真实评论列表 (comment/list)、真点赞 (digg)、
///   真收藏 (collect)、不感兴趣 (dislike)、观看上报 (aweme/stats + history/write)。
class DouyinBridge extends ChangeNotifier {
  DouyinBridge() {
    _initController();
  }

  static const String _homeUrl = 'https://www.douyin.com/';
  static final int _installTime =
      DateTime.now().millisecondsSinceEpoch ~/ 1000;

  late final WebViewController controller;
  final Map<String, Completer<String>> _pending = {};
  int _reqSeq = 0;
  int _refreshIndex = 1;
  bool _pageReady = false;
  bool _loggedIn = false;

  bool get isReady => _pageReady;
  bool get isLoggedIn => _loggedIn;

  void _initController() {
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(AppFeed.userAgent)
      ..setBackgroundColor(const Color(0x00000000))
      ..addJavaScriptChannel(
        'AweBridge',
        onMessageReceived: _onJsMessage,
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            _pageReady = false;
          },
          onPageFinished: (_) async {
            await controller.runJavaScript(_noMediaJS);
            await controller.runJavaScript(_requestJS);
            _pageReady = true;
            await checkLogin();
            notifyListeners();
          },
        ),
      )
      ..loadRequest(Uri.parse(_homeUrl));
  }

  void _onJsMessage(JavaScriptMessage msg) {
    try {
      final map = jsonDecode(msg.message);
      if (map is! Map<String, dynamic>) return;
      final id = map['id']?.toString();
      if (id == null) return;
      final completer = _pending.remove(id);
      if (completer == null || completer.isCompleted) return;
      if (map['error'] != null) {
        completer.completeError(Exception(map['error'].toString()));
      } else {
        completer.complete(map['data']?.toString() ?? '{}');
      }
    } catch (_) {
      // 忽略畸形消息
    }
  }

  Future<void> reload() async {
    _pageReady = false;
    await controller.loadRequest(Uri.parse(_homeUrl));
  }

  Future<String> _callJs(
    String jsBody,
    Map<String, dynamic> args, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!_pageReady) {
      // 最多等待 6 秒等隐藏签名页就绪
      for (var i = 0; i < 30 && !_pageReady; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    if (!_pageReady) {
      throw TimeoutException('签名页尚未就绪');
    }

    final reqId = 'r${++_reqSeq}';
    final completer = Completer<String>();
    _pending[reqId] = completer;

    final argsJson = jsonEncode(args);
    final wrapped = '''
(async () => {
  const __args = $argsJson;
  try {
    const __res = await (async (__a) => {
      $jsBody
    })(__args);
    AweBridge.postMessage(JSON.stringify({ id: "$reqId", data: typeof __res === 'string' ? __res : JSON.stringify(__res) }));
  } catch (e) {
    AweBridge.postMessage(JSON.stringify({ id: "$reqId", error: String(e && e.message || e) }));
  }
})();
''';

    await controller.runJavaScript(wrapped);
    try {
      return await completer.future.timeout(timeout);
    } finally {
      _pending.remove(reqId);
    }
  }

  /// 检测共享 Cookie 中是否存在 sessionid（1:1 对齐 DYLoginState）
  Future<bool> checkLogin() async {
    if (!_pageReady) return _loggedIn;
    try {
      final raw = await _callJs(
        "return (document.cookie || '').includes('sessionid') ? '1' : '0';",
        const {},
        timeout: const Duration(seconds: 4),
      );
      final next = raw.trim() == '1';
      if (next != _loggedIn) {
        _loggedIn = next;
        notifyListeners();
      }
      return _loggedIn;
    } catch (_) {
      return _loggedIn;
    }
  }

  Future<void> clearCookiesAndLogout() async {
    final cm = WebViewCookieManager();
    await cm.clearCookies();
    _loggedIn = false;
    notifyListeners();
    await reload();
  }

  /// 推荐流：GET /aweme/v1/web/tab/feed/（自动携带抖音 SDK 生成的 a_bogus 签名）
  Future<List<Post>> fetchRecommendedFeed() async {
    _refreshIndex += 1;
    final raw = await _callJs(_tabFeedJS, {
      'refresh': '$_refreshIndex',
      'install': '$_installTime',
      'pull': _refreshIndex <= 2 ? '0' : '2',
    });
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final status = (map['status'] as num?)?.toInt() ?? 0;
    if (status != 200) {
      throw Exception('推荐流请求失败（HTTP $status）');
    }
    final items = map['items'];
    if (items is! List) return const [];
    final out = <Post>[];
    for (final e in items) {
      if (e is Map<String, dynamic>) {
        final post = _parseBridgePost(e);
        if (post != null) out.add(post);
      }
    }
    return out;
  }

  /// 真实评论列表：GET /aweme/v1/web/comment/list/
  Future<CommentPage> fetchComments(String awemeId, {int cursor = 0}) async {
    final raw = await _callJs(_commentJS, {
      'id': awemeId,
      'cursor': '$cursor',
    });
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final status = (map['status'] as num?)?.toInt() ?? 0;
    if (status != 200) {
      throw Exception('评论加载失败（HTTP $status）');
    }
    final rawItems = map['items'];
    final items = <CommentItem>[];
    if (rawItems is List) {
      for (final e in rawItems) {
        if (e is! Map<String, dynamic>) continue;
        final id = e['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        items.add(
          CommentItem(
            id: id,
            text: e['text']?.toString() ?? '',
            name: e['name']?.toString() ?? '抖音用户',
            avatarUrl: _https(e['avatar']?.toString()),
            digg: (e['digg'] as num?)?.toInt() ?? 0,
            time: (e['time'] as num?)?.toInt() ?? 0,
            replies: (e['replies'] as num?)?.toInt() ?? 0,
            ip: e['ip']?.toString(),
            userDigged: (e['userDigged'] as num?)?.toInt() == 1,
          ),
        );
      }
    }
    return CommentPage(
      items: items,
      cursor: (map['cursor'] as num?)?.toInt() ?? 0,
      hasMore: map['hasMore'] == true,
      total: (map['total'] as num?)?.toInt() ?? items.length,
    );
  }

  /// 真点赞 / 取消点赞：严格校验 status == 200 && statusCode == 0（拒绝 200 空回执）
  Future<ActionResult> digg(
    String awemeId, {
    required bool like,
    int itemType = 0,
  }) async {
    final raw = await _callJs(_diggJS, {
      'id': awemeId,
      'type': like ? '1' : '0',
      'itemType': '$itemType',
    });
    return _evaluateAction(raw, '点赞');
  }

  /// 真收藏 / 取消收藏
  Future<ActionResult> collect(String awemeId, {required bool add}) async {
    final raw = await _callJs(_favJS, {
      'id': awemeId,
      'action': add ? '1' : '0',
    });
    return _evaluateAction(raw, '收藏');
  }

  /// 不感兴趣
  Future<ActionResult> dislike(String awemeId) async {
    final raw = await _callJs(_dislikeJS, {'id': awemeId});
    return _evaluateAction(raw, '操作');
  }

  /// 真关注 / 取消关注（POST /aweme/v1/web/commit/follow/user/，携带 CSRF 降档头）
  Future<ActionResult> followUser(String uid, {required bool follow}) async {
    if (uid.isEmpty) return ActionResult.failed('缺少用户 ID');
    final raw = await _callJs(_followWriteJS, {
      'uid': uid,
      'type': follow ? '1' : '0',
    });
    return _evaluateAction(raw, follow ? '关注' : '取消关注');
  }

  /// 真点赞评论 / 取消点赞评论（POST /aweme/v1/web/comment/digg）
  Future<ActionResult> diggComment(
    String awemeId,
    String cid, {
    required bool like,
  }) async {
    final raw = await _callJs(_commentDiggJS, {
      'id': awemeId,
      'cid': cid,
      'type': like ? '1' : '2',
    });
    return _evaluateAction(raw, '评论点赞');
  }

  /// 真发表文字评论（POST /aweme/v1/web/comment/publish，携带 CSRF 降档头）
  Future<ActionResult> publishComment(String awemeId, String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return ActionResult.failed('评论不能为空');
    final raw = await _callJs(_commentPublishJS, {
      'id': awemeId,
      'text': trimmed,
    });
    return _evaluateAction(raw, '发送评论');
  }

  /// 真热榜（GET /aweme/v1/web/hot/search/list/）
  Future<List<({int? rank, String title, String heat})>> fetchHotBoard({
    String type = '0',
    String sub = '',
  }) async {
    final raw = await _callJs(_hotJS, {'type': type, 'sub': sub});
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <({int? rank, String title, String heat})>[];
    for (final e in decoded) {
      if (e is! Map<String, dynamic>) continue;
      final word = (e['word']?.toString() ?? '').trim();
      if (word.isEmpty) continue;
      final hotVal = (e['hot'] as num?)?.toInt() ?? 0;
      final pos = (e['pos'] as num?)?.toInt();
      out.add((
        rank: pos,
        title: word,
        heat: hotVal > 0 ? _shortCount(hotVal) : '',
      ));
    }
    return out;
  }

  /// 观看上报（stats + history/write）
  Future<void> reportWatch(Post post, {String preId = '', bool preSeen = false}) async {
    if (!post.isReal || post.isLive) return;
    try {
      await _callJs(_watchJS, {
        'id': post.id,
        'type': '${post.awemeType}',
        'author': post.author.uid ?? '',
        'pre': preId,
        'seen': preSeen ? '1' : '0',
      }, timeout: const Duration(seconds: 6));
    } catch (_) {
      // 上报失败不打断观看
    }
  }

  ActionResult _evaluateAction(String raw, String verb) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final status = (map['status'] as num?)?.toInt() ?? -1;
    final code = (map['statusCode'] as num?)?.toInt();
    final msg = map['msg']?.toString() ?? '';
    if (code == 8 || msg.contains('未登录')) {
      _loggedIn = false;
      notifyListeners();
      return const ActionResult.notLoggedIn();
    }
    if (status == 200 && code == 0) {
      return const ActionResult.ok();
    }
    if (msg.isNotEmpty) return ActionResult.failed(msg);
    if (status == 200 && code == null) {
      return ActionResult.failed('$verb未确认生效，请稍后重试');
    }
    return ActionResult.failed('$verb失败（${code ?? status}）');
  }

  Post? _parseBridgePost(Map<String, dynamic> a) {
    final id = a['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final images = (a['images'] is List)
        ? (a['images'] as List)
            .whereType<String>()
            .map((e) => e.replaceFirst('http://', 'https://'))
            .toList()
        : const <String>[];
    final play = _https(a['play']?.toString());
    final isGallery = images.isNotEmpty && play == null;
    if (!isGallery && play == null && a['live'] == null) return null;

    final author = a['author'] is Map<String, dynamic>
        ? a['author'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final stats = a['stats'] is Map<String, dynamic>
        ? a['stats'] as Map<String, dynamic>
        : const <String, dynamic>{};

    final w = (a['width'] as num?)?.toDouble() ?? 9;
    final h = (a['height'] as num?)?.toDouble() ?? 16;
    final aspect = (w > 0 && h > 0) ? (w / h).clamp(0.55, 1.35) : 0.75;
    final palette = _palettes[id.hashCode.abs() % _palettes.length];

    return Post(
      id: id,
      words: (a['desc']?.toString() ?? '').trim(),
      author: Author(
        id: author['secUid']?.toString() ?? author['uid']?.toString() ?? id,
        uid: author['uid']?.toString(),
        name: (author['name']?.toString() ?? '').trim().isEmpty
            ? '抖音用户'
            : author['name'].toString().trim(),
        avatarColor: palette.first,
        avatarUrl: _https(author['avatar']?.toString()),
      ),
      likesLabel: _shortCount((stats['digg'] as num?)?.toInt() ?? 0),
      commentsLabel: _shortCount((stats['comment'] as num?)?.toInt() ?? 0),
      collectsLabel: _shortCount((stats['collect'] as num?)?.toInt() ?? 0),
      sharesLabel: _shortCount((stats['share'] as num?)?.toInt() ?? 0),
      aspect: aspect,
      gradient: palette,
      isGallery: isGallery,
      isLive: a['live'] != null,
      durationSeconds: ((a['duration'] as num?)?.round() ?? 0).clamp(0, 36000),
      publishedLabel: _relativeTime((a['publishedAt'] as num?)?.toInt()),
      place: isGallery ? '图文' : '推荐',
      videoUrl: play,
      coverUrl: _https(a['cover']?.toString()),
      imageUrls: images,
      musicUrl: _https(a['musicURL']?.toString()),
      awemeType: (a['awemeType'] as num?)?.toInt() ?? 0,
      userDigged: (a['userDigged'] as num?)?.toInt() == 1,
      isCollected: (a['isCollect'] as num?)?.toInt() == 1,
      isReal: true,
    );
  }

  static String? _https(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('https://')) return url;
    if (url.startsWith('http://')) return url.replaceFirst('http://', 'https://');
    return null;
  }

  static String _shortCount(int n) {
    if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
    return '$n';
  }

  static String _relativeTime(int? unixSeconds) {
    if (unixSeconds == null || unixSeconds <= 0) return '刚刚';
    final diff = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000))
        .inSeconds;
    if (diff < 60) return '刚刚';
    if (diff < 3600) return '${diff ~/ 60}分钟前';
    if (diff < 86400) return '${diff ~/ 3600}小时前';
    if (diff < 604800) return '${diff ~/ 86400}天前';
    final dt = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
    return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  static const List<List<Color>> _palettes = [
    [Color(0xFF1F2937), Color(0xFF111827)],
    [Color(0xFF27272A), Color(0xFF09090B)],
    [Color(0xFF1E293B), Color(0xFF0F172A)],
  ];

  // === 以下 JS 均 1:1 移植自 AweCore/Bridge/DouyinBridge.swift ===

  static const String _noMediaJS = r'''
(() => {
  const P = HTMLMediaElement.prototype;
  P.play = function () { try { this.muted = true; this.pause(); } catch (e) {} return Promise.resolve(); };
  const kill = () => document.querySelectorAll('video,audio').forEach(v => { try {
    v.muted = true; v.pause(); v.removeAttribute('autoplay'); v.preload = 'none';
  } catch (e) {} });
  kill();
  if (document.documentElement) new MutationObserver(kill).observe(document.documentElement, { childList: true, subtree: true });
})();
''';

  static const String _requestJS = r'''
window.__aweBase = { device_platform: 'webapp', aid: '6383', channel: 'channel_pc_web', pc_client_type: '1', pc_libra_divert: 'Mac',
  update_version_code: '170400', support_h265: '1', support_dash: '0', version_code: '170400', version_name: '17.4.0',
  cookie_enabled: 'true', screen_width: '1440', screen_height: '900', browser_language: 'zh-CN', browser_platform: 'MacIntel',
  browser_name: 'Safari', browser_version: '26.0', browser_online: 'true', engine_name: 'WebKit', engine_version: '605.1.15',
  os_name: 'Mac OS', os_version: '10.15.7', cpu_core_num: '8', device_memory: '8', platform: 'PC', downlink: '10',
  effective_type: '4g', round_trip_time: '50' };
window.__aweParse = t => { try { return JSON.parse(t) } catch (e) { return null } };
window.__aweFirst = o => (o && o.url_list && o.url_list[0]) || null;
window.__aweQ = s => new URLSearchParams(Object.assign({}, window.__aweBase, s)).toString();
window.__aweReq = (method, path, body, headers = {}) => new Promise(ok => {
  const x = new XMLHttpRequest();
  let done = false;
  const fin = r => { if (!done) { done = true; ok(r); } };
  x.timeout = 12000;
  x.ontimeout = () => fin({ s: -2, t: '' });
  setTimeout(() => { try { x.abort(); } catch (e) {} fin({ s: -3, t: '' }); }, 14000);
  x.open(method, path); x.withCredentials = true;
  x.setRequestHeader('Accept', 'application/json, text/plain, */*');
  if (method === 'POST') x.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
  for (const [k, v] of Object.entries(headers || {})) x.setRequestHeader(k, String(v));
  x.onload = () => fin({ s: x.status, t: x.responseText, u: String(x.responseURL || '') });
  x.onerror = () => fin({ s: -1, t: '' });
  x.send(body || null);
});
window.__aweSdkReady = async (ms) => {
  const t0 = Date.now();
  while (Date.now() - t0 < (ms || 6000)) {
    let hooked = false;
    try { hooked = !/native code/.test(XMLHttpRequest.prototype.send.toString()); } catch (e) {}
    if (typeof window.byted_acrawler !== 'undefined' && hooked) return true;
    await new Promise(r => setTimeout(r, 150));
  }
  return false;
};
window.__awePickPlay = l => (l || []).find(u => !u.includes('/aweme/v1/play/')) || (l && l[0]) || null;
window.__awePickRedirect = l => (l || []).find(u => u.includes('/aweme/v1/play/')) || null;
window.__aweMapA = a => {
  const v = a.video || {}, urls = (v.play_addr && v.play_addr.url_list) || [];
  const st = a.statistics || {};
  const allURLs = [...urls, ...((v.bit_rate || []).flatMap(r => (r.play_addr && r.play_addr.url_list) || []))];
  const anyRedirect = window.__awePickRedirect(allURLs);
  const def = window.__awePickPlay(urls);
  return {
    id: String(a.aweme_id), desc: a.desc || '',
    width: v.width || 0, height: v.height || 0, duration: (v.duration || 0) / 1000,
    play: anyRedirect || def,
    cover: window.__aweFirst(v.origin_cover) || window.__aweFirst(v.cover) || (a.images && a.images[0] && window.__aweFirst(a.images[0])) || null,
    images: (a.images || []).map(i => window.__aweFirst(i)).filter(Boolean),
    author: { name: (a.author && a.author.nickname) || '', avatar: a.author && window.__aweFirst(a.author.avatar_thumb), secUid: a.author && a.author.sec_uid, uid: a.author && a.author.uid ? String(a.author.uid) : null },
    awemeType: a.aweme_type || 0,
    publishedAt: typeof a.create_time === 'number' ? a.create_time : null,
    stats: { digg: st.digg_count || 0, comment: st.comment_count || 0, collect: st.collect_count || 0, share: st.share_count || 0 },
    musicURL: window.__aweFirst(a.music && a.music.play_url),
    userDigged: a.user_digged ? 1 : 0,
    isCollect: (a.is_collect || a.is_collected || (a.collect_stat === 1)) ? 1 : 0
  };
};
''';

  static const String _tabFeedJS = r'''
const P = Object.assign({}, window.__aweBase, { count: '10', refresh_index: __a.refresh, video_type_select: '1',
  aweme_pc_rec_raw_data: JSON.stringify({ is_client: false, ff_danmaku_status: 0, danmaku_switch_status: 0 }),
  globalwid: '', pull_type: __a.pull, min_window: '0', free_right: '0', ug_source: '', creative_id: '' });
const r = await window.__aweReq('GET', '/aweme/v1/web/tab/feed/?' + new URLSearchParams(P).toString());
const d = window.__aweParse(r.t);
if (!d) return JSON.stringify({ status: r.s, items: [] });
const items = (d.aweme_list || []).filter(a => a && a.video && !a.is_ads && !a.raw_ad_data).map(window.__aweMapA);
return JSON.stringify({ status: r.s, items, hasMore: !!d.has_more });
''';

  static const String _commentJS = r'''
const P = Object.assign({}, window.__aweBase, { aweme_id: __a.id, cursor: __a.cursor, count: '20', item_type: '0', whale_cut_token: '', cut_version: '1', rcFT: '' });
const r = await window.__aweReq('GET', '/aweme/v1/web/comment/list/?' + new URLSearchParams(P).toString());
const d = window.__aweParse(r.t);
if (!d) return JSON.stringify({ status: r.s, items: [], cursor: 0, hasMore: false, total: 0 });
const items = (d.comments || []).map(c => ({
  id: String(c.cid || ''), text: c.text || '', name: (c.user && c.user.nickname) || '',
  avatar: c.user && window.__aweFirst(c.user.avatar_thumb),
  digg: c.digg_count || 0, time: c.create_time || 0, replies: c.reply_comment_total || 0,
  ip: c.ip_label || null, userDigged: c.user_digged ? 1 : 0
})).filter(x => x.id);
return JSON.stringify({ status: r.s, items, cursor: d.cursor || 0, hasMore: !!d.has_more, total: d.total || 0 });
''';

  static const String _diggJS = r'''
const ok = await window.__aweSdkReady(6000);
if (!ok) return JSON.stringify({ status: 403, statusCode: null, msg: '签名模块未就绪' });
const u = '/aweme/v1/web/commit/item/digg/?' + window.__aweQ({});
const r = await window.__aweReq('POST', u, new URLSearchParams({ aweme_id: __a.id, item_type: __a.itemType || '0', type: __a.type }).toString());
const d = window.__aweParse(r.t) || {};
const code = typeof d.status_code === 'number' ? d.status_code : null;
return JSON.stringify({ status: r.s, statusCode: code, msg: d.status_msg || '' });
''';

  static const String _favJS = r'''
await window.__aweSdkReady(6000);
const P = Object.assign({}, window.__aweBase, { aweme_id: __a.id, action: __a.action });
const tries = ['/aweme/v1/web/commit/item/collect/', '/aweme/v1/web/aweme/collect/'];
let last = { status: -1, statusCode: null, msg: '' };
for (const u of tries) {
  const r = await window.__aweReq('POST', u + '?' + new URLSearchParams(P).toString(), '');
  const d = window.__aweParse(r.t) || {};
  if (r.s === 200 && (d.status_code === 0 || d.status_code === undefined)) return JSON.stringify({ status: 200, statusCode: 0, msg: '' });
  last = { status: r.s, statusCode: typeof d.status_code === 'number' ? d.status_code : null, msg: d.status_msg || '' };
}
return JSON.stringify(last);
''';

  static const String _dislikeJS = r'''
const r = await window.__aweReq('POST', '/aweme/v1/web/commit/dislike/item/?' + window.__aweQ({ aweme_id: __a.id }),
  new URLSearchParams({ aweme_id: __a.id }).toString());
const d = window.__aweParse(r.t) || {};
return JSON.stringify({ status: r.s, statusCode: typeof d.status_code === 'number' ? d.status_code : null, msg: d.status_msg || '' });
''';

  static const String _followWriteJS = r'''
await window.__aweSdkReady(6000);
const body = new URLSearchParams({ user_id: __a.uid, type: __a.type }).toString();
const r = await window.__aweReq('POST', '/aweme/v1/web/commit/follow/user/?' + window.__aweQ({}), body, { 'x-secsdk-csrf-token': 'DOWNGRADE' });
const d = window.__aweParse(r.t) || {};
return JSON.stringify({ status: r.s, statusCode: typeof d.status_code === 'number' ? d.status_code : null, msg: d.status_msg || '' });
''';

  static const String _commentDiggJS = r'''
await window.__aweSdkReady(6000);
const P = { cid: __a.cid, aweme_id: __a.id, digg_type: __a.type, channel_id: '0', app_name: 'aweme', item_type: '0' };
const r = await window.__aweReq('POST', '/aweme/v1/web/comment/digg?' + window.__aweQ(P), new URLSearchParams(P).toString());
const d = window.__aweParse(r.t) || {};
return JSON.stringify({ status: r.s, statusCode: typeof d.status_code === 'number' ? d.status_code : null, msg: d.status_msg || '' });
''';

  static const String _commentPublishJS = r'''
const ok = await window.__aweSdkReady(6000);
if (!ok) return JSON.stringify({ status: 403, statusCode: null, msg: '签名页尚未就绪' });
const body = new URLSearchParams({ aweme_id: __a.id, text: __a.text, text_extra: '[]', one_level_comment_rank: '-1', comment_send_celltime: '1200' });
const r = await window.__aweReq('POST', '/aweme/v1/web/comment/publish?' + window.__aweQ({}), body.toString(), { 'x-secsdk-csrf-token': 'DOWNGRADE' });
const d = window.__aweParse(r.t) || {};
return JSON.stringify({ status: r.s, statusCode: typeof d.status_code === 'number' ? d.status_code : null, msg: d.status_msg || '' });
''';

  static const String _hotJS = r'''
const r = await window.__aweReq('GET', '/aweme/v1/web/hot/search/list/?' + window.__aweQ({ detail_list: '1', source: '6', board_type: __a.type, board_sub_type: __a.sub }));
const d = window.__aweParse(r.t) || {};
const wl = ((d.data || {}).word_list) || [];
return JSON.stringify(wl.filter(w => w && w.word).map(w => ({ word: w.word, hot: w.hot_value || 0, pos: w.position ?? null })));
''';

  static const String _watchJS = r'''
await window.__aweReq('POST', '/aweme/v2/web/aweme/stats/?' + window.__aweQ({}),
  new URLSearchParams({ aweme_type: __a.type, item_id: __a.id, source: '0', play_delta: '1' }).toString());
if (__a.author) {
  await window.__aweReq('POST', '/aweme/v1/web/history/write/?' + window.__aweQ({}),
    new URLSearchParams({ aweme_id: __a.id, author_id: __a.author, pre_item_seen: __a.seen, pre_item_id: __a.pre }).toString());
}
return '{}';
''';
}
