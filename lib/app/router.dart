// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../app/models.dart';
import '../core/app_feed.dart';
import '../core/douyin_bridge.dart';
import '../screens/listen/listen_screen.dart';
import '../screens/live/live_room_screen.dart';
import '../screens/messages/messages_screen.dart';
import '../screens/profile/login_screen.dart';
import '../screens/profile/profile_screen.dart';
import '../screens/profile/settings_screen.dart';
import '../screens/search/search_screen.dart';
import '../screens/wall/wall_screen.dart';
import '../screens/watch/watch_screen.dart';
import '../theme/palette.dart';

enum FeedSource { app, web }

enum AppRouteType {
  feed,
  wall,
  watch,
  live,
  listen,
  search,
  messages,
  me,
  author,
  settings,
  login,
}

class AppRoute {
  const AppRoute._(this.type, {this.postIndex, this.author});

  final AppRouteType type;
  final int? postIndex;
  final Author? author;

  static const feed = AppRoute._(AppRouteType.feed);
  static const wall = AppRoute._(AppRouteType.wall);
  static const live = AppRoute._(AppRouteType.live);
  static AppRoute listen([int index = 0]) => AppRoute._(AppRouteType.listen, postIndex: index);
  static const search = AppRoute._(AppRouteType.search);
  static const messages = AppRoute._(AppRouteType.messages);
  static const me = AppRoute._(AppRouteType.me);
  static const settings = AppRoute._(AppRouteType.settings);
  static const login = AppRoute._(AppRouteType.login);
  static AppRoute watch(int index) =>
      AppRoute._(AppRouteType.watch, postIndex: index);
  static AppRoute authorPage(Author a) =>
      AppRoute._(AppRouteType.author, author: a);

  Widget buildScreen() {
    switch (type) {
      case AppRouteType.feed:
        return const WatchScreen(isMain: true);
      case AppRouteType.wall:
        return const WallScreen();
      case AppRouteType.live:
        return const LiveRoomScreen();
      case AppRouteType.listen:
        return ListenScreen(initialIndex: postIndex ?? 0);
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
      case AppRouteType.login:
        return const LoginScreen();
    }
  }
}

/// 对应 Awe/Shared/Navigation.swift + FlClash BaseNavigator：
/// 统一管理路由栈、真实登录态、DouyinBridge 签名页、真实点赞/收藏状态与推荐流加载。
class AppRouter extends ChangeNotifier {
  AppRouter() {
    bridge.addListener(_onBridgeChanged);
  }

  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final DouyinBridge bridge = DouyinBridge();
  final List<AppRoute> stack = [];
  StreamKind stream = StreamKind.recommended;
  AweAppearance appearance = AweAppearance.system;
  LiquidGlassQuality? glassQuality = LiquidGlassQuality.standard;
  bool useFloatingDock = false;
  bool showResumePill = true;
  bool autoPlayNext = false;
  FeedSource feedSource = FeedSource.app;
  int lastWatchedIndex = 0;

  List<Post> posts = demoPosts;
  bool loadingFeed = false;
  bool loadingMore = false;
  bool usingRealFeed = false;
  final Set<String> likedIds = {};
  final Set<String> collectedIds = {};
  final Set<String> followedIds = {};

  String? notice;
  Timer? _noticeTimer;

  bool get isLoggedIn => bridge.isLoggedIn;

  void _onBridgeChanged() {
    notifyListeners();
  }

  bool isLiked(Post post) => likedIds.contains(post.id);
  bool isCollected(Post post) => collectedIds.contains(post.id);
  bool isFollowed(Author author) => followedIds.contains(author.id);

  Future<void> onLoginSuccess() async {
    showNotice('登录成功，正在更新推荐流…');
    await bridge.reload();
    await bridge.checkLogin();
    await loadRealFeed(notifyOnSuccess: true);
  }

  Future<void> logout() async {
    await bridge.clearCookiesAndLogout();
    likedIds.clear();
    collectedIds.clear();
    followedIds.clear();
    showNotice('已退出登录');
    notifyListeners();
  }

  /// 优先走 DouyinBridge 签名推荐流（已登录），否则走免签 NearbyFeed + FallFeed
  Future<void> loadRealFeed({bool notifyOnSuccess = false}) async {
    if (loadingFeed) return;
    loadingFeed = true;
    notifyListeners();
    try {
      List<Post> fetched = const [];
      if (feedSource == FeedSource.web && bridge.isReady) {
        try {
          fetched = await bridge.fetchRecommendedFeed();
        } catch (_) {
          // 签名流失败时自动回退免签双源，保证始终有真实内容
          fetched = const [];
        }
      }
      if (fetched.isEmpty) {
        fetched = await AppFeed.fetchRealPosts();
      }
      if (fetched.isNotEmpty) {
        posts = fetched;
        usingRealFeed = true;
        lastWatchedIndex = 0;
        for (final p in fetched) {
          if (p.userDigged) likedIds.add(p.id);
          if (p.isCollected) collectedIds.add(p.id);
        }
        if (notifyOnSuccess) {
          showNotice('已加载 ${fetched.length} 条真实内容');
        }
      } else if (notifyOnSuccess) {
        showNotice('暂未拉取到真实内容，请稍后重试');
      }
    } catch (e) {
      if (notifyOnSuccess) {
        showNotice('拉取真实内容失败：$e');
      }
    } finally {
      loadingFeed = false;
      notifyListeners();
    }
  }

