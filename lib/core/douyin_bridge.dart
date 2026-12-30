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
  factory ActionResult.failed(String msg) =>
      ActionResult(ActionStatus.failed, msg);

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

  // ---------------------------------------------------------------------------
  // 1:1 补齐 AweCore 搜索 / 个人主页分页 / 评论进阶 / 弹幕真实接口
  // ---------------------------------------------------------------------------

  static String _fmtCount(num? v) {
    final n = (v ?? 0).toInt();
    if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
    return '$n';
  }

  /// 搜索联想词：GET /aweme/v1/web/search/sug/
  Future<List<String>> fetchSearchSug(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final raw = await _callJs(_searchSugJS, {'kw': kw});
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
  }

  /// 综合搜索：GET /aweme/v1/web/general/search/single/
  Future<({List<Post> items, String cursor, bool hasMore})> searchGeneral(
    String keyword, {
    String cursor = '0',
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return (items: const <Post>[], cursor: '0', hasMore: false);
    final raw = await _callJs(_searchGeneralJS, {'kw': kw, 'cursor': cursor});
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final rawItems = (map['items'] as List<dynamic>?) ?? const [];
    final posts = <Post>[];
    for (final it in rawItems) {
      if (it is Map<String, dynamic>) {
        final parsed = _parseSimplePost(it);
        if (parsed != null) posts.add(parsed);
      }
    }
    return (
      items: posts,
      cursor: (map['cursor'] ?? '0').toString(),
      hasMore: map['hasMore'] == true,
    );
  }

  /// 楼中楼回复列表：GET /aweme/v1/web/comment/list/reply/
  Future<CommentPage> fetchCommentReplies(
    String awemeId,
    String commentId, {
    String cursor = '0',
  }) async {
    final raw = await _callJs(_commentReplyJS, {
      'id': awemeId,
      'cid': commentId,
      'cursor': cursor,
    });
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final items = ((map['comments'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(
          (c) => CommentItem(
            id: (c['cid'] ?? '').toString(),
            name: (c['user'] ?? '').toString(),
            avatarUrl: (c['avatar'] as String?)?.isNotEmpty == true
                ? c['avatar'] as String
                : null,
            text: (c['text'] ?? '').toString(),
            time: (c['time'] as num?)?.toInt() ?? 0,
            digg: (c['digg'] as num?)?.toInt() ?? 0,
            userDigged: c['digged'] == true,
            replies: 0,
            replyToName: c['replyToName']?.toString(),
            uid: c['uid']?.toString(),
          ),
        )
        .toList();
    return CommentPage(
      items: items,
      total: (map['total'] as num?)?.toInt() ?? items.length,
      cursor: (map['cursor'] as num?)?.toInt() ?? 0,
      hasMore: map['hasMore'] == true,
    );
  }

  /// 删除自己的评论：POST /aweme/v1/web/comment/delete
  Future<ActionResult> deleteComment(String cid) async {
    final raw = await _callJs(_commentDeleteJS, {'cid': cid});
    return _evaluateAction(raw, '删除评论');
  }

  /// 评论发图 ImageX 临时上传凭证：GET /aweme/v1/web/comment/upload/auth/
  Future<Map<String, dynamic>> fetchCommentUploadAuth() async {
    final raw = await _callJs(_commentUploadAuthJS, const {});
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  /// @ 好友列表：GET /aweme/v1/web/familiar/atlist/
  Future<List<({String name, String secUid, String? avatar})>> fetchAtList({
    String cursor = '0',
  }) async {
    final raw = await _callJs(_atListJS, {'cursor': cursor});
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(
          (m) => (
            name: (m['name'] ?? '').toString(),
            secUid: (m['secUid'] ?? '').toString(),
            avatar: (m['avatar'] as String?)?.isNotEmpty == true
                ? m['avatar'] as String
                : null,
          ),
        )
        .where((e) => e.name.isNotEmpty)
        .toList();
  }

  /// 真实弹幕流：GET /aweme/v1/web/danmaku/get_v2/
  Future<List<({String id, String text, double offsetSec})>> fetchDanmaku(
    String awemeId, {
    int durationMs = 60000,
  }) async {
    final raw = await _callJs(_danmakuGetJS, {
      'id': awemeId,
      'dur': '${durationMs <= 0 ? 60000 : durationMs}',
    });
    final decoded = jsonDecode(raw);
    List<dynamic> list;
    if (decoded is Map<String, dynamic>) {
      final status = (decoded['status'] as num?)?.toInt() ?? 0;
      if (status != 200) {
        throw Exception('弹幕加载失败（HTTP $status）');
      }
      list = (decoded['items'] as List<dynamic>?) ?? const [];
    } else if (decoded is List<dynamic>) {
      list = decoded;
    } else {
      throw Exception('弹幕响应格式异常');
    }
    return list
        .whereType<Map<String, dynamic>>()
        .map(
          (m) => (
            id: (m['id'] ?? '').toString(),
            text: (m['text'] ?? '').toString(),
            offsetSec: ((m['offset'] as num?)?.toDouble() ?? double.tryParse('${m['offset']}') ?? 0) / 1000.0,
          ),
        )
        .where((e) => e.text.isNotEmpty)
        .toList();
  }

  /// 发送弹幕：POST /aweme/v1/web/danmaku/post_v2/
  Future<ActionResult> postDanmaku(
    String awemeId, {
    required int offsetMs,
    required String text,
  }) async {
    final raw = await _callJs(_danmakuPostJS, {
      'id': awemeId,
      'offset': '$offsetMs',
      'text': text,
    });
    return _evaluateAction(raw, '发送弹幕');
  }

  /// 个人主页分页：post / favorite / collection / history / watchlater / follow
  Future<({List<Post> items, String cursor, bool hasMore})> fetchPagedFeedList(
    String kind, {
    String secUid = '',
    String cursor = '0',
  }) async {
    final raw = await _callJs(_pagedListJS, {
      'kind': kind,
      'sec': secUid,
      'cursor': cursor,
    });
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final rawItems = (map['items'] as List<dynamic>?) ?? const [];
    final posts = <Post>[];
    for (final it in rawItems) {
      if (it is Map<String, dynamic>) {
        final parsed = _parseSimplePost(it);
        if (parsed != null) posts.add(parsed);
      }
    }
    return (
      items: posts,
      cursor: (map['cursor'] ?? '0').toString(),
      hasMore: map['hasMore'] == true,
    );
  }

  Post? _parseSimplePost(Map<String, dynamic> m) {
    final id = (m['id'] ?? '').toString();
    if (id.isEmpty) return null;
    final authorName = (m['author'] ?? '抖音用户').toString();
    final avatar = (m['avatar'] as String?)?.isNotEmpty == true
        ? m['avatar'] as String
        : null;
    final cover = (m['cover'] as String?)?.isNotEmpty == true
        ? m['cover'] as String
        : null;
    final video = (m['video'] as String?)?.isNotEmpty == true
        ? m['video'] as String
        : null;
    final uidRaw = (m['uid'] ?? '').toString().trim();
    final secUidRaw = (m['secUid'] ?? '').toString().trim();
    final mw = (m['width'] as num?)?.toDouble() ?? 0;
    final mh = (m['height'] as num?)?.toDouble() ?? 0;
    final double aspect;
    if (mw > 0 && mh > 0) {
      aspect = mw / mh;
    } else if (m['aspect'] is num && (m['aspect'] as num) > 0) {
      aspect = (m['aspect'] as num).toDouble();
    } else {
      aspect = 0.5625;
    }
    return Post(
      id: id,
      words: (m['desc'] ?? '').toString(),
      author: Author(
        id: secUidRaw.isNotEmpty
            ? secUidRaw
            : (uidRaw.isNotEmpty ? uidRaw : authorName),
        name: authorName,
        uid: uidRaw.isEmpty ? null : uidRaw,
        avatarUrl: avatar,
      ),
      likesLabel: _fmtCount(m['likes'] as num?),
      commentsLabel: _fmtCount(m['comments'] as num?),
      collectsLabel: _fmtCount(m['collects'] as num?),
      sharesLabel: _fmtCount(m['shares'] as num?),
      durationSeconds: ((m['dur'] as num?)?.toInt() ?? 0) ~/ 1000,
      aspect: aspect,
      isGallery: video == null,
      coverUrl: cover,
      videoUrl: video,
      isReal: true,
      gradient: const [Color(0xFF1F2433), Color(0xFF14161F)],
    );
  }

  static const String _searchSugJS = r'''
const r = await window.__aweReq('GET', '/aweme/v1/web/search/sug/?' + window.__aweQ({ keyword: __a.kw, source: 'aweme_video_web', from_group_id: '' }));
const d = window.__aweParse(r.t) || {};
const list = (d.sug_list || []).map(x => x && x.content).filter(Boolean);
return JSON.stringify(list);
''';

  static const String _searchGeneralJS = r'''
const r = await window.__aweReq('GET', '/aweme/v1/web/general/search/single/?' + window.__aweQ({
  search_channel: 'aweme_general', keyword: __a.kw, search_source: 'normal_search', offset: __a.cursor, count: '15'
}));
const d = window.__aweParse(r.t) || {};
const mapAweme = (a) => {
  if (!a || !a.aweme_id) return null;
  const st = a.statistics || {}, au = a.author || {}, v = a.video || {};
  const cv = ((v.origin_cover || v.cover || {}).url_list || [])[0] || '';
  // 对齐 mapA：直连 CDN 易 403，优先 /aweme/v1/play/ 重定向地址
  const urls = ((v.play_addr || {}).url_list || []);
  const play = urls.find(u => u.includes('/aweme/v1/play/')) || urls[0] || '';
  const av = ((au.avatar_thumb || {}).url_list || [])[0] || '';
  return { id: a.aweme_id, desc: a.desc || '', author: au.nickname || '', uid: au.uid ? String(au.uid) : '', secUid: au.sec_uid || '',
    avatar: av, cover: cv, video: play, dur: v.duration || 0,
    likes: st.digg_count || 0, comments: st.comment_count || 0, collects: st.collect_count || 0, shares: st.share_count || 0 };
};
const items = (d.data || []).map(x => mapAweme(x && x.aweme_info)).filter(Boolean);
return JSON.stringify({ items, cursor: String(d.cursor ?? '0'), hasMore: !!d.has_more });
''';

  static const String _commentReplyJS = r'''
const r = await window.__aweReq('GET', '/aweme/v1/web/comment/list/reply/?' + window.__aweQ({
  item_id: __a.id, comment_id: __a.cid, cut_version: '1', cursor: __a.cursor, count: '10', item_type: '0'
}));
const d = window.__aweParse(r.t) || {};
const comments = (d.comments || []).filter(Boolean).map(c => ({
  cid: c.cid || '',
  user: (c.user || {}).nickname || '',
  avatar: (((c.user || {}).avatar_thumb || {}).url_list || [])[0] || '',
  text: c.text || '',
  time: c.create_time || 0,
  digg: c.digg_count || 0,
  digged: !!c.user_digged,
  uid: (c.user && c.user.uid) ? String(c.user.uid) : null,
  replyToName: c.reply_to_username || null,
}));
return JSON.stringify({ comments, total: d.total || comments.length, cursor: d.cursor || 0, hasMore: !!d.has_more });
''';

  static const String _commentDeleteJS = r'''
await window.__aweSdkReady(6000);
const r = await window.__aweReq('POST', '/aweme/v1/web/comment/delete?' + window.__aweQ({ cid: __a.cid, channel_id: '0', app_name: 'aweme' }), '', { 'x-secsdk-csrf-token': 'DOWNGRADE' });
const d = window.__aweParse(r.t) || {};
return JSON.stringify({ status: r.s, statusCode: typeof d.status_code === 'number' ? d.status_code : null, msg: d.status_msg || '' });
''';

  static const String _commentUploadAuthJS = r'''
const r = await window.__aweReq('GET', '/aweme/v1/web/comment/upload/auth/?' + window.__aweQ({ content_type: '0' }));
const d = window.__aweParse(r.t) || {};
return JSON.stringify({ status: r.s, statusCode: d.status_code ?? null, msg: d.status_msg || '', auth: d.auth || null });
''';

  static const String _atListJS = r'''
const r = await window.__aweReq('GET', '/aweme/v1/web/familiar/atlist/?' + window.__aweQ({ count: '20', cursor: __a.cursor, scene: 'comment' }));
const d = window.__aweParse(r.t) || {};
const users = (d.user_list || []).filter(Boolean).map(u => ({
  name: u.nickname || '', secUid: u.sec_uid || '', avatar: ((u.avatar_thumb || {}).url_list || [])[0] || ''
}));
return JSON.stringify(users);
''';

  static const String _danmakuGetJS = r'''
await window.__aweSdkReady(6000);
const r = await window.__aweReq('GET', '/aweme/v1/web/danmaku/get_v2/?' + window.__aweQ({
  app_name: 'aweme', format: 'json', group_id: __a.id, item_id: __a.id, start_time: '0', end_time: __a.dur, duration: __a.dur
}));
const d = window.__aweParse(r.t);
if (!d) return JSON.stringify({ status: r.s === 200 ? 403 : r.s, items: [] });
const list = (d.danmaku_list || []).filter(Boolean).map(x => ({
  id: String(x.danmaku_id || x.id || ''), text: x.text || '', offset: Number(x.offset_time) || 0
}));
return JSON.stringify({ status: r.s, items: list });
''';

  static const String _danmakuPostJS = r'''
await window.__aweSdkReady(6000);
const r = await window.__aweReq('POST', '/aweme/v1/web/danmaku/post_v2/?' + window.__aweQ({
  item_id: __a.id, offset_time: __a.offset, text: __a.text, user_id: '', enter_from: 'video_detail', previous_page: 'video_detail'
}), '', { 'x-secsdk-csrf-token': 'DOWNGRADE' });
const d = window.__aweParse(r.t) || {};
return JSON.stringify({ status: r.s, statusCode: typeof d.status_code === 'number' ? d.status_code : null, msg: d.status_msg || '' });
''';

  static const String _pagedListJS = r'''
let r;
if (__a.kind === 'post') {
  r = await window.__aweReq('GET', '/aweme/v1/web/aweme/post/?' + window.__aweQ({ sec_user_id: __a.sec, max_cursor: __a.cursor, count: '18', cut_version: '1' }));
} else if (__a.kind === 'favorite') {
  r = await window.__aweReq('GET', '/aweme/v1/web/aweme/favorite/?' + window.__aweQ({ sec_user_id: __a.sec, max_cursor: __a.cursor, min_cursor: '0', count: '18', cut_version: '1' }));
} else if (__a.kind === 'collection') {
  r = await window.__aweReq('POST', '/aweme/v1/web/aweme/listcollection/?' + window.__aweQ({ cursor: __a.cursor, count: '18' }), 'count=18&cursor=' + __a.cursor);
} else if (__a.kind === 'history') {
  r = await window.__aweReq('GET', '/aweme/v1/web/history/read/?' + window.__aweQ({ max_cursor: __a.cursor, count: '20' }));
} else if (__a.kind === 'watchlater') {
  r = await window.__aweReq('GET', '/aweme/v1/web/watchlater/list/?' + window.__aweQ({ cursor: __a.cursor, count: '20', offset: __a.cursor }));
} else {
  r = await window.__aweReq('GET', '/aweme/v1/web/follow/feed/?' + window.__aweQ({ cursor: __a.cursor, level: '1', count: '20', pull_type: __a.cursor === '0' ? '0' : '2' }));
}
const d = window.__aweParse(r.t) || {};
const list = (d.aweme_list || d.items || []).filter(Boolean).map(a => {
  const st = a.statistics || {}, au = a.author || {}, v = a.video || {};
  const urls = ((v.play_addr || {}).url_list || []);
  return { id: a.aweme_id || '', desc: a.desc || '', author: au.nickname || '', uid: au.uid ? String(au.uid) : '', secUid: au.sec_uid || '',
    avatar: ((au.avatar_thumb || {}).url_list || [])[0] || '',
    cover: ((v.origin_cover || v.cover || {}).url_list || [])[0] || '',
    video: urls.find(u => u.includes('/aweme/v1/play/')) || urls[0] || '',
    dur: v.duration || 0,
    likes: st.digg_count || 0, comments: st.comment_count || 0, collects: st.collect_count || 0, shares: st.share_count || 0 };
});
return JSON.stringify({ items: list, cursor: String(d.max_cursor ?? d.cursor ?? '0'), hasMore: d.has_more === true || d.has_more === 1 || d.has_more === '1' });
''';

  static const String _homeUrl = 'https://www.douyin.com/';
  static final int _installTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  late final WebViewController controller;
  final Map<String, Completer<String>> _pending = {};
  int _reqSeq = 0;
  bool _pageReady = false;
  bool _loggedIn = false;
  String? _selfUid;
  int _loginCheckEpoch = 0;

  bool get isReady => _pageReady;
  bool get isLoggedIn => _loggedIn;

  /// 当前登录用户的抖音 uid（由 profile/self 校验时带回；未登录为 null）。
  String? get selfUid => _selfUid;

  /// 等待隐藏签名页就绪（登录成功后刷新推荐流时用）
  Future<bool> waitReady({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (_pageReady) return true;
    final deadline = DateTime.now().add(timeout);
    while (!_pageReady && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    return _pageReady;
  }

  void _initController() {
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(AppFeed.userAgent)
      ..setBackgroundColor(const Color(0x00000000))
      ..addJavaScriptChannel('AweBridge', onMessageReceived: _onJsMessage)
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
    final wrapped =
        '''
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

    try {
      await controller.runJavaScript(wrapped);
      return await completer.future.timeout(timeout);
    } finally {
      _pending.remove(reqId);
    }
  }

  /// 本地 sessionid 只作为探测前置条件；最终登录态以抖音账户接口验证结果为准。
  /// 不读 document.cookie，因为 HttpOnly Cookie 对 JS 不可见。
  static const String _cookieDomain = 'https://www.douyin.com';

  Future<List<WebViewCookie>> _douyinCookies() async {
    final list = await WebViewCookieManager().getCookies(
      domain: Uri.parse(_cookieDomain),
    );
    return list
        .where((c) => c.value.isNotEmpty && c.domain.endsWith('douyin.com'))
        .toList();
  }

  /// 当前 cookie jar 里的 sessionid（没有登录返回 null）
  Future<String?> sessionId() async {
    for (final c in await _douyinCookies()) {
      if (c.name == 'sessionid' && c.value.isNotEmpty) return c.value;
    }
    return null;
  }

  /// 拼成请求头用的 Cookie 字符串（原生私信 IM 直连 imapi.douyin.com 鉴权用）。
  Future<String> cookieHeader() async {
    final cookies = await _douyinCookies();
    return cookies.map((c) => '${c.name}=${c.value}').join('; ');
  }

  /// 私信用户资料批量查询：POST /aweme/v1/web/im/user/info/
  /// 返回 uid / sec_uid / 昵称 / 头像 / 关注关系（同官方私信页 usersInfoStore）。
  Future<
    List<
      ({
        String uid,
        String sec,
        String name,
        String avatar,
        int? follow,
        int? follower,
      })
    >
  >
  fetchImUsers(List<String> secs) async {
    final list = secs.where((e) => e.isNotEmpty).toList();
    if (list.isEmpty) return const [];
    final raw = await _callJs(_imUserInfoJS, {'secs': list.join(',')});
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final users = map['users'];
    if (users is! List) return const [];
    return users
        .whereType<Map<String, dynamic>>()
        .map(
          (u) => (
            uid: (u['uid'] ?? '').toString(),
            sec: (u['sec'] ?? '').toString(),
            name: (u['name'] ?? '').toString(),
            avatar: (u['avatar'] ?? '').toString(),
            follow: (u['follow'] as num?)?.toInt(),
            follower: (u['follower'] as num?)?.toInt(),
          ),
        )
        .where((u) => u.uid.isNotEmpty)
        .toList();
  }

  /// 检测登录态：Cookie 只用于判断是否需要探测，最终以抖音账户接口返回的
  /// user 对象为准，避免过期 sessionid 残留导致误报已登录。
  Future<bool> checkLogin() async {
    final checkEpoch = ++_loginCheckEpoch;
    final String? session;
    try {
      session = await sessionId();
    } catch (_) {
      // Cookie 存储查询失败不等于用户已退出，保留上一次已验证状态。
      return _loggedIn;
    }
    if (checkEpoch != _loginCheckEpoch) return _loggedIn;

    var next = _loggedIn;
    if (session == null) {
      next = false;
      _selfUid = null;
    } else if (_pageReady) {
      try {
        final raw = await _callJs(
          _verifySessionJS,
          const {},
          timeout: const Duration(seconds: 10),
        );
        final result = jsonDecode(raw);
        if (result is Map<String, dynamic>) {
          next =
              result['httpStatus'] == 200 &&
              result['statusCode'] == 0 &&
              result['hasUser'] == true;
          final uid = (result['uid'] ?? '').toString();
          if (next && uid.isNotEmpty) _selfUid = uid;
          if (!next) _selfUid = null;
        }
      } catch (_) {
        // 网络/签名页暂时不可用时保留上一次已验证状态，不把临时故障误判为登出。
      }
    }
    // 较早发起的检查不能覆盖更新的登录/退出结果。
    if (checkEpoch != _loginCheckEpoch) return _loggedIn;
    if (next != _loggedIn) {
      _loggedIn = next;
      notifyListeners();
    }
    return _loggedIn;
  }

  /// 尝试退出抖音。服务端登出负责使 HttpOnly 会话失效；同源脚本只清理 JS 可见 Cookie。
  /// 不调用全局 clearCookies()，以免连带清除其他网站的 WebView 登录态。
  Future<void> clearCookiesAndLogout() async {
    // 使登出前尚未完成的校验失效，防止旧校验结果覆盖退出状态。
    _loginCheckEpoch++;
    await waitReady();
    if (_pageReady) {
      try {
        await _callJs(_logoutJS, const {}, timeout: const Duration(seconds: 8));
      } catch (_) {
        // 服务端登出失败时仍尝试清理可访问的同源会话 Cookie。
      }
      try {
        await controller.runJavaScript(_clearSessionCookiesJS);
      } catch (_) {
        // 页面可能已导航离开；不以全局清 Cookie 作为回退。
      }
    }
    _loginCheckEpoch++;
    _loggedIn = false;
    _selfUid = null;
    notifyListeners();
    try {
      await reload();
    } catch (_) {
      // WebView 暂时无法重载时仍保留本地退出状态。
    }
  }

  /// 推荐流分页：refresh_index 与 iOS DouyinBridge.refreshIndex 一致，
  /// 进程内单调递增（每次请求都 +1，下拉刷新也不重置回第 1 页），
  /// 否则每次刷新都拿到同一批首屏内容（翻来覆去就那些/偏中老年）。
  /// hasMore 由服务端返回。
  int _feedRefreshIndex = 0;

  Future<({List<Post> items, String cursor, bool hasMore})>
  fetchRecommendedFeedPage({String cursor = '0'}) async {
    final refresh = ++_feedRefreshIndex;
    final raw = await _callJs(_tabFeedJS, {
      'refresh': '$refresh',
      'install': '$_installTime',
      'pull': refresh <= 2 ? '0' : '2',
    });
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final status = (map['status'] as num?)?.toInt() ?? 0;
    if (status != 200) {
      throw Exception('推荐流请求失败（HTTP $status）');
    }
    final items = map['items'];
    final out = <Post>[];
    if (items is List) {
      for (final e in items) {
        if (e is Map<String, dynamic>) {
          // 对齐 iOS AweClient.recommended：广告直接去掉
          if (e['isAd'] == true) continue;
          final post = _parseBridgePost(e);
          if (post != null) out.add(post);
        }
      }
    }
    return (
      items: out,
      cursor: (map['cursor'] ?? '$refresh').toString(),
      hasMore: map['hasMore'] == true,
    );
  }

  /// 兼容旧调用方。
  Future<List<Post>> fetchRecommendedFeed() async =>
      (await fetchRecommendedFeedPage()).items;

  /// 关注流：GET /aweme/v1/web/follow/feed/（需要登录）
  Future<({List<Post> items, String cursor, bool hasMore})> fetchFollowingFeed({
    String cursor = '0',
  }) async {
    final raw = await _callJs(_pagedListJS, {
      'kind': 'follow',
      'sec': '',
      'cursor': cursor,
    });
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final rawItems = (map['items'] as List<dynamic>?) ?? const [];
    final posts = <Post>[];
    for (final it in rawItems) {
      if (it is Map<String, dynamic>) {
        final parsed = _parseSimplePost(it);
        if (parsed != null) posts.add(parsed);
      }
    }
    return (
      items: posts,
      cursor: (map['cursor'] ?? cursor).toString(),
      hasMore: map['hasMore'] == true,
    );
  }

  /// 真实评论列表：GET /aweme/v1/web/comment/list/（支持分页 cursor 与 insert_ids）
  Future<CommentPage> fetchComments(
    String awemeId, {
    int cursor = 0,
    String insertIds = '',
  }) async {
    final raw = await _callJs(_commentJS, {
      'id': awemeId,
      'cursor': '$cursor',
      if (insertIds.isNotEmpty) 'insertIds': insertIds,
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
        final imgs = <String>[];
        if (e['images'] is List) {
          for (final u in e['images'] as List) {
            final s = _https(u?.toString());
            if (s != null) imgs.add(s);
          }
        }
        final sticker = _https(e['sticker']?.toString());
        if (sticker != null) imgs.add(sticker);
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
            imageUrls: imgs,
            replyToName: e['replyToName']?.toString(),
            uid: e['uid']?.toString(),
            isAuthor: e['isAuthor'] == true,
          ),
        );
      }
    }
    final rawCursor = map['cursor'];
    final parsedCursor = rawCursor is num
        ? rawCursor.toInt()
        : int.tryParse('$rawCursor') ?? 0;
    final rawTotal = map['total'];
    final parsedTotal = rawTotal is num
        ? rawTotal.toInt()
        : int.tryParse('$rawTotal') ?? items.length;
    return CommentPage(
      items: items,
      cursor: parsedCursor,
      hasMore: map['hasMore'] == true || map['hasMore'] == 1 || map['hasMore'] == '1',
      total: parsedTotal > 0 ? parsedTotal : items.length,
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

  /// 真发表评论（POST /aweme/v1/web/comment/publish，携带 CSRF 降档头）
  /// 支持回复（replyId / replyToReplyId）与 ImageX 评论配图（image 字段来自上传结果）
  Future<ActionResult> publishComment(
    String awemeId,
    String text, {
    String replyId = '',
    String replyToReplyId = '',
    Map<String, dynamic>? image,
  }) async {
    final trimmed = text.trim();
    final hasImage = image != null;
    if (trimmed.isEmpty && !hasImage) {
      return ActionResult.failed('评论不能为空');
    }
    final raw = await _callJs(_commentPublishJS, {
      'id': awemeId,
      'text': trimmed,
      'reply': replyId.isEmpty ? '0' : replyId,
      'replyTo': replyToReplyId.isEmpty ? '0' : replyToReplyId,
      if (hasImage) ...{
        'imgUri': (image['uri'] ?? '').toString(),
        'imgW': '${image['width'] ?? 0}',
        'imgH': '${image['height'] ?? 0}',
        'imgFmt': (image['format'] ?? '').toString(),
      },
    });
    return _evaluateAction(raw, '发送评论');
  }

  /// 直播推荐房间：GET https://live.douyin.com/webcast/feed/
  /// 由签名页里的安全 SDK 自动补签名（与 iOS DouyinBridge.fetchLive 同一接口）
  Future<List<LiveRoom>> fetchLiveRooms({String maxTime = '0'}) async {
    final raw = await _callJs(_liveFeedJS, {'maxtime': maxTime});
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final status = (map['status'] as num?)?.toInt() ?? 0;
    if (status != 200) {
      throw Exception('直播列表请求失败（$status）');
    }
    final items = map['items'];
    final out = <LiveRoom>[];
    if (items is List) {
      for (final e in items) {
        if (e is Map<String, dynamic>) {
          final room = LiveRoom.fromMap(e);
          if (room.id.isNotEmpty) out.add(room);
        }
      }
    }
    return out;
  }

  /// 取单个直播间的播放地址：GET https://live.douyin.com/webcast/room/web/enter/
  Future<LiveRoom?> resolveLiveRoom(String webRid) async {
    if (webRid.isEmpty) return null;
    final raw = await _callJs(_liveRoomJS, {'rid': webRid});
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final items = map['items'];
    if (items is List &&
        items.isNotEmpty &&
        items.first is Map<String, dynamic>) {
      return LiveRoom.fromMap(items.first as Map<String, dynamic>);
    }
    return null;
  }

  /// 关注主播正在直播的房间（登录后）
  Future<List<LiveRoom>> fetchFollowedLiveRooms() async {
    final raw = await _callJs(_followLiveJS, const {});
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final items = map['items'];
    final out = <LiveRoom>[];
    if (items is List) {
      for (final e in items) {
        if (e is Map<String, dynamic>) {
          final room = LiveRoom.fromMap(e);
          if (room.id.isNotEmpty) out.add(room);
        }
      }
    }
    return out;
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
  Future<void> reportWatch(
    Post post, {
    String preId = '',
    bool preSeen = false,
  }) async {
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
    // 保留服务端真实宽高比（横屏 16:9 = 1.777），不再夹断：FeedCell.mediaSize 依赖它
    final aspect = (w > 0 && h > 0) ? (w / h) : 0.5625;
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
      durationSeconds: (a['duration'] is num)
          ? (a['duration'] as num).round().clamp(0, 36000)
          : 0,
      publishedLabel: _relativeTime((a['publishedAt'] as num?)?.toInt()),
      place: isGallery ? '图文' : '推荐',
      videoUrl: play,
      coverUrl: _https(a['cover']?.toString()),
      imageUrls: images,
      musicUrl: _https(a['musicURL']?.toString()),
      awemeType: (a['awemeType'] as num?)?.toInt() ?? 0,
      qualities: _parseBridgeQualities(a['gears']),
      userDigged: (a['userDigged'] as num?)?.toInt() == 1,
      isCollected: (a['isCollect'] as num?)?.toInt() == 1,
      isReal: true,
      liveRoom: a['live'] is Map<String, dynamic>
          ? LiveRoom.fromMap(a['live'] as Map<String, dynamic>)
          : null,
    );
  }

  List<VideoQuality> _parseBridgeQualities(dynamic raw) {
    if (raw is! List) return const [];
    final out = <VideoQuality>[];
    final seen = <String>{};
    for (final e in raw) {
      if (e is! Map) continue;
      final url = _https(e['url']?.toString());
      if (url == null) continue;
      final h = (e['h'] as num?)?.toInt() ?? 0;
      final name = (e['name'] ?? '').toString();
      final m = RegExp(r'(\d{3,4})').firstMatch(name);
      final title = m != null ? '${m.group(1)}P' : (h > 0 ? '${h}P' : '');
      if (title.isEmpty || !seen.add(title)) continue;
      out.add(VideoQuality(title: title, url: url));
    }
    out.sort((a, b) {
      int val(String s) =>
          int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      return val(b.title).compareTo(val(a.title));
    });
    return out;
  }

  static String? _https(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('https://')) return url;
    if (url.startsWith('http://')) {
      return url.replaceFirst('http://', 'https://');
    }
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
  // 对齐 iOS mapA：只保留能解的档（format=mp4 才有声音；末位 _2 是 ByteVC2，
  // Android/iOS 软解都会有声没画面；弱网档 adapt_lowest/lower ≤1080p 不放进清晰度列表）
  const decodable = r => !/_2$/.test(r.gear_name || '');
  const withAudio = r => (!r.format || r.format === 'mp4') && decodable(r);
  const resOf = r => { const pa = r.play_addr || {}; if (pa.width && pa.height) return Math.min(pa.width, pa.height);
    const m = /(?:^|_)(\d{3,4})_/.exec(r.gear_name || ''); return m ? +m[1] : (r.height || 0); };
  const weakGear = r => /adapt_lowest|lower/i.test(r.gear_name || '') && resOf(r) <= 1080;
  const playable = (v.bit_rate || []).filter(r => r && withAudio(r) && r.play_addr && r.play_addr.url_list && r.play_addr.url_list.length);
  const allURLs = [...urls, ...playable.flatMap(r => r.play_addr.url_list)];
  const anyRedirect = window.__awePickRedirect(allURLs);
  const def = window.__awePickPlay(urls);
  const gears = playable.filter(r => !weakGear(r)).map(r => ({
    name: r.gear_name || '', w: r.width || 0, h: r.height || 0, bit: r.bit_rate || 0,
    url: (((r.play_addr || {}).url_list || []).find(u => u.includes('/aweme/v1/play/')) || ((r.play_addr || {}).url_list || [])[0] || '')
  })).filter(g => g.url);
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
    gears,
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
// 对齐 tabFeedJS：直播卡片（cell_room）按原位置保留，广告只做标记不再直接丢
const mapLiveCard = a => {
  const rd = a.cell_room && (typeof a.cell_room.rawdata === 'string' ? window.__aweParse(a.cell_room.rawdata) : a.cell_room.rawdata);
  if (!rd || rd.status !== 2) return null;
  const o = rd.owner || {};
  const title = rd.title || a.desc || ((o.nickname || '') + ' 正在直播');
  const su = rd.stream_url || {};
  const on = !!rd.stream_orientation && rd.stream_orientation === 2 ? 0 : 1;
  return { id: 'live_' + String(rd.id_str || rd.id || a.aweme_id || ''), desc: title, width: on ? 1080 : 1920, height: on ? 1920 : 1080, duration: 0,
    play: null, cover: window.__aweFirst(rd.cover) || window.__aweFirst(o.avatar_large) || '', images: [],
    author: { name: o.nickname || '', avatar: window.__aweFirst(o.avatar_thumb), secUid: o.sec_uid || null, uid: o.id_str || (o.id ? String(o.id) : null) },
    stats: { digg: 0, comment: 0, collect: 0, share: 0 }, musicURL: null, userDigged: 0, isCollect: 0, awemeType: 101,
    live: { id: String(rd.id_str || rd.id || ''), webRid: String(a.cell_room && a.cell_room.web_rid || o.web_rid || rd.web_rid || ''),
      title, owner: o.nickname || '', avatar: window.__aweFirst(o.avatar_thumb), cover: window.__aweFirst(rd.cover) || window.__aweFirst(o.avatar_large) || '',
      viewers: (rd.stats && rd.stats.user_count_str) || rd.user_count_str || (rd.user_count ? String(rd.user_count) : ''),
      hls: su.hls_pull_url_map || {}, flv: compatibleLiveFLV(su), portrait: on === 1,
      ownerSec: o.sec_uid || null, ownerUID: o.id_str || (o.id ? String(o.id) : null),
      ownerFollow: (o.follow_info && o.follow_info.follow_status) || 0 } };
};
const items = (d.aweme_list || []).map(a => !a ? null
  : (a.cell_room ? mapLiveCard(a)
    : (a.video ? Object.assign(window.__aweMapA(a), (a.is_ads || a.raw_ad_data) ? { isAd: true } : {}) : null))
).filter(Boolean);
return JSON.stringify({ status: r.s, items, cursor: String(__a.refresh), hasMore: d.has_more === true || d.has_more === 1 || d.has_more === '1' });
''';

  static const String _commentJS = r'''
const P = Object.assign({}, window.__aweBase, { aweme_id: __a.id, cursor: __a.cursor, count: '20', item_type: '0', whale_cut_token: '', cut_version: '1', rcFT: '' });
if (__a.insertIds) P.insert_ids = __a.insertIds;
const r = await window.__aweReq('GET', '/aweme/v1/web/comment/list/?' + new URLSearchParams(P).toString());
const d = window.__aweParse(r.t);
if (!d) return JSON.stringify({ status: r.s, items: [], cursor: 0, hasMore: false, total: 0 });
const img = o => { const u = o && o.url_list && o.url_list[0]; return u || null; };
const items = (d.comments || []).map(c => ({
  id: String(c.cid || ''), text: c.text || '', name: (c.user && c.user.nickname) || '',
  avatar: c.user && window.__aweFirst(c.user.avatar_thumb),
  digg: c.digg_count || 0, time: c.create_time || 0, replies: c.reply_comment_total || 0,
  ip: c.ip_label || null, userDigged: c.user_digged ? 1 : 0,
  isAuthor: !!(c.user && c.user.uid && c.author && String(c.user.uid) === String(c.author.uid || '')),
  uid: c.user && c.user.uid ? String(c.user.uid) : null,
  replyToName: c.reply_to_username || null,
  images: (c.image_list || []).map(x => img(x.medium_url) || img(x.thumb_url) || img(x.crop_url) || img(x.origin_url) || img(x.origin_url)).filter(Boolean),
  sticker: c.sticker ? (img(c.sticker.static_url) || img(c.sticker.animate_url)) : null
})).filter(x => x.id);
return JSON.stringify({ status: r.s, items, cursor: Number(d.cursor) || 0, hasMore: d.has_more === true || d.has_more === 1 || d.has_more === '1', total: Number(d.total) || 0 });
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
const ck = n => { const c = document.cookie || ''; const m = c.match(new RegExp('(?:^|;\\s*)' + n + '=([^;]*)')); return m ? decodeURIComponent(m[1]) : ''; };
const fp = ck('s_v_web_id') || ck('verifyFp');
const ident = { msToken: ck('msToken'), webid: ck('webid'), verifyFp: fp, fp: fp };
const P = Object.assign({}, window.__aweQ({ app_name: 'aweme', enter_from: 'video_detail', previous_page: 'video_detail' }), ident);
const body = new URLSearchParams({ aweme_id: __a.id, text: __a.text, text_extra: '[]', one_level_comment_rank: '-1',
  paste_edit_method: 'non_paste', comment_send_celltime: '1200', comment_video_celltime: '1200' });
const reply = __a.reply || '0', replyTo = __a.replyTo || '0';
if (reply !== '0') { body.set('reply_id', reply); body.set('reply_to_reply_id', replyTo); }
if (__a.imgUri) { body.set('image_uri_list', __a.imgUri); body.set('image_widths', __a.imgW); body.set('image_heights', __a.imgH); body.set('image_formats', __a.imgFmt); }
const r = await window.__aweReq('POST', '/aweme/v1/web/comment/publish?' + new URLSearchParams(P).toString(), body.toString(), { 'x-secsdk-csrf-token': 'DOWNGRADE' });
const d = window.__aweParse(r.t) || {};
return JSON.stringify({ status: r.s, statusCode: typeof d.status_code === 'number' ? d.status_code : null, msg: d.status_msg || '' });
''';

  static const String _liveFeedJS = r'''
await window.__aweSdkReady(6000);
const P = { aid: '6383', app_name: 'douyin_web', live_id: '1', device_platform: 'web', language: 'zh-CN', enter_from: 'link_share',
  cookie_enabled: 'true', screen_width: '1440', screen_height: '900', browser_language: 'zh-CN', browser_platform: 'MacIntel',
  browser_name: 'Safari', browser_version: '26.0', os_name: 'Mac OS', os_version: '10.15.7', channel: 'channel_pc_web',
  request_tag_from: 'web', need_map: '1', liveid: '1', is_draw: '1', inner_from_drawer: '0', custom_count: '20',
  action: 'load_more', action_type: 'loadmore', enter_source: 'web_homepage_hot_web_live_card',
  source_key: 'web_homepage_hot_web_live_card', is_ssr: 'true', maxtime: String(__a.maxtime || '0') };
const r = await window.__aweReq('GET', 'https://live.douyin.com/webcast/feed/?' + new URLSearchParams(P).toString());
const d = window.__aweParse(r.t);
if (!d || !Array.isArray(d.data)) return JSON.stringify({ status: r.s === 200 ? 403 : r.s, items: [], http: r.s });
const compatFLV = su => {
  const out = {}; const src = su.flv_pull_url || {};
  for (const k of Object.keys(src)) { const u = src[k] || ''; if (/\.flv($|\?)/i.test(u) || /h264/i.test(u)) out[k] = u; }
  return out;
};
const items = d.data.filter(it => it && it.type === 1 && it.data && it.data.stream_url).map(it => {
  const room = it.data, su = room.stream_url || {}, o = room.owner || {};
  return { id: String(room.id_str || room.id), webRid: String(it.web_rid || o.web_rid || ''),
    title: room.title || '', owner: o.nickname || '', avatar: window.__aweFirst(o.avatar_thumb), cover: window.__aweFirst(room.cover),
    ownerSec: o.sec_uid || null, ownerUID: o.id_str || (o.id ? String(o.id) : null),
    ownerFollow: (o.follow_info && o.follow_info.follow_status) || 0,
    viewers: (room.stats && room.stats.user_count_str) || room.user_count_str || '',
    hls: su.hls_pull_url_map || {}, flv: compatFLV(su), portrait: su.stream_orientation !== 2, def: su.default_resolution || null };
}).filter(x => x.id && (Object.keys(x.hls).length > 0 || Object.keys(x.flv).length > 0));
return JSON.stringify({ status: r.s, items, http: r.s });
''';

  static const String _liveRoomJS = r'''
await window.__aweSdkReady(6000);
const W = { aid: '6383', app_name: 'douyin_web', live_id: '1', device_platform: 'web', language: 'zh-CN', cookie_enabled: 'true',
  screen_width: '1440', screen_height: '900', browser_language: 'zh-CN', browser_platform: 'MacIntel', browser_name: 'Safari',
  browser_version: '26.0', channel: 'channel_pc_web' };
const r = await window.__aweReq('GET', 'https://live.douyin.com/webcast/room/web/enter/?' + new URLSearchParams(Object.assign({}, W, { enter_from: 'web_live', enter_source: '', web_rid: __a.rid })).toString());
const d = window.__aweParse(r.t);
if (!d) return JSON.stringify({ status: r.s === 200 ? 403 : r.s, items: [] });
if (d.status_code) return JSON.stringify({ status: 401, items: [] });
const rm = d.data && d.data.data && d.data.data[0];
if (!rm || rm.status !== 2) return JSON.stringify({ status: 200, items: [] });
const su = rm.stream_url || {}, o = rm.owner || {};
const src = su.flv_pull_url || {}; const flv = {};
for (const k of Object.keys(src)) { const u = src[k] || ''; if (/\.flv($|\?)/i.test(u) || /h264/i.test(u)) flv[k] = u; }
const x = { id: String(rm.id_str || rm.id || ''), webRid: String(__a.rid || o.web_rid || ''), title: rm.title || '',
  owner: o.nickname || '', avatar: window.__aweFirst(o.avatar_thumb), cover: window.__aweFirst(rm.cover),
  ownerSec: o.sec_uid || null, ownerUID: o.id_str || (o.id ? String(o.id) : null),
  ownerFollow: (o.follow_info && o.follow_info.follow_status) || 0,
  viewers: (rm.stats && rm.stats.user_count_str) || rm.user_count_str || '',
  hls: su.hls_pull_url_map || {}, flv, portrait: su.stream_orientation !== 2, def: su.default_resolution || null };
return JSON.stringify({ status: 200, items: (Object.keys(x.hls).length || Object.keys(x.flv).length) ? [x] : [] });
''';

  static const String _followLiveJS = r'''
await window.__aweSdkReady(6000);
const W = { aid: '6383', app_name: 'douyin_web', live_id: '1', device_platform: 'web', language: 'zh-CN', cookie_enabled: 'true',
  screen_width: '1440', screen_height: '900', browser_language: 'zh-CN', browser_platform: 'MacIntel', browser_name: 'Safari',
  browser_version: '26.0', channel: 'channel_pc_web' };
const r = await window.__aweReq('GET', 'https://live.douyin.com/webcast/web/feed/follow/?' + new URLSearchParams(Object.assign({}, W, { enter_from: 'web_homepage_follow', scene: 'aweme_pc_follow_top' })).toString());
const d = window.__aweParse(r.t);
if (!d) return JSON.stringify({ status: r.s === 200 ? 403 : r.s, items: [] });
if (d.status_code) return JSON.stringify({ status: 401, items: [] });
const arr = Array.isArray(d.data) ? d.data : ((d.data && d.data.data) || []);
const items = [];
for (const e of arr.slice(0, 30)) {
  const room = e.room || e.data || e, su = room.stream_url || {}, o = room.owner || {};
  const id = String(room.id_str || room.id || '');
  if (!id) continue;
  items.push({ id, webRid: String(e.web_rid || room.web_rid || o.web_rid || ''), title: room.title || '',
    owner: o.nickname || '', avatar: window.__aweFirst(o.avatar_thumb), cover: window.__aweFirst(room.cover),
    ownerSec: o.sec_uid || null, ownerUID: o.id_str || (o.id ? String(o.id) : null),
    ownerFollow: (o.follow_info && o.follow_info.follow_status) || 1,
    viewers: (room.stats && room.stats.user_count_str) || room.user_count_str || '',
    hls: su.hls_pull_url_map || {}, flv: {}, portrait: su.stream_orientation !== 2 });
}
return JSON.stringify({ status: 200, items });
''';

  static const String _imUserInfoJS = r'''
const ids = String(__a.secs || '').split(',').filter(Boolean);
const body = 'sec_user_ids=' + encodeURIComponent(JSON.stringify(ids));
const r = await window.__aweReq('POST', '/aweme/v1/web/im/user/info/?' + window.__aweQ({ version_code: '170400' }), body,
  { 'content-type': 'application/x-www-form-urlencoded; charset=UTF-8' });
const d = window.__aweParse(r.t) || {};
const list = Array.isArray(d.data) ? d.data : [];
const users = list.map(u => ({
  uid: String(u.uid || u.user_id || ''),
  sec: u.sec_uid || '',
  name: u.remark_name || u.nickname || '',
  avatar: window.__aweFirst(u.avatar_thumb || u.avatar_small || u.avatar_medium),
  follow: typeof u.follow_status === 'number' ? u.follow_status : null,
  follower: typeof u.follower_status === 'number' ? u.follower_status : null
})).filter(u => u.uid);
return JSON.stringify({ status: r.s, users, msg: d.status_msg || null });
''';

  static const String _hotJS = r'''
const r = await window.__aweReq('GET', '/aweme/v1/web/hot/search/list/?' + window.__aweQ({ detail_list: '1', source: '6', board_type: __a.type, board_sub_type: __a.sub }));
const d = window.__aweParse(r.t) || {};
const wl = ((d.data || {}).word_list) || [];
return JSON.stringify(wl.filter(w => w && w.word).map(w => ({ word: w.word, hot: w.hot_value || 0, pos: w.position ?? null })));
''';

  static const String _verifySessionJS = r'''
const r = await window.__aweReq('GET', '/aweme/v1/web/user/profile/self/?' + window.__aweQ({ aid: '6383' }));
const d = window.__aweParse(r.t) || {};
const u = (d.user && typeof d.user === 'object') ? d.user : null;
return JSON.stringify({ httpStatus: r.s, statusCode: d.status_code ?? null, hasUser: !!u, uid: u ? String(u.uid || u.id_str || '') : '' });
''';

  static const String _clearSessionCookiesJS = r'''
const names = ['sessionid','sessionid_ss','sid_tt','sid_guard','sid_ucp_v1','ssid_ucp_v1','uid_tt','uid_tt_ss','passport_auth_info','passport_auth_status','passport_auth_status_ss','passport_csrf_token','passport_csrf_token_default','odin_tt_login'];
for (const name of names) {
  document.cookie = name + '=; Max-Age=0; path=/; domain=.douyin.com';
  document.cookie = name + '=; Max-Age=0; path=/; domain=douyin.com';
  document.cookie = name + '=; Max-Age=0; path=/';
}
return '{}';
''';

  static const String _logoutJS = r'''
const r = await window.__aweReq('GET', '/passport/web/logout/?aid=6383&account_sdk_source=web&language=zh', null, {});
return JSON.stringify({ status: r.s });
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
