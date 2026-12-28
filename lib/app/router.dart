// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../app/models.dart';
import '../screens/live/live_room_screen.dart';
import '../screens/messages/messages_screen.dart';
import '../screens/profile/profile_screen.dart';
import '../screens/profile/settings_screen.dart';
import '../screens/search/search_screen.dart';
import '../screens/watch/watch_screen.dart';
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

  Widget buildScreen() {
    switch (type) {
      case AppRouteType.feed:
        return const WatchScreen(isMain: true);
      case AppRouteType.live:
        return const LiveRoomScreen();
      case AppRouteType.watch:
        return WatchScreen(initialIndex: postIndex ?? 0);
      case AppRouteType.search:
        return const SearchScreen();
      case AppRouteType.messages:
        return const MessagesScreen();
      case AppRouteType.me:
        return const MeScreen();
      case AppRouteType.author:
        return AuthorScreen(author: author!);
      case AppRouteType.settings:
        return const SettingsScreen();
    }
  }
}

/// 对应 Awe/Shared/Navigation.swift + FlClash BaseNavigator：
/// 使用命令式 NavigatorState.push(CardPageRoute(...))，完整激活 prism_ui 的
/// iOS 27 0.3s 弹簧推入、底页视差左移压暗、圆角卡片与侧滑跟手返回（DragBackRouteMixin）！
class AppRouter extends ChangeNotifier {
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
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
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    stack.add(route);
    notifyListeners();
    nav
        .push<void>(
          CardPageRoute<void>(
            settings: RouteSettings(name: route.type.name),
            builder: (_) => route.buildScreen(),
          ),
        )
        .whenComplete(() {
          if (stack.isNotEmpty && stack.last == route) {
            stack.removeLast();
            notifyListeners();
          } else {
            stack.remove(route);
            notifyListeners();
          }
        });
  }

  void pop() {
    navigatorKey.currentState?.maybePop();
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
