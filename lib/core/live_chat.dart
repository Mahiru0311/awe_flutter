// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app/models.dart';
import 'app_feed.dart';
import 'live_im.dart';


enum LiveSpeaking { loading, ready, needsLogin, unavailable }

class _LiveRawFrame {
  const _LiveRawFrame({
    required this.base64,
    required this.kind,
    required this.visit,
    required this.roomId,
  });

  final String base64;
  final String kind;
  final int visit;
  final String roomId;
}

class _LiveParsedFrame {
  const _LiveParsedFrame({
    required this.visit,
    required this.roomId,
    required this.result,
  });

  final int visit;
  final String roomId;
  final LiveParseResult result;
}

/// Base64 解码、GZIP 和 Protobuf 都在 worker isolate 中完成，避免直播高峰时
/// 抢占 UI isolate 的帧预算。批量解析同时保留帧顺序与房间访问标识。
List<_LiveParsedFrame> _parseLiveFrameBatch(List<_LiveRawFrame> frames) {
  final out = <_LiveParsedFrame>[];
  for (final frame in frames) {
    try {
      final bytes = base64Decode(frame.base64);
      final result = LiveImParser.parseFrame(bytes, frame.kind);
      out.add(
        _LiveParsedFrame(
          visit: frame.visit,
          roomId: frame.roomId,
          result: result,
        ),
      );
    } catch (_) {
      // 单个损坏帧不影响同一批次的其他帧。
    }
  }
  return out;
}

class LiveChatMessage {
  LiveChatMessage({
    required this.id,
    required this.kind,
    required this.name,
    required this.text,
    this.image,
    this.count = 0,
    this.badges = const [],
  });

  factory LiveChatMessage.fromEvent(LiveImEvent e) => LiveChatMessage(
    id: e.id,
    kind: e.kind,
    name: e.user,
    text: e.text,
    image: e.image,
    count: e.count,
    badges: e.badges.length > 2 ? e.badges.sublist(0, 2) : e.badges,
  );

  final String id;
  final String kind; // chat / emoji / gift / notice
  final String name;
  final String text;
  final String? image;
  final int count;
  final List<LiveBadge> badges;
}

String _newLiveBridgeToken() {
  final random = math.Random.secure();
  return base64UrlEncode(List<int>.generate(24, (_) => random.nextInt(256)));
}