  /// 触底无限加载更多真实视频（双源去重追加，避免刷到尽头）
  Future<void> loadMoreFeed() async {
    if (loadingFeed || loadingMore) return;
    loadingMore = true;
    try {
      List<Post> fetched = const [];
      if (feedSource == FeedSource.web && bridge.isReady) {
        try {
          fetched = await bridge.fetchRecommendedFeed();
        } catch (_) {
          fetched = const [];
        }
      }
      if (fetched.isEmpty) {
        fetched = await AppFeed.fetchRealPosts();
      }
      if (fetched.isNotEmpty) {
        final existing = usingRealFeed
            ? posts.map((p) => p.id).toSet()
            : <String>{};
        final fresh = fetched.where((p) => existing.add(p.id)).toList();
        if (fresh.isNotEmpty) {
          posts = usingRealFeed ? [...posts, ...fresh] : fresh;
          usingRealFeed = true;
          for (final p in fresh) {
            if (p.userDigged) likedIds.add(p.id);
            if (p.isCollected) collectedIds.add(p.id);
          }
          notifyListeners();
        }
      }
    } catch (_) {
      // 静默失败，下次滑到末尾会再次尝试
    } finally {
      loadingMore = false;
    }
  }

  /// 真点赞 / 取消点赞（乐观更新 + 真实 API 回执校验 + 失败回滚 + 未登录跳登录页）
  Future<void> toggleLike(Post post) async {
    final willLike = !likedIds.contains(post.id);
    if (willLike) {
      likedIds.add(post.id);
    } else {
      likedIds.remove(post.id);
    }
    notifyListeners();

    if (!post.isReal) return;

    try {
      final result = await bridge.digg(
        post.id,
        like: willLike,
        itemType: post.diggItemType,
      );
      if (result.needsLogin) {
        _revertLike(post.id, willLike);
        showNotice('请先登录抖音');
        open(AppRoute.login);
      } else if (!result.isOk) {
        _revertLike(post.id, willLike);
        showNotice(result.message.isEmpty ? '点赞失败' : result.message);
      }
    } catch (e) {
      _revertLike(post.id, willLike);
      showNotice('点赞失败：$e');
    }
  }

  void _revertLike(String id, bool wasAdded) {
    if (wasAdded) {
      likedIds.remove(id);
    } else {
      likedIds.add(id);
    }
    notifyListeners();
  }

  /// 真收藏 / 取消收藏
  Future<void> toggleCollect(Post post) async {
    final willAdd = !collectedIds.contains(post.id);
    if (willAdd) {
      collectedIds.add(post.id);
    } else {
      collectedIds.remove(post.id);
    }
    notifyListeners();

    if (!post.isReal) return;

    try {
      final result = await bridge.collect(post.id, add: willAdd);
      if (result.needsLogin) {
        _revertCollect(post.id, willAdd);
        showNotice('请先登录抖音');
        open(AppRoute.login);
      } else if (!result.isOk) {
        _revertCollect(post.id, willAdd);
        showNotice(result.message.isEmpty ? '收藏失败' : result.message);
      }
    } catch (e) {
      _revertCollect(post.id, willAdd);
      showNotice('收藏失败：$e');
    }
  }

  void _revertCollect(String id, bool wasAdded) {
    if (wasAdded) {
      collectedIds.remove(id);
    } else {
      collectedIds.add(id);
    }
    notifyListeners();
  }

  /// 真关注 / 取消关注
  Future<void> toggleFollow(Author author) async {
    final willFollow = !followedIds.contains(author.id);
    if (willFollow) {
      followedIds.add(author.id);
    } else {
      followedIds.remove(author.id);
    }
    notifyListeners();

    final uid = author.uid;
    if (uid == null || uid.isEmpty) return;

    try {
      final result = await bridge.followUser(uid, follow: willFollow);
      if (result.needsLogin) {
        _revertFollow(author.id, willFollow);
        showNotice('请先登录抖音');
        open(AppRoute.login);
      } else if (!result.isOk) {
        _revertFollow(author.id, willFollow);
        showNotice(result.message.isEmpty ? '操作失败' : result.message);
      }
    } catch (e) {
      _revertFollow(author.id, willFollow);
      showNotice('关注失败：$e');
    }
  }

  void _revertFollow(String id, bool wasAdded) {
    if (wasAdded) {
      followedIds.remove(id);
    } else {
      followedIds.add(id);
    }
    notifyListeners();
  }

  /// 不感兴趣
  Future<void> dislikePost(Post post) async {
    if (!post.isReal) {
      showNotice('将减少推荐此类内容');
      return;
    }
    try {
      final result = await bridge.dislike(post.id);
      if (result.needsLogin) {
        showNotice('请先登录抖音');
        open(AppRoute.login);
      } else if (result.isOk) {
        showNotice('已减少此类推荐');
      } else {
        showNotice(result.message.isEmpty ? '操作失败' : result.message);
      }
    } catch (e) {
      showNotice('操作失败：$e');
    }
  }

  bool get isImmersive =>
      stack.isEmpty ||
      stack.last.type == AppRouteType.feed ||
      stack.last.type == AppRouteType.watch ||
      stack.last.type == AppRouteType.live;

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

  void setFeedSource(FeedSource next) {
    if (feedSource == next) return;
    feedSource = next;
    notifyListeners();
    loadRealFeed(notifyOnSuccess: true);
  }

  void setAutoPlayNext(bool value) {
    autoPlayNext = value;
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
    bridge.removeListener(_onBridgeChanged);
    bridge.dispose();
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
