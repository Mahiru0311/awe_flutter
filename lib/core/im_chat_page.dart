// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'app_feed.dart';

/// 发私信走官方网页输入框的结果：
/// submitted = 官方输入框已清空，网页收下了；
/// unconfirmed = 不确定是否发出，禁止自动重发；
/// notSent = 确定没发出去，可以重试（reason 是中文原因）。
enum ImSendResult { submitted, unconfirmed, notSent }

class ImSendOutcome {
  const ImSendOutcome.submitted()
    : result = ImSendResult.submitted,
      reason = null;
  const ImSendOutcome.unconfirmed()
    : result = ImSendResult.unconfirmed,
      reason = null;
  const ImSendOutcome.notSent(String this.reason)
    : result = ImSendResult.notSent;

  final ImSendResult result;
  final String? reason;
}

/// 1:1 移植 iOS AweCore/Message/DYChatPage.swift + DYWebScripts.swift。
/// 抖音只认从官方私信网页输入框发出去的消息，用接口直接发会被判异常；
/// 所以在看不见的 www.douyin.com/chat 网页里切到对应会话，把内容写进官方输入框，再点官方发送按钮。
/// 每次只发一条，绝不自动重发。
String _newChatBridgeToken() {
  final random = math.Random.secure();
  return base64UrlEncode(List<int>.generate(24, (_) => random.nextInt(256)));
}

