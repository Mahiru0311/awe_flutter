// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../app/models.dart';
import '../theme/palette.dart';

enum AppRouteType { feed, watch, live, search, messages, me, author, settings }

class AppRoute {
  const AppRoute._(this.type, {this.postIndex, this.author});

  final AppRouteType type;
  final int? postIndex;
  final Author? author;

  static const feed = AppRoute._(AppRouteType.feed);
  static const live = AppRoute._(AppRouteType.live);
  static const search = AppRoute._(AppRouteType.search);
  static const messages = AppRoute._(AppRouteType.messages);
  static const me = AppRoute._(AppRouteType.me);
  static const settings = AppRoute._(AppRouteType.settings);
  static AppRoute watch(int index) =>
      AppRoute._(AppRouteType.watch, postIndex: index);
  static AppRoute authorPage(Author a) =>
      AppRoute._(AppRouteType.author, author: a);
}

/// 对应 Awe/Shared/Navigation.swift 的全局路由与 UI 状态
class AppRouter extends ChangeNotifier {
  final List<AppRoute> stack = [];
  StreamKind stream = StreamKind.recommended;
  AweAppearance appearance = AweAppearance.system;
  LiquidGlassQuality? glassQuality = LiquidGlassQuality.ultra;
  bool useFloatingDock = false;
  bool showResumePill = true;
  int lastWatchedIndex = 0;
  String? notice;
  Timer? _noticeTimer;

  bool get isImmersive =>
      stack.isNotEmpty &&
      (stack.last.type == AppRouteType.feed ||
          stack.last.type == AppRouteType.watch ||
          stack.last.type == AppRouteType.live);

  void open(AppRoute route) {
    stack.add(route);
    notifyListeners();
  }

  void pop() {
    if (stack.isNotEmpty) {
      stack.removeLast();
      notifyListeners();
    }
  }

  void setStream(StreamKind next) {
    if (stream == next) return;
    stream = next;
    notifyListeners();
  }

  void setAppearance(AweAppearance next) {
    appearance = next;
    notifyListeners();
  }

  void setGlassQuality(LiquidGlassQuality? next) {
    glassQuality = next;
    notifyListeners();
  }

  void setUseFloatingDock(bool value) {
    useFloatingDock = value;
    notifyListeners();
  }

  void setResumeIndex(int index) {
    lastWatchedIndex = index;
    showResumePill = true;
    notifyListeners();
  }

  void dismissResume() {
    showResumePill = false;
    notifyListeners();
  }

  void showNotice(String message) {
    _noticeTimer?.cancel();
    notice = message;
    notifyListeners();
    _noticeTimer = Timer(const Duration(seconds: 2), () {
      notice = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    super.dispose();
  }
}

class RouterScope extends InheritedNotifier<AppRouter> {
  const RouterScope({
    super.key,
    required AppRouter router,
    required super.child,
  }) : super(notifier: router);

  static AppRouter of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<RouterScope>();
    assert(scope != null, 'RouterScope not found in context');
    return scope!.notifier!;
  }
}