/// 直播间实时弹幕与发言：1:1 移植 AweCore/Public/LiveChat.swift。
/// 后台开一个隐藏的官方直播间网页，由它自己连弹幕服务器并补签名；
/// 我们只截网页收到的原始 WebSocket / im/fetch 帧，解出弹幕、礼物、进场、点赞与在线人数。
/// 发言和点赞也走官网页面里的官方入口，避免接口被抖音判为异常登录。
class LiveChatController extends ChangeNotifier {
  LiveChatController() : _bridgeToken = _newLiveBridgeToken() {
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(AppFeed.userAgent)
      ..setBackgroundColor(const Color(0x00000000))
      ..addJavaScriptChannel('AweLiveIM', onMessageReceived: _onChannelMessage)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (_isAllowedRoomUrl(url)) unawaited(_runHook());
          },
          onPageFinished: (url) async {
            if (_isAllowedRoomUrl(url)) await _runHook();
          },
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            if (uri == null) return NavigationDecision.prevent;
            if (uri.scheme == 'about' && uri.path == 'blank') {
              return NavigationDecision.navigate;
            }
            final host = uri.host.toLowerCase();
            final trustedHost = host == 'douyin.com' || host.endsWith('.douyin.com');
            // JavaScriptChannel 同样可被子 frame 访问；所有导航 frame 都限制为
            // HTTPS 抖音域名，避免第三方 iframe 伪造直播弹幕/发送回执。
            final allowed = uri.scheme == 'https' && trustedHost;
            return allowed ? NavigationDecision.navigate : NavigationDecision.prevent;
          },
          onWebResourceError: (_) {},
        ),
      );
  }

  late final WebViewController _controller;
  final String _bridgeToken;
  WebViewController get webController => _controller;

  final List<LiveChatMessage> _messages = [];
  List<LiveChatMessage> get messages => List.unmodifiable(_messages);
  LiveChatMessage? passing;
  int? online;
  int? likes;
  List<String> viewers = const [];
  LiveSpeaking speaking = LiveSpeaking.loading;
  String? speakingNote;
  bool hasEnded = false;
  bool isConnected = false;

  String? _roomId;
  String? _webRid;
  bool _hasRaw = false;
  int _beats = 0;
  int _lineNumber = 0;
  int _visit = 0;
  Timer? _pollTimer;
  Timer? _flushTimer;
  bool _polling = false;
  bool _disposed = false;
  final List<LiveImEvent> _list = [];
  final List<LiveImEvent> _pending = [];
  final List<_LiveRawFrame> _parseQueue = [];
  bool _parsing = false;
  LiveRoomStats _stats = const LiveRoomStats();
  Completer<Map<String, dynamic>?>? _sendCompleter;
  bool _liking = false;
  int _likeTaps = 0;
  int _likeVisit = -1;
  String? _likeRoomId;
  int _sendSequence = 0;
  int _activeSendId = 0;

  String _channelJS() => '''
const __aweBridgeToken = ${jsonEncode(_bridgeToken)};
const __aweChannel = (window.AweLiveIM && window.AweLiveIM.postMessage)
  ? window.AweLiveIM
  : (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.AweLiveIM);
const H = () => __aweChannel ? { postMessage(raw) {
  try {
    const payload = JSON.parse(raw);
    payload.__aweToken = __aweBridgeToken;
    __aweChannel.postMessage(JSON.stringify(payload));
  } catch (_) {}
} } : null;
''';

  /// 在页面最早时机注入：拦截 WebSocket / fetch / XHR，把 /webcast/im/(push|fetch)
  /// 的原始帧 base64 回传给原生通道。只取聊天，不需要页面渲染。
  static const String _hookJS = r'''
(() => {
  if (window.__ddImHook) return; window.__ddImHook = 1;
  __CHANNEL__
  const b64 = u => { let s = ''; for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode.apply(null, u.subarray(i, i + 0x8000)); return btoa(s); };
  const roomRid = () => location.pathname.split('/').filter(Boolean).pop() || '';
  const post = (k, buf, rid = roomRid()) => { try { const h = H(); if (h && buf && buf.byteLength) h.postMessage(JSON.stringify({ k, rid, b: b64(new Uint8Array(buf)) })); } catch (e) {} };
  const isIM = u => /webcast\/im\/(push|fetch)/.test(String(u || ''));
  const native = (fn, orig) => { try { Object.defineProperty(fn, 'toString', { value: () => Function.prototype.toString.call(orig) }); } catch (e) {} return fn; };
  try {
    const WS = window.WebSocket;
    const Hooked = native(function (url, protocols) {
      const ws = protocols === undefined ? new WS(url) : new WS(url, protocols);
      if (isIM(url)) {
        // WebSocket 的生命周期可能跨越页面切房；捕获创建时的 rid，不能用事件触发时的 location。
        const socketRid = roomRid();
        const state = k => { try { const h = H(); if (h) h.postMessage(JSON.stringify({ k, rid: socketRid })); } catch (e) {} };
        ws.addEventListener('open', () => state('open'));
        ws.addEventListener('close', () => state('close'));
        ws.addEventListener('error', () => state('error'));
        ws.addEventListener('message', ev => {
          const d = ev.data;
          if (d instanceof ArrayBuffer) post('ws', d, socketRid);
          else if (d && typeof d.arrayBuffer === 'function') d.arrayBuffer().then(b => post('ws', b, socketRid)).catch(() => {});
        });
      }
      return ws;
    }, WS);
    Hooked.prototype = WS.prototype;
    for (const k of ['CONNECTING', 'OPEN', 'CLOSING', 'CLOSED']) Hooked[k] = WS[k];
    window.WebSocket = Hooked;
  } catch (e) {}
  try {
    const f = window.fetch;
    window.fetch = native(function (input) {
      const p = f.apply(this, arguments);
      const rid = roomRid();
      try {
        const u = input && input.url ? input.url : input;
        if (/webcast\/im\/fetch/.test(String(u))) p.then(r => r.clone().arrayBuffer()).then(b => post('fetch', b, rid)).catch(() => {});
      } catch (e) {}
      return p;
    }, f);
  } catch (e) {}
  try {
    const P = XMLHttpRequest.prototype, open = P.open, send = P.send;
    P.open = native(function (m, u) { this.__ddIm = /webcast\/im\/fetch/.test(String(u)); this.__ddImRid = roomRid(); return open.apply(this, arguments); }, open);
    P.send = native(function () {
      if (this.__ddIm) this.addEventListener('load', () => { try { if (this.response instanceof ArrayBuffer) post('fetch', this.response, this.__ddImRid); } catch (e) {} });
      return send.apply(this, arguments);
    }, send);
  } catch (e) {}
})();
''';

  /// 隐藏页静音：不播放页面里的任何音视频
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

  /// 输入框状态：可用 / 要登录 / 被限制
  static const String _composerJS = r'''
(() => {
  const box = document.querySelector('[data-e2e="live-chatting"] [contenteditable="true"], textarea, [contenteditable="true"]');
  if (box && !box.disabled && !box.readOnly && box.getAttribute('aria-disabled') !== 'true') return { ready: true };
  const text = (document.body && document.body.innerText) || '';
  if (/需先登录|请先登录|登录后(?:才能|即可)/.test(text)) return { ready: false, wall: 'login' };
  const limit = text.match(/(?:已被?禁言|评论(?:已)?关闭|无法发言|发言已关闭)[^\n]{0,12}/);
  if (limit) return { ready: false, wall: 'limited', note: limit[0] };
  return { ready: false };
})()
''';

  /// 截不到原始数据时，退回读页面上的聊天文字
  static const String _linesJS = r'''
(() => {
  const items = [...document.querySelectorAll('[class*="chatroom___item"]')].filter(e => !e.parentElement.closest('[class*="chatroom___item"]'));
  const out = [];
  for (const it of items) {
    if (it.dataset.dd) continue;
    it.dataset.dd = '1';
    const t = (it.innerText || '').replace(/\s+/g, ' ').trim();
    if (!t || t.length > 120) continue;
    const i = t.search(/[：:]/);
    if (i > 0 && i < 24) out.push([t.slice(0, i).replace(/^.*?(\S+)$/, '$1').trim(), t.slice(i + 1).trim()]);
    else out.push(['', t]);
  }
  return out.slice(-30);
})()
''';

  /// 在官方编辑器里提交发言，等平台确认，不重试。结果通过通道回报。
  static const String _sendJS = r'''
(async () => {
  __CHANNEL__
  const roomRid = location.pathname.split('/').filter(Boolean).pop() || '';
  const expectedRid = __RID__;
  const sendId = __SEND_ID__;
  const report = r => { try { const h = H(); if (h) h.postMessage(JSON.stringify({ k: 'send', rid: roomRid, sid: sendId, r: r })); } catch (e) {} };
  if (roomRid !== expectedRid) return report({ state: 'stale-room', message: '直播间已切换，请重新发送' });
  try {
    const text = __TEXT__;
    const box = document.querySelector('[data-e2e="live-chatting"] [contenteditable="true"], textarea, [contenteditable="true"]');
    const hint = () => {
      const t = (document.body && document.body.innerText) || '';
      const m = t.match(/(?:需先登录|请先登录|登录后(?:才能|即可)发言|已被?禁言|评论(?:已)?关闭|完成验证|安全验证|验证码)[^\n]{0,10}/);
      return m ? m[0] : null;
    };
    const fail = (state, message) => { report({ state, message, hint: hint() }); };
    if (!box) return fail('loading', '评论区连接中，请等待输入框加载完成');
    if (box.disabled || box.readOnly || box.getAttribute('aria-disabled') === 'true') return fail('disabled', '直播间暂不能发言，请查看官网限制提示');
    if (window.__ddLiveSending) return fail('busy', '上一条直播发言仍在确认中，请勿重复提交');
    window.__ddLiveSending = true;
    let resolveAck, finished = false;
    const ack = new Promise(resolve => { resolveAck = resolve; });
    const finish = result => { if (!finished) { finished = true; resolveAck(result); } };
    const isChat = url => { try { return new URL(url, location.href).pathname.replace(/\/$/, '') === '/webcast/room/chat'; } catch { return false; } };
    const capture = (url, http, body) => {
      if (!isChat(url)) return;
      let d; try { d = JSON.parse(body); } catch { return; }
      const data = d.data || {}, messageID = data.msg_id_str || data.msg_id || data.id;
      if (http === 200 && d.status_code === 0 && messageID) {
        finish({ state: 'sent', code: 0, messageID: String(messageID) });
      } else if (typeof d.status_code === 'number' && d.status_code !== 0) {
        finish({ state: 'rejected', code: d.status_code, message: data.prompts || data.message || d.status_msg || '直播平台拒绝了发言' });
      }
    };
    const oldSend = XMLHttpRequest.prototype.send, oldFetch = window.fetch;
    function observeSend(...args) {
      this.addEventListener('load', () => { try { capture(this.responseURL, this.status, this.responseText); } catch {} }, { once: true });
      return oldSend.apply(this, args);
    }
    async function observeFetch(...args) {
      const r = await oldFetch.apply(this, args);
      if (isChat(r.url)) { try { capture(r.url, r.status, await r.clone().text()); } catch {} }
      return r;
    }
    XMLHttpRequest.prototype.send = observeSend;
    window.fetch = observeFetch;
    const timer = setTimeout(() => finish({ state: 'unconfirmed', message: '未收到直播平台确认，请先查看聊天记录，勿连续重发' }), 10000);
    try {
      box.focus();
      if (box.tagName === 'TEXTAREA') {
        Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(box, text);
        box.dispatchEvent(new InputEvent('input', { bubbles: true, data: text, inputType: 'insertText' }));
        box.dispatchEvent(new Event('change', { bubbles: true }));
      } else {
        const range = document.createRange(); range.selectNodeContents(box);
        const selection = getSelection(); selection.removeAllRanges(); selection.addRange(range);
        if (!document.execCommand('insertText', false, text)) return fail('compose-error', '官网编辑器未接受输入，内容已保留');
      }
      await new Promise(resolve => setTimeout(resolve, 300));
      const actual = (box.tagName === 'TEXTAREA' ? box.value : box.innerText) || '';
      const plain = s => s.replace(/\u200b/g, '').replace(/\[[^\[\]]{1,12}\]/g, '').replace(/\s+/g, '');
      if (plain(actual) !== plain(text)) return fail('compose-error', '官网输入内容未同步，已取消提交');
      const button = [...document.querySelectorAll('[class*="send"], button')].find(b => /发送/.test(b.innerText || '') || /send-btn|sendBtn|send_btn/i.test(String(b.className)));
      if (button && box.getAttribute('data-slate-editor') !== 'true') {
        if (button.disabled || button.getAttribute('aria-disabled') === 'true') return fail('disabled', '直播间暂不能发言，请查看官网限制提示');
        button.click();
      } else {
        for (const type of ['keydown', 'keypress', 'keyup']) box.dispatchEvent(new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, charCode: 13, bubbles: true, cancelable: true, composed: true }));
      }
      const result = await ack;
      report(result);
    } finally {
      clearTimeout(timer);
      if (XMLHttpRequest.prototype.send === observeSend) XMLHttpRequest.prototype.send = oldSend;
      if (window.fetch === observeFetch) window.fetch = oldFetch;
      window.__ddLiveSending = false;
    }
  } catch (e) {
    report({ state: 'error', message: String(e && e.message || e) });
  }
})();
''';

  /// 双击点赞：点官方点赞层（走官网签名），连点攒在一起发
  static const String _likeJS = r'''
(() => {
  const roomRid = location.pathname.split('/').filter(Boolean).pop() || '';
  if (roomRid !== __RID__) return 'stale-room';
  const layer = document.querySelector('#LikeLayout > div');
  if (!layer) return 'no-layer';
  const text = (document.body && document.body.innerText) || '';
  if (/登录后即可点赞|需先登录/.test(text)) return 'login';
  if (!window.__ddLikeHook) {
    window.__ddLikeHook = true; window.__ddLikeLog = [];
    const rec = (status, body) => { let code = -1; try { code = JSON.parse(body).status_code } catch (e) {} window.__ddLikeLog.push({ status, code }); };
    const open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (m, u) { this.__ddLike = /\/webcast\/room\/like\//.test(String(u)); return open.apply(this, arguments); };
    XMLHttpRequest.prototype.send = function () {
      if (this.__ddLike) this.addEventListener('loadend', () => { let b = ''; try { b = this.responseType === '' || this.responseType === 'text' ? this.responseText : '' } catch (e) {} rec(this.status, b); });
      return send.apply(this, arguments);
    };
    const f = window.fetch;
    window.fetch = function (u, i) {
      const p = f.apply(this, arguments);
      if (/\/webcast\/room\/like\//.test(String(u && u.url || u))) p.then(r => r.clone().text().then(b => rec(r.status, b))).catch(() => rec(-1, ''));
      return p;
    };
  }
  const r = layer.getBoundingClientRect();
  const click = () => layer.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, button: 0,
    clientX: r.x + r.width * (0.35 + Math.random() * 0.3), clientY: r.y + r.height * (0.35 + Math.random() * 0.3) }));
  const n = __COUNT__;
  click();
  for (let i = 0; i < n; i++) {
    setTimeout(click, 110 * (i + 1) + Math.floor(Math.random() * 60));
  }
  return 'sent';
})();
''';

  bool _isAllowedRoomUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'douyin.com' || host.endsWith('.douyin.com');
  }

  String _jsWithChannel(String src) =>
      src.replaceFirst('__CHANNEL__', _channelJS());

  Future<void> _runHook() async {
    if (_disposed) return;
    try {
      final currentUrl = await _controller.currentUrl();
      if (_disposed || currentUrl == null || !_isAllowedRoomUrl(currentUrl)) {
        return;
      }
      await _controller.runJavaScript(_noMediaJS);
      if (_disposed) return;
      await _controller.runJavaScript(_jsWithChannel(_hookJS));
    } catch (_) {
      // 页面切换/销毁时注入失败忽略
    }
  }

  void _onChannelMessage(JavaScriptMessage msg) {
    if (_disposed) return;
    try {
      final map = jsonDecode(msg.message);
      if (map is! Map<String, dynamic> || map['__aweToken'] != _bridgeToken) {
        return;
      }
      final kind = (map['k'] ?? '').toString();
      if (kind == 'open' || kind == 'close' || kind == 'error') {
        final rid = (map['rid'] ?? '').toString();
        if (_webRid != null && rid == _webRid) {
          isConnected = kind == 'open';
          notifyListeners();
        }
        return;
      }
      if (kind == 'send') {
        final rid = (map['rid'] ?? '').toString();
        final sid = (map['sid'] as num?)?.toInt() ?? 0;
        // 旧房间/旧发送任务的迟到回执不得完成当前发送请求。
        if (rid.isEmpty || rid != _webRid || sid == 0 || sid != _activeSendId) {
          return;
        }
        final r = map['r'];
        final completer = _sendCompleter;
        _sendCompleter = null;
        _activeSendId = 0;
        if (completer != null && !completer.isCompleted) {
          completer.complete(r is Map<String, dynamic> ? r : null);
        }
        return;
      }
      if (kind == 'ws' || kind == 'fetch') {
        final b = (map['b'] ?? '').toString();
        final rid = (map['rid'] ?? '').toString();
        final roomId = _roomId;
        if (b.isEmpty || roomId == null || _disposed || rid != _webRid) return;
        _parseQueue.add(
          _LiveRawFrame(
            base64: b,
            kind: kind,
            visit: _visit,
            roomId: roomId,
          ),
        );
        // 保留最近一小段帧，避免页面/网络异常时队列无限增长。
        if (_parseQueue.length > 192) {
          _parseQueue.removeRange(0, _parseQueue.length - 192);
        }
        if (!_parsing) unawaited(_drainParseQueue());
      }
    } catch (_) {
      // 忽略畸形帧
    }
  }

  Future<void> _drainParseQueue() async {
    if (_parsing || _disposed) return;
    _parsing = true;
    try {
      while (_parseQueue.isNotEmpty && !_disposed) {
        final count = _parseQueue.length > 24 ? 24 : _parseQueue.length;
        final batch = _parseQueue.take(count).toList(growable: false);
        _parseQueue.removeRange(0, count);
        List<_LiveParsedFrame> parsed;
        try {
          parsed = await compute(
            _parseLiveFrameBatch,
            batch,
            debugLabel: 'AweLiveIM.parse',
          );
        } catch (_) {
          continue;
        }
        for (final frame in parsed) {
          if (_disposed ||
              frame.visit != _visit ||
              frame.roomId != _roomId) {
            continue;
          }
          _take(frame.result.events, frame.result.stats, frame.visit);
        }
      }
    } finally {
      _parsing = false;
      if (_parseQueue.isNotEmpty && !_disposed) {
        unawaited(_drainParseQueue());
      }
    }
  }

  /// 进入一间直播间：打开官方隐藏页并开始轮询输入框状态
  void open(LiveRoom room) {
    if (room.webRid.isEmpty) return;
    if (_roomId == room.id) return;
    _roomId = room.id;
    _webRid = room.webRid;
    _visit++;
    _resetRoomState();
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
    _controller.loadRequest(
      Uri.parse('https://live.douyin.com/${room.webRid}'),
    );
  }

  void _resetRoomState() {
    _list.clear();
    _pending.clear();
    _parseQueue.clear();
    _likeTaps = 0;
    _likeVisit = -1;
    _likeRoomId = null;
    _messages.clear();
    _stats = const LiveRoomStats();
    passing = null;
    online = null;
    likes = null;
    viewers = const [];
    hasEnded = false;
    speaking = LiveSpeaking.loading;
    speakingNote = null;
    _hasRaw = false;
    _beats = 0;
    _lineNumber = 0;
    isConnected = false;
    _flushTimer?.cancel();
    _flushTimer = null;
    final completer = _sendCompleter;
    _sendCompleter = null;
    _activeSendId = 0;
    if (completer != null && !completer.isCompleted) completer.complete(null);
    if (!_disposed) notifyListeners();
  }

  void close() {
    _roomId = null;
    _webRid = null;
    _visit++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _resetRoomState();
    try {
      _controller.loadRequest(Uri.parse('about:blank'));
    } catch (_) {}
  }

  /// 刚登录完，让网页也换成登录后的样子
  void reload() {
    speaking = LiveSpeaking.loading;
    _hasRaw = false;
    _beats = 0;
    try {
      _controller.reload();
    } catch (_) {}
    if (!_disposed) notifyListeners();
  }

  void _take(List<LiveImEvent> events, LiveRoomStats s, int visit) {
    if (visit != _visit || _roomId == null || _disposed) return;
    _stats = _stats.merged(s);
    if (events.isNotEmpty) _hasRaw = true;
    _pending.addAll(events);
    _flushTimer ??= Timer(const Duration(milliseconds: 250), _deliver);
  }

  void _deliver() {
    _flushTimer = null;
    if (_disposed || _roomId == null) return;
    final events = List<LiveImEvent>.from(_pending);
    _pending.clear();
    var changed = false;
    if (_stats.online != null && _stats.online != online) {
      online = _stats.online;
      changed = true;
    }
    if (_stats.likeTotal != null && _stats.likeTotal != likes) {
      likes = _stats.likeTotal;
      changed = true;
    }
    final top = _stats.topViewers;
    if (top != null && !_listEquals(top, viewers)) {
      viewers = List<String>.from(top);
      changed = true;
    }
    if (events.any((e) => e.kind == 'ended')) {
      hasEnded = true;
      changed = true;
    }
    final split = LiveImParser.split(events);
    if (split.ticker != null) {
      passing = LiveChatMessage.fromEvent(split.ticker!);
      changed = true;
    }
    if (split.list.isNotEmpty) {
      final merged = LiveImParser.merge(List.of(_list), split.list);
      _list
        ..clear()
        ..addAll(merged);
      _messages
        ..clear()
        ..addAll(_list.map(LiveChatMessage.fromEvent));
      changed = true;
    }
    if (changed && !_disposed) notifyListeners();
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _poll() async {
    if (_disposed || _roomId == null || _polling) return;
    if (speaking == LiveSpeaking.ready && _hasRaw && _beats % 5 != 0) {
      _beats++;
      return;
    }
    _polling = true;
    final visit = _visit;
    try {
      final rawState = await _controller.runJavaScriptReturningResult(
        _composerJS,
      );
      final state = _decode(rawState);
      if (visit != _visit || _disposed) return;
      if (state is Map) {
        final ready = state['ready'] == true;
        final LiveSpeaking next;
        if (ready) {
          next = LiveSpeaking.ready;
        } else if (state['wall'] == 'login') {
          next = LiveSpeaking.needsLogin;
        } else if (state['wall'] == 'limited') {
          next = LiveSpeaking.unavailable;
        } else {
          next = LiveSpeaking.loading;
        }
        final note = state['note']?.toString();
        if (next != speaking || note != speakingNote) {
          speaking = next;
          speakingNote = note;
          if (!_disposed) notifyListeners();
        }
      }
      if (!_hasRaw && _beats > 5) {
        final rawLines = await _controller.runJavaScriptReturningResult(
          _linesJS,
        );
        if (visit != _visit || _disposed) return;
        final rows = _decode(rawLines);
        if (rows is List && rows.isNotEmpty) {
          final events = <LiveImEvent>[];
          for (final row in rows) {
            if (row is! List || row.length < 2) continue;
            _lineNumber++;
            events.add(
              LiveImEvent(
                id: 'dom:$_lineNumber',
                kind: 'chat',
                user: '${row[0]}',
                text: '${row[1]}',
              ),
            );
          }
          if (events.isNotEmpty) _take(events, const LiveRoomStats(), visit);
        }
      }
    } catch (_) {
      // 页面还在加载时忽略
    } finally {
      _polling = false;
      _beats++;
    }
  }

  static Object? _decode(Object? raw) {
    if (raw is String) {
      try {
        return jsonDecode(raw);
      } catch (_) {
        return raw;
      }
    }
    return raw;
  }

  /// 发言：走官网输入框 + 平台确认；失败抛出带原因的中文异常
  Future<void> send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) throw Exception('发言不能为空');
    switch (speaking) {
      case LiveSpeaking.needsLogin:
        throw Exception('请先登录抖音');
      case LiveSpeaking.unavailable:
        throw Exception(speakingNote ?? '直播间暂不能发言');
      case LiveSpeaking.loading:
        throw Exception('正在连接直播间，请稍后再发');
      case LiveSpeaking.ready:
        break;
    }
    if (_sendCompleter != null) throw Exception('上一条直播发言仍在确认中，请勿重复提交');
    final sendRoomId = _roomId;
    final sendVisit = _visit;
    final sendWebRid = _webRid;
    if (sendRoomId == null || sendWebRid == null) {
      throw Exception('直播间尚未连接');
    }
    final completer = Completer<Map<String, dynamic>?>();
    final sendId = ++_sendSequence;
    _sendCompleter = completer;
    _activeSendId = sendId;
    final js = _jsWithChannel(_sendJS)
        .replaceFirst('__TEXT__', jsonEncode(trimmed))
        .replaceFirst('__RID__', jsonEncode(sendWebRid))
        .replaceFirst('__SEND_ID__', '$sendId');
    try {
      await _controller.runJavaScript(js);
    } catch (_) {
      if (identical(_sendCompleter, completer)) {
        _sendCompleter = null;
        _activeSendId = 0;
      }
      throw Exception('可能已发送，请查看聊天');
    }
    Map<String, dynamic>? result;
    try {
      result = await completer.future.timeout(const Duration(seconds: 13));
    } catch (_) {
      result = null;
    } finally {
      if (identical(_sendCompleter, completer)) {
        _sendCompleter = null;
        if (_activeSendId == sendId) _activeSendId = 0;
      }
    }
    if (sendVisit != _visit || sendRoomId != _roomId || sendWebRid != _webRid) {
      throw Exception('直播间已切换，原发言结果已作废');
    }
    if (result == null) throw Exception('可能已发送，请查看聊天');
    final state = (result['state'] ?? '').toString();
    if (state == 'sent') return;
    final msg = (result['message'] ?? '').toString();
    final hint = (result['hint'] ?? '').toString();
    final base = msg.isNotEmpty ? msg : '可能已发送，请查看聊天';
    throw Exception(
      hint.isNotEmpty && !base.contains(hint) ? '$base（$hint）' : base,
    );
  }

  /// 点赞队列绑定进入时的 roomId + visit。切换房间后旧队列作废，
  /// 不允许把 A 房间的延迟点赞发送到 B 房间。
  Future<void> like() async {
    final roomId = _roomId;
    if (_disposed || roomId == null) return;
    final visit = _visit;
    if (_likeVisit != visit || _likeRoomId != roomId) {
      _likeTaps = 0;
      _likeVisit = visit;
      _likeRoomId = roomId;
    }
    _likeTaps++;
    await _drainLikes(roomId, visit);
  }

  Future<void> _drainLikes(String roomId, int visit) async {
    if (_liking || _disposed) return;
    _liking = true;
    try {
      while (_likeTaps > 0 &&
          !_disposed &&
          visit == _visit &&
          roomId == _roomId &&
          visit == _likeVisit &&
          roomId == _likeRoomId) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (_disposed ||
            visit != _visit ||
            roomId != _roomId ||
            visit != _likeVisit ||
            roomId != _likeRoomId) {
          break;
        }
        final n = _likeTaps > 15 ? 15 : _likeTaps;
        _likeTaps -= n;
        final js = _likeJS
            .replaceFirst('__COUNT__', '$n')
            .replaceFirst('__RID__', jsonEncode(_webRid ?? ''));
        try {
          await _controller.runJavaScript(js);
        } catch (_) {}
      }
    } finally {
      _liking = false;
      // 如果新房间在旧批次等待期间收到点赞，旧任务结束后启动新房间队列。
      final nextRoom = _roomId;
      if (!_disposed &&
          nextRoom != null &&
          _likeTaps > 0 &&
          _likeVisit == _visit &&
          _likeRoomId == nextRoom) {
        unawaited(_drainLikes(nextRoom, _visit));
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _visit++;
    _roomId = null;
    _webRid = null;
    _likeTaps = 0;
    _parseQueue.clear();
    _pollTimer?.cancel();
    _flushTimer?.cancel();
    _controller.loadRequest(Uri.parse('about:blank')).catchError((_) {});
    super.dispose();
  }
}
