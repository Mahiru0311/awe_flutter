// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'douyin_bridge.dart';
import 'native_im.dart';

/// 私信收件箱：会话列表、陌生人消息、未读数的加载/轮询/已读状态。
/// 对应 iOS AweCore/Message/Inbox.swift（复用 DYNativeIM）。
class Inbox extends ChangeNotifier {
  Inbox._();
  static final Inbox instance = Inbox._();

  final List<ImConversation> conversations = [];
  final List<ImStranger> strangers = [];
  int strangerUnread = 0;
  bool loading = false;
  bool hasLoaded = false;
  bool strangerLoaded = false;
  String? error;
  bool needsLogin = false;
  DateTime? _lastAt;
  Future<void>? _running;
  Future<void>? _strangerRunning;
  int _epoch = 0;

  bool _isCurrent(int epoch, DouyinBridge bridge, String? account) =>
      !_disposed && epoch == _epoch && (bridge.selfUid ?? '') == (account ?? '');
  bool _disposed = false;

  int get unread => conversations.fold(0, (a, c) => a + c.unread);

  void reset() {
    // 让所有旧账号的未完成请求失效；旧 Future 的 whenComplete 通过 identity 检查，
    // 不会清掉新账号刚启动的请求。
    _epoch++;
    _running = null;
    _strangerRunning = null;
    conversations.clear();
    strangers.clear();
    strangerUnread = 0;
    loading = false;
    hasLoaded = false;
    strangerLoaded = false;
    error = null;
    needsLogin = false;
    _lastAt = null;
    _strangerUsers = const {};
    NativeIm.instance.reset();
    notifyListeners();
  }

  Future<void> refresh(DouyinBridge bridge, {int minIntervalSeconds = 0}) {
    final last = _lastAt;
    if (minIntervalSeconds > 0 &&
        last != null &&
        DateTime.now().difference(last).inSeconds < minIntervalSeconds) {
      return Future.value();
    }
    if (_running != null) return _running!;
    final f = _doRefresh(bridge);
    _running = f;
    return f.whenComplete(() {
      if (identical(_running, f)) _running = null;
    });
  }

  Future<void> _doRefresh(DouyinBridge bridge) async {
    final epoch = _epoch;
    final account = bridge.selfUid ?? '';
    final im = NativeIm.instance..bind(bridge);
    final uid = int.tryParse(bridge.selfUid ?? '');
    if (uid != null && uid > 0) im.seedSelf(uid);
    loading = true;
    notifyListeners();
    try {
      final list = await im.loadConversations();
      if (!_isCurrent(epoch, bridge, account)) return;
      // 单聊补对方昵称/头像（官方 im/user/info）
      final people = <({int uid, String sec})>[];
      for (final c in list) {
        if (c.type == 1 && c.peerUid > 0 && c.peerSec.isNotEmpty) {
          people.add((uid: c.peerUid, sec: c.peerSec));
        }
      }
      if (people.isNotEmpty) {
        final users = await im.users(people);
        if (!_isCurrent(epoch, bridge, account)) return;
        for (final c in list) {
          final u = users['${c.peerUid}'];
          if (u == null) continue;
          if (u.name.isNotEmpty) c.name = u.name;
          if (u.avatar.isNotEmpty) c.avatar = u.avatar;
        }
      }
      final visible = list.where((c) => !c.hiddenInMainList).toList()
        ..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          final ta = a.last?.createdMs ?? 0;
          final tb = b.last?.createdMs ?? 0;
          return tb.compareTo(ta);
        });
      if (!_isCurrent(epoch, bridge, account)) return;
      conversations
        ..clear()
        ..addAll(visible);
      hasLoaded = true;
      error = null;
      needsLogin = false;
    } on ImException catch (e) {
      if (_isCurrent(epoch, bridge, account)) {
        error = e.message;
        needsLogin = e.needsLogin;
        hasLoaded = true;
      }
    } catch (e) {
      if (_isCurrent(epoch, bridge, account)) {
        error = '$e';
        hasLoaded = true;
      }
    } finally {
      if (_isCurrent(epoch, bridge, account)) {
        loading = false;
        _lastAt = DateTime.now();
        notifyListeners();
      }
    }
  }

  Future<void> refreshStrangers(DouyinBridge bridge, {bool force = false}) {
    if (!force && strangerLoaded) return Future.value();
    if (_strangerRunning != null) return _strangerRunning!;
    final f = _doRefreshStrangers(bridge);
    _strangerRunning = f;
    return f.whenComplete(() {
      if (identical(_strangerRunning, f)) _strangerRunning = null;
    });
  }

  Future<void> _doRefreshStrangers(DouyinBridge bridge) async {
    final epoch = _epoch;
    final account = bridge.selfUid ?? '';
    final im = NativeIm.instance..bind(bridge);
    try {
      final res = await im.strangerConversations();
      if (!_isCurrent(epoch, bridge, account)) return;
      final people = <({int uid, String sec})>[];
      for (final s in res.items) {
        if (s.peerUid > 0 && s.peerSec.isNotEmpty) {
          people.add((uid: s.peerUid, sec: s.peerSec));
        }
      }
      var users = const <String, ImUser>{};
      if (people.isNotEmpty) users = await im.users(people);
      if (!_isCurrent(epoch, bridge, account)) return;
      // 保留原始 unread / last，另外记下昵称头像
      strangerUnread = res.total;
      strangers
        ..clear()
        ..addAll(res.items);
      _strangerUsers = users;
      strangerLoaded = true;
    } catch (_) {
      // 陌生人列表失败不打扰主列表
    }
    if (_isCurrent(epoch, bridge, account)) notifyListeners();
  }

  Map<String, ImUser> _strangerUsers = const {};

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _running = null;
    _strangerRunning = null;
    super.dispose();
  }
  ImUser? userOfStranger(ImStranger s) => _strangerUsers['${s.peerUid}'];

  /// 已读上报：成功更新本地角标
  Future<void> markRead(String id, {ImMessage? last}) async {
    final epoch = _epoch;
    final im = NativeIm.instance;
    final conv = conversations.where((c) => c.id == id).firstOrNull;
    await im.markRead(id, last ?? conv?.last);
    if (epoch != _epoch) return;
    if (conv != null) conv.readBadge = conv.badge;
    notifyListeners();
  }

  Future<void> deleteConversation(String id) async {
    final epoch = _epoch;
    await NativeIm.instance.deleteConversation(id);
    if (epoch != _epoch) return;
    conversations.removeWhere((c) => c.id == id);
    notifyListeners();
  }

  Future<void> setSetting(String id, {bool? pin, bool? mute}) async {
    final epoch = _epoch;
    await NativeIm.instance.setConversationSetting(id, pin: pin, mute: mute);
    if (epoch != _epoch) return;
    final conv = conversations.where((c) => c.id == id).firstOrNull;
    if (conv != null) {
      if (pin != null) conv.pinned = pin;
      if (mute != null) conv.muted = mute;
    }
    conversations.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final ta = a.last?.createdMs ?? 0;
      final tb = b.last?.createdMs ?? 0;
      return tb.compareTo(ta);
    });
    notifyListeners();
  }
}