class ImChatPage {
  ImChatPage() : _bridgeToken = _newChatBridgeToken() {
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(AppFeed.userAgent)
      ..setBackgroundColor(const Color(0x00000000))
      ..addJavaScriptChannel('AweChatWeb', onMessageReceived: _onMessage)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (_isTrustedDouyinUrl(url)) unawaited(_inject());
          },
          onPageFinished: (url) {
            if (_isTrustedDouyinUrl(url)) unawaited(_inject());
          },
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            if (uri == null) return NavigationDecision.prevent;
            if (uri.scheme == 'about' && uri.path == 'blank') {
              return NavigationDecision.navigate;
            }
            if (uri.scheme != 'https') return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            final trusted = host == 'douyin.com' || host.endsWith('.douyin.com');
            // JavaScriptChannel 会暴露给 WebView frame；主框架和 iframe 均限制在
            // HTTPS 抖音域名，避免第三方 frame 伪造私信桥接回执。
            return trusted
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onWebResourceError: (e) {
            if (e.isForMainFrame == true) _failed = true;
          },
        ),
      );
  }

  late final WebViewController _controller;
  final String _bridgeToken;
  WebViewController get webController => _controller;

  final Map<int, Completer<Object?>> _waiters = {};
  int _seq = 0;
  bool _disposed = false;
  bool _failed = false;
  bool _captcha = false;
  bool _opened = false;

  bool _isTrustedDouyinUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'douyin.com' || host.endsWith('.douyin.com');
  }

  /// 打开隐藏的官方私信网页（已登录 cookie 来自同一个 WebView 存储）
  void open() {
    if (_disposed) return;
    if (_opened && !_failed) return;
    _opened = true;
    _failed = false;
    _captcha = false;
    _controller.loadRequest(Uri.parse('https://www.douyin.com/chat'));
  }

  /// 官方网页里用到的脚本，原样取自 iOS DYWebScripts.swift（DouDuo）。
  /// 所有异步结果统一通过 JS 通道 AweChatWeb 回传 {k:'res', id, v}。
  static const String _helperJS = r'''
(() => {
  if (window.__ddChatFns) return;
  const __aweBridgeToken = __AWE_BRIDGE_TOKEN__;
  const __aweChannel = (window.AweChatWeb && window.AweChatWeb.postMessage)
    ? window.AweChatWeb
    : (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.AweChatWeb);
  const H = () => __aweChannel ? { postMessage(raw) {
    try {
      const payload = JSON.parse(raw);
      payload.__aweToken = __aweBridgeToken;
      __aweChannel.postMessage(JSON.stringify(payload));
    } catch (_) {}
  } } : null;
  const reply = (req, v) => {
    try { const h = H(); if (h) h.postMessage(JSON.stringify({ k: 'res', id: req, v: v })); } catch (e) {}
  };
  const sleep = ms => new Promise(r => setTimeout(r, ms));
  const props = e => e && e[Object.keys(e).find(k => k.startsWith('__reactProps'))];
  const invoke = (e, event = 'onClick') => {
    if (!e) return false;
    const handler = props(e)?.[event];
    if (typeof handler === 'function') {
      handler({ target: e, currentTarget: e, button: event === 'onContextMenu' ? 2 : 0,
        clientX: 24, clientY: 100, pageX: 24, pageY: 100,
        stopPropagation() {}, preventDefault() {},
        nativeEvent: { stopImmediatePropagation() {}, preventDefault() {} } });
      return true;
    }
    if (event === 'onClick') { e.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true })); return true; }
    e.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, button: 2, clientX: 24, clientY: 100 }));
    return true;
  };
  if (!window.__ddOfficialIM) {
    (() => {
      let runtime;
      window.__ddOfficialIM = () => {
        try {
          if (!runtime) {
            const chunks = window.webpackChunkdouyin_web;
            if (!Array.isArray(chunks)) return null;
            chunks.push([['dd-forward-' + Date.now()], {}, loader => { runtime = loader; }]);
          }
          if (!runtime?.m) return null;
          const modules = Object.entries(runtime.m);
          const adapterModules = modules.filter(([, factory]) => {
            const source = String(factory);
            return source.includes('"getConversationByIdWithOnlineAsync"') && source.includes('"sendMessage"') && source.includes('"openConversation"');
          });
          if (adapterModules.length !== 1) return null;
          const adapter = Object.values(runtime(adapterModules[0][0])).find(value =>
            typeof value?.sendMessage === 'function' && typeof value?.openConversation === 'function' &&
            typeof value?.getConversationByIdWithOnlineAsync === 'function');
          if (!adapter) return null;
          const builderModules = modules.filter(([, factory]) => {
            const source = String(factory);
            return source.includes('mention_users') && source.includes('textExtra') && source.includes('AWEME_TEXT') && source.includes('referenceHint');
          });
          const builders = builderModules.flatMap(([id]) => Object.values(runtime(id))).filter(value =>
            typeof value === 'function' && String(value).includes('mention_users') && String(value).includes('textExtra') && String(value).includes('AWEME_TEXT'));
          return { adapter, buildText: builders.length === 1 ? builders[0] : null };
        } catch (_) { return null; }
      };
    })();
  }
  const rawText = editor => editor.getText().replace(/\n$/, '');
  const textMap = (editor, zone) => {
    let display = '', offset = 0;
    const segments = [];
    for (let line = 0; line < zone.length(); line++) {
      const item = zone.getLine(line), ops = item.getOps();
      for (let i = 0; i < ops.length; i++) {
        const op = ops[i];
        const size = typeof op.insert === 'string' ? op.insert.length : 1;
        if (i === 0 && item.hasLineMarker()) { offset += size; continue; }
        const token = { text: op.insert, attributes: { ...op.attributes } };
        editor.pluginManager?.call('editorCollectText', token);
        const shown = typeof token.text === 'string' ? token.text : '';
        segments.push({ start: display.length, end: display.length + shown.length, offset, size, atomic: shown !== op.insert });
        display += shown;
        offset += size;
      }
    }
    const point = (index, end = false) => {
      for (const part of segments) if (index >= part.start && (index < part.end || end && index === part.end)) {
        return part.offset + (part.atomic ? (end ? part.size : 0) : Math.min(part.size, index - part.start));
      }
      return Math.max(0, offset - 1);
    };
    return { display, segments, point };
  };
  const modelPoint = (zone, map, index, end = false) => ({ ...zone.offsetToPoint(map.point(index, end)), zoneId: '0' });
  const actionsOf = row => row.querySelector('[class*="messageMsgInputinputAction"]');
  const sendButtonOf = row => actionsOf(row)?.querySelector('.e2e-send-msg-btn');
  const pick = () => {
    const row = document.querySelector('[class*="messageMsgInputinputRow"]');
    const element = row?.querySelector('[contenteditable]');
    if (!row || !element) return { error: 'editorUnavailable' };
    const fk = Object.keys(element).find(k => k.startsWith('__reactFiber'));
    let fiber = fk ? element[fk] : null, editor;
    for (let i = 0; fiber && i < 8; i++, fiber = fiber.return) {
      if (fiber.memoizedProps?.editor) { editor = fiber.memoizedProps.editor; break; }
    }
    if (!editor || typeof editor.getContentState !== 'function' || typeof editor.getText !== 'function') return { error: 'editorUnavailable' };
    const state = editor.getContentState();
    const zone = state.getZoneState('0');
    if (!zone || typeof state.replaceText !== 'function' || typeof zone.offsetToPoint !== 'function') return { error: 'editorUnavailable' };
    return { row, element, editor, state, zone };
  };
  const snapshot = (id, ctx) => {
    const { row, element, editor } = ctx;
    if (window.__ddNativeChatID !== id || !element.isConnected) return null;
    const latestZone = editor.getContentState().getZoneState('0');
    if (!latestZone) return null;
    const map = textMap(editor, latestZone);
    const point = modelPoint(latestZone, map, 0);
    if (map.display.replace(/\n$/, '') !== rawText(editor) || !Number.isInteger(point.line) || !Number.isInteger(point.offset)
      || typeof editor.modulesContainer.get('Range') !== 'function') return null;
    document.documentElement.dataset.ddNativeComposer = 'true';
    document.documentElement.style.setProperty('--dd-native-composer-height', '56px');
    document.documentElement.style.setProperty('--dd-native-composer-bottom', '0px');
    element.setAttribute('inputmode', 'none');
    row.setAttribute('aria-hidden', 'true');
    if (!element.__ddNativeFocusGuard) {
      element.addEventListener('focus', () => { if (document.documentElement.dataset.ddNativeComposer) element.blur(); });
      element.__ddNativeFocusGuard = true;
    }
    const send = sendButtonOf(row);
    return JSON.stringify({ id, text: rawText(editor), canSend: !!send && !send.disabled
      && send.getAttribute('aria-disabled') !== 'true' && Number(getComputedStyle(send).opacity) > 0.5 });
  };
  const open = async a => {
    try {
      const editorSel = '[class*="messageMsgInputinputRow"] [contenteditable]';
      const store = window.conversationStore;
      let conv = null;
      for (let i = 0; a.cid && i < 30 && !conv; i++) {
        conv = store?.conversationMap?.get?.(a.cid) || store?.strangerConversationMap?.get?.(a.cid) || null;
        if (!conv) await sleep(200);
      }
      if (conv && typeof store.setCurConversation === 'function') {
        store.setCurConversation(conv, 'click_conversation');
      } else if (a.uid) {
        const official = window.__ddOfficialIM?.();
        if (!official?.adapter) { reply(a.req, 'no-adapter'); return; }
        try { await official.adapter.openConversation({ uid: a.uid, conversationType: 1, enterMethod: 'share_board' }); }
        catch (_) { reply(a.req, 'open-failed'); return; }
        const same = c => c && String(c.toParticipantUserId || '') === a.uid;
        for (let i = 0; i < 25 && !same(store?.curConversation); i++) await sleep(200);
        if (store && 'curConversation' in store && !same(store.curConversation)) { reply(a.req, 'wrong-conversation'); return; }
      } else { reply(a.req, 'not-in-list'); return; }
      for (let i = 0; i < 60 && !document.querySelector(editorSel); i++) await sleep(100);
      if (!document.querySelector(editorSel)) { reply(a.req, 'no-editor'); return; }
      window.__ddNativeChatID = a.id;
      reply(a.req, 'ok');
    } catch (e) { reply(a.req, 'js-error'); }
  };
  const edit = async a => {
    const id = a.id;
    if (window.__ddNativeChatID !== id) { reply(a.req, { err: 'conversationChanged' }); return; }
    const ctx = pick();
    if (ctx.error) { reply(a.req, { err: ctx.error }); return; }
    const { row, element, editor } = ctx;
    const text = a.text;
    const current = rawText(editor);
    if (current !== text) {
      let prefix = 0, suffix = 0;
      while (prefix < current.length && prefix < text.length && current[prefix] === text[prefix]) prefix++;
      while (suffix < current.length - prefix && suffix < text.length - prefix
        && current[current.length - 1 - suffix] === text[text.length - 1 - suffix]) suffix++;
      const map = textMap(editor, ctx.zone);
      if (map.display.replace(/\n$/, '') !== current) { reply(a.req, { err: 'mappingUnavailable' }); return; }
      let end = current.length - suffix;
      for (const part of map.segments) {
        if (part.atomic && prefix > part.start && prefix < part.end) prefix = part.start;
        if (part.atomic && end > part.start && end < part.end) { suffix = current.length - part.end; end = part.end; }
      }
      const Range = editor.modulesContainer.get('Range');
      const range = new Range({ editor, start: modelPoint(ctx.zone, map, prefix), end: modelPoint(ctx.zone, map, end, end > prefix) });
      try {
        editor.setPreventUpdateDomSelection?.(true);
        try { ctx.state.replaceText(range, text.slice(prefix, text.length - suffix)); }
        finally { editor.setPreventUpdateDomSelection?.(false); }
      } catch (e) { reply(a.req, { err: 'writeRejected' }); return; }
    }
    for (let attempt = 0; attempt <= 8; attempt++) {
      if (window.__ddNativeChatID !== id || !element.isConnected) { reply(a.req, { err: 'conversationChanged' }); return; }
      if (rawText(editor) === text) {
        const s = snapshot(id, ctx);
        if (s) { reply(a.req, { ok: true, text: text }); return; }
      }
      if (attempt < 8) await sleep(25);
    }
    reply(a.req, { err: 'writeNotConfirmed' });
  };
  const send = async a => {
    const id = a.id, expected = a.expected;
    if (window.__ddNativeChatID !== id) { reply(a.req, 'conversationChanged'); return; }
    const ctx = pick();
    if (ctx.error) { reply(a.req, ctx.error); return; }
    const { row, element, editor } = ctx;
    for (let attempt = 0; attempt <= 8; attempt++) {
      if (window.__ddNativeChatID !== id || !element.isConnected || rawText(editor) !== expected) { reply(a.req, 'sendUnavailable'); return; }
      const target = sendButtonOf(row);
      if (target && !target.disabled && target.getAttribute('aria-disabled') !== 'true' && Number(getComputedStyle(target).opacity) > 0.5) {
        invoke(target);
        for (let confirmation = 0; confirmation <= 20; confirmation++) {
          if (window.__ddNativeChatID !== id || !element.isConnected) { reply(a.req, 'sendUnconfirmed'); return; }
          if (rawText(editor) === '') {
            const updated = snapshot(id, ctx);
            if (updated) { reply(a.req, 'submitted'); return; }
          }
          if (confirmation < 20) await sleep(25);
        }
        reply(a.req, 'sendUnconfirmed');
        return;
      }
      if (attempt < 8) await sleep(25);
    }
    reply(a.req, 'sendUnavailable');
  };
  const sendImage = async a => {
    const id = a.id;
    if (window.__ddNativeChatID !== id) { reply(a.req, 'conversationChanged'); return; }
    const row = document.querySelector('[class*="messageMsgInputinputRow"]');
    const input = row?.querySelector('[class*="messageMsgInputinputAction"] input.semi-upload-hidden-input');
    if (!input) { reply(a.req, 'uploadUnavailable'); return; }
    const modalBox = () => document.querySelector('.semi-modal [class*="MsgInputSendFileModalbox"]');
    document.querySelectorAll('.semi-modal [class*="MsgInputSendFileModalbtnCancle"]').forEach(b => b.click());
    for (let i = 0; i < 20 && modalBox(); i++) await sleep(50);
    const bin = atob(a.b64), bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    const transfer = new DataTransfer();
    transfer.items.add(new File([bytes], a.name, { type: a.mime }));
    input.files = transfer.files;
    input.dispatchEvent(new Event('change', { bubbles: true }));
    let sure = null;
    for (let i = 0; i < 80 && !sure; i++) {
      sure = document.querySelector('.semi-modal [class*="MsgInputSendFileModalbtnSure"]');
      if (!sure) await sleep(50);
    }
    if (!sure) { reply(a.req, 'modalUnavailable'); return; }
    if (window.__ddNativeChatID !== id) {
      document.querySelector('.semi-modal [class*="MsgInputSendFileModalbtnCancle"]')?.click();
      reply(a.req, 'conversationChanged');
      return;
    }
    sure.click();
    for (let i = 0; i < 100; i++) {
      if (!sure.isConnected || !modalBox()) { reply(a.req, 'sent'); return; }
      await sleep(50);
    }
    reply(a.req, 'sendUnconfirmed');
  };
  window.__ddChatFns = { open, edit, send, sendImage };
})();
''';

  String get _helperScript => _helperJS.replaceFirst(
    '__AWE_BRIDGE_TOKEN__',
    jsonEncode(_bridgeToken),
  );

  /// 私信模块是否就绪：-2 验证码 / 1 会话行已出 / 2 仓库已有会话 / -1 模块起来但还没会话 / 0 未加载
  static const String _probeJS = r'''
(() => {
  const title = document.title || '';
  if (title.includes('验证码')) return -2;
  if (document.querySelectorAll('[data-e2e="conversation-item"]').length > 0) return 1;
  const store = window.conversationStore;
  if (!store) return 0;
  const size = store.conversationMap && store.conversationMap.size;
  return size > 0 ? 2 : -1;
})()
''';

  Future<void> _inject() async {
    if (_disposed) return;
    try {
      await _controller.runJavaScript(_helperScript);
    } catch (_) {
      // 页面切换/销毁时注入失败忽略
    }
  }

  void _onMessage(JavaScriptMessage msg) {
    if (_disposed) return;
    try {
      final map = jsonDecode(msg.message);
      if (map is! Map<String, dynamic> || map['__aweToken'] != _bridgeToken) {
        return;
      }
      if (map['k'] != 'res') return;
      final id = map['id'];
      if (id is! int) return;
      final c = _waiters.remove(id);
      if (c != null && !c.isCompleted) c.complete(map['v']);
    } catch (_) {
      // 忽略畸形回报
    }
  }

  static int? _asInt(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.replaceAll('"', '').trim());
    return null;
  }

  Future<Object?> _invoke(
    String op,
    Map<String, Object?> args, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (_disposed) return null;
    final seq = ++_seq;
    args['req'] = seq;
    final completer = Completer<Object?>();
    _waiters[seq] = completer;
    final payload = jsonEncode(
      args,
    ).replaceAll('\u2028', '\\u2028').replaceAll('\u2029', '\\u2029');
    try {
      await _controller.runJavaScript(
        '$_helperScript\nwindow.__ddChatFns.$op($payload);',
      );
    } catch (_) {
      _waiters.remove(seq);
      return null;
    }
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _waiters.remove(seq);
      return null;
    }
  }

  Future<bool> _waitReady() async {
    _captcha = false;
    for (var i = 0; i < 200; i++) {
      if (_disposed) return false;
      if (_failed) return false;
      try {
        final n = _asInt(
          await _controller.runJavaScriptReturningResult(_probeJS),
        );
        if (n == -2) {
          _captcha = true;
          return false;
        }
        if (n != null && (n > 0 || (n < 0 && i > 60))) return true;
      } catch (_) {
        // 页面还在加载
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  static String _keyOf(String conversationId, int peerUid) {
    if (conversationId.isNotEmpty) return 'conversation:$conversationId';
    return 'conversation:peer-$peerUid';
  }

  Future<String> _openConversation(String key, String cid, int peerUid) async {
    if (_disposed) return 'closed';
    if (!await _waitReady()) {
      return _captcha ? 'captcha' : (_failed ? 'network' : 'not-ready');
    }
    final res = await _invoke('open', {
      'id': key,
      'cid': cid,
      'uid': peerUid > 0 ? '$peerUid' : '',
    }, timeout: const Duration(seconds: 30));
    return res is String ? res : 'js-error';
  }

  /// 发文字私信：切会话 → 写输入框 → 点官方发送，只发一次不重试
  Future<ImSendOutcome> sendText(
    String text, {
    required String conversationId,
    int peerUid = 0,
  }) async {
    final key = _keyOf(conversationId, peerUid);
    final opened = await _openConversation(key, conversationId, peerUid);
    if (opened != 'ok') return ImSendOutcome.notSent(describe(opened));
    final edited = await _invoke('edit', {
      'id': key,
      'text': text,
    }, timeout: const Duration(seconds: 12));
    if (edited is! Map || edited['ok'] != true) {
      final code = edited is Map ? edited['err']?.toString() : null;
      return ImSendOutcome.notSent(describe(code ?? 'writeNotConfirmed'));
    }
    final res = await _invoke('send', {
      'id': key,
      'expected': text,
    }, timeout: const Duration(seconds: 14));
    final code = res is String ? res : '';
    if (code == 'submitted') return const ImSendOutcome.submitted();
    if (code == 'sendUnconfirmed' || code.isEmpty) {
      return const ImSendOutcome.unconfirmed();
    }
    return ImSendOutcome.notSent(describe(code));
  }

  /// 发图片私信：选图 → 官方上传框 → 确认发送
  Future<ImSendOutcome> sendImage(
    Uint8List bytes, {
    required String conversationId,
    int peerUid = 0,
    String mime = 'image/jpeg',
    String name = '',
  }) async {
    final key = _keyOf(conversationId, peerUid);
    final opened = await _openConversation(key, conversationId, peerUid);
    if (opened != 'ok') return ImSendOutcome.notSent(describe(opened));
    final res = await _invoke('sendImage', {
      'id': key,
      'b64': base64Encode(bytes),
      'name': name.isEmpty
          ? 'IMG_${DateTime.now().millisecondsSinceEpoch}.jpg'
          : name,
      'mime': mime,
    }, timeout: const Duration(seconds: 25));
    final code = res is String ? res : '';
    if (code == 'sent') return const ImSendOutcome.submitted();
    if (code == 'sendUnconfirmed' || code.isEmpty) {
      return const ImSendOutcome.unconfirmed();
    }
    return ImSendOutcome.notSent(describe(code));
  }

  static String describe(String? code) {
    switch (code) {
      case 'closed':
        return '页面已关闭，请重试';
      case 'captcha':
        return '需要先在抖音完成验证码验证';
      case 'not-ready':
        return '私信网页未就绪，请稍后重试';
      case 'network':
        return '私信网页加载失败，请检查网络';
      case 'not-in-list':
        return '网页里找不到这条会话，请稍后再试';
      case 'no-adapter':
        return '私信模块尚未加载完成，请稍后重试';
      case 'open-failed':
        return '无法在网页中打开这条会话';
      case 'wrong-conversation':
        return '网页没有切到正确的会话，已取消发送';
      case 'no-editor':
        return '官方输入框尚未加载完成，请稍后重试';
      case 'conversationChanged':
        return '会话已切换，请重试';
      case 'editorUnavailable':
        return '官方输入框暂不可用，请稍后重试';
      case 'mappingUnavailable':
        return '输入框内容识别失败，请重试';
      case 'draftChanged':
        return '输入框草稿已变化，请重试';
      case 'writeRejected':
        return '网页拒绝了输入，已取消发送';
      case 'writeNotConfirmed':
        return '输入框内容未同步，已取消发送';
      case 'sendUnavailable':
        return '发送按钮不可用，可能已被限制';
      case 'uploadUnavailable':
        return '当前无法发送图片';
      case 'modalUnavailable':
        return '图片确认框未出现，发送已取消';
      case 'js-error':
        return '网页脚本异常，请重试';
      default:
        return code == null || code.isEmpty ? '发送失败' : code;
    }
  }

  void dispose() {
    _disposed = true;
    final pending = _waiters.values.toList();
    _waiters.clear();
    for (final c in pending) {
      if (!c.isCompleted) c.complete(null);
    }
    try {
      _controller.loadRequest(Uri.parse('about:blank'));
    } catch (_) {}
  }
}
