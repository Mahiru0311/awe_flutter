// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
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
import '../shared/glass_surface.dart';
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
  chat,
}

class AppRoute {
  const AppRoute._(
    this.type, {
    this.postIndex,
    this.author,
    this.posts,
    this.chatTitle,
  });

  final AppRouteType type;
  final int? postIndex;
  final Author? author;
  final List<Post>? posts;
  final String? chatTitle;

  static const feed = AppRoute._(AppRouteType.feed);
  static const wall = AppRoute._(AppRouteType.wall);
  static const live = AppRoute._(AppRouteType.live);
  static AppRoute listen([int index = 0]) =>
      AppRoute._(AppRouteType.listen, postIndex: index);
  static const search = AppRoute._(AppRouteType.search);
  static const messages = AppRoute._(AppRouteType.messages);
  static const me = AppRoute._(AppRouteType.me);
  static const settings = AppRoute._(AppRouteType.settings);
  static const login = AppRoute._(AppRouteType.login);
  static AppRoute watch(int index, {List<Post>? posts}) =>
      AppRoute._(AppRouteType.watch, postIndex: index, posts: posts);
  static AppRoute authorPage(Author a) =>
      AppRoute._(AppRouteType.author, author: a);
  static AppRoute chat(String title) =>
      AppRoute._(AppRouteType.chat, chatTitle: title);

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
        return WatchScreen(initialIndex: postIndex ?? 0, overridePosts: posts);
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
      case AppRouteType.chat:
        return ChatScreen(title: chatTitle ?? '私信');
    }
  }
}

/// 单条流的分页状态（对应 iOS FeedModel：独立 posts / 游标 / loading / hasMore / epoch）
class StreamFeed {
  List<Post> posts = const [];
  bool loaded = false;
  bool loading = false;
  bool loadingMore = false;
  bool hasMore = true;
  String cursor = '0';
  int epoch = 0;
}

/// 对应 Awe/Shared/Navigation.swift + FlClash BaseNavigator：
/// 统一管理路由栈、真实登录态、DouyinBridge 签名页、真实点赞/收藏状态与四条流的独立数据。
class AppRouter extends ChangeNotifier {
  AppRouter() {
    bridge.addListener(_onBridgeChanged);
    _loadSettings();
  }

  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final DouyinBridge bridge = DouyinBridge();
  final List<AppRoute> stack = [];
  StreamKind stream = StreamKind.recommended;
  AweAppearance appearance = AweAppearance.system;
  LiquidGlassQuality? glassQuality = LiquidGlassQuality.ultra;
  /// 液态玻璃通透度 0.0(最厚) ~ 1.0(最透)，默认 0.5（对应 AweGlassStyle 原始参数）
  double glassTransparency = 0.5;
  bool useFloatingDock = false;
  bool showResumePill = true;
  bool autoPlayNext = false;

  /// 对齐 AppFeed.swift:67-73：默认走 Web 推荐流（登录后），失败自动回退匿名 App 推荐流
  FeedSource feedSource = FeedSource.web;
  int lastWatchedIndex = 0;

  /// 清晰度偏好（设置页使用）：auto / 标清 / 高清 / 超清
  String clarityPref = 'auto';
  bool danmakuOn = true;
  int danmakuLanes = 4;
  bool hideBadges = false;

  /// 频道排序与隐藏（对齐 iOS StreamOrder）
  List<StreamKind> streamOrder = [...StreamKind.values];
  final Set<StreamKind> hiddenStreams = {};

  /// 同城城市与搜索历史（持久化）
  String nearbyCityCode = '110000';
  String nearbyCityName = '北京';
  final List<String> searchHistory = [];

  final Map<StreamKind, StreamFeed> _feeds = {
    for (final s in StreamKind.values) s: StreamFeed(),
  };

  final Set<String> likedIds = {};
  final Set<String> collectedIds = {};
  final Set<String> followedIds = {};

  String? notice;
  Timer? _noticeTimer;
  Timer? _saveTimer;
  bool _disposed = false;
  bool _settingsLoaded = false;

  List<StreamKind> get shownStreams {
    final list = streamOrder.where((s) => !hiddenStreams.contains(s)).toList();
    if (list.isEmpty) return [StreamKind.recommended];
    return list;
  }

  StreamFeed feedOf(StreamKind s) => _feeds[s]!;
  List<Post> postsOf(StreamKind s) => _feeds[s]!.posts;

  /// 当前流的作品列表（推荐/关注/同城/直播各自独立）
  List<Post> get posts => _feeds[stream]!.posts;

  bool get loadingFeed => _feeds[stream]!.loading;
  bool get loadingMore => _feeds[stream]!.loadingMore;
  bool get usingRealFeed {
    final list = _feeds[stream]!.posts;
    return list.isNotEmpty && list.any((p) => p.isReal);
  }

  bool get isLoggedIn => bridge.isLoggedIn;

  int get allUnread => 0;

  void _onBridgeChanged() {
    notifyListeners();
  }

  bool isLiked(Post post) => likedIds.contains(post.id);
  bool isCollected(Post post) => collectedIds.contains(post.id);
  bool isFollowed(Author author) => followedIds.contains(author.id);

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  // ===== 设置持久化（对应 iOS UserDefaults）=====

  Future<File?> _settingsFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}${Platform.pathSeparator}awe_settings.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadSettings() async {
    try {
      final file = await _settingsFile();
      if (file == null || !await file.exists()) {
        _settingsLoaded = true;
        _normalizeStreamOrder();
        return;
      }
      final raw = jsonDecode(await file.readAsString());
      if (raw is Map<String, dynamic>) {
        final app = raw['appearance'] as String?;
        appearance = AweAppearance.values.firstWhere(
          (e) => e.name == app,
          orElse: () => appearance,
        );
        final gq = raw['glassQuality'];
        glassQuality = switch (gq) {
          'off' => null,
          'standard' => LiquidGlassQuality.standard,
          'ultra' => LiquidGlassQuality.ultra,
          _ => glassQuality,
        };
        useFloatingDock = raw['floatingDock'] == true;
        autoPlayNext = raw['autoPlayNext'] == true;
        feedSource = raw['feedSource'] == 'app' ? FeedSource.app : FeedSource.web;
        clarityPref = (raw['clarityPref'] ?? 'auto').toString();
        danmakuOn = raw['danmakuOn'] != false;
        danmakuLanes = ((raw['danmakuLanes'] as num?)?.toInt() ?? 4).clamp(1, 8);
        hideBadges = raw['hideBadges'] == true;
        glassTransparency = ((raw['glassTransparency'] as num?)?.toDouble() ?? 0.5)
            .clamp(0.0, 1.0);
        AweGlassTuning.setTransparency(glassTransparency);
        nearbyCityCode = (raw['nearbyCityCode'] ?? '110000').toString();
        nearbyCityName = (raw['nearbyCityName'] ?? '北京').toString();
        if (raw['searchHistory'] is List) {
          searchHistory
            ..clear()
            ..addAll((raw['searchHistory'] as List)
                .map((e) => e.toString())
                .where((e) => e.isNotEmpty));
        }
        final order = (raw['streamOrder'] is List)
            ? (raw['streamOrder'] as List)
                .map((e) => StreamKind.values.where((s) => s.name == e))
                .expand((e) => e)
                .toList()
            : <StreamKind>[];
        streamOrder = [...order, ...StreamKind.values.where((s) => !order.contains(s))];
        hiddenStreams
          ..clear()
          ..addAll(
            (raw['hiddenStreams'] is List)
                ? (raw['hiddenStreams'] as List)
                    .map((e) => StreamKind.values.where((s) => s.name == e))
                    .expand((e) => e)
                : const <StreamKind>[],
          );
        _normalizeStreamOrder();
      }
    } catch (_) {
      // 配置损坏时退回默认
      _normalizeStreamOrder();
    } finally {
      _settingsLoaded = true;
    }
    notifyListeners();
  }

  void _normalizeStreamOrder() {
    streamOrder = [
      ...streamOrder,
      ...StreamKind.values.where((s) => !streamOrder.contains(s)),
    ];
    if (shownStreams.isEmpty) hiddenStreams.clear();
    if (hiddenStreams.contains(stream)) stream = shownStreams.first;
  }

  void _scheduleSave() {
    if (!_settingsLoaded) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), _saveSettings);
  }

  Future<void> _saveSettings() async {
    try {
      final file = await _settingsFile();
      if (file == null) return;
      final map = <String, dynamic>{
        'appearance': appearance.name,
        'glassQuality': glassQuality == null
            ? 'off'
            : (glassQuality == LiquidGlassQuality.ultra ? 'ultra' : 'standard'),
        'floatingDock': useFloatingDock,
        'autoPlayNext': autoPlayNext,
        'feedSource': feedSource.name,
        'clarityPref': clarityPref,
        'danmakuOn': danmakuOn,
        'danmakuLanes': danmakuLanes,
        'hideBadges': hideBadges,
        'glassTransparency': glassTransparency,
        'streamOrder': streamOrder.map((e) => e.name).toList(),
        'hiddenStreams': hiddenStreams.map((e) => e.name).toList(),
        'nearbyCityCode': nearbyCityCode,
        'nearbyCityName': nearbyCityName,
        'searchHistory': searchHistory,
      };
      await file.writeAsString(jsonEncode(map), flush: true);
    } catch (_) {
      // 写入失败不影响使用
    }
  }

  // ===== 登录 / 退出 =====

  Future<void> onLoginSuccess() async {
    showNotice('登录成功，正在更新推荐流…');
    await bridge.reload();
    await bridge.waitReady();
    await bridge.checkLogin();
    for (final s in StreamKind.values) {
      _feeds[s]!.loaded = false;
      _feeds[s]!.hasMore = true;
      _feeds[s]!.cursor = '0';
    }
    await loadRealFeed(notifyOnSuccess: true);
  }

  Future<void> logout() async {
    await bridge.clearCookiesAndLogout();
    likedIds.clear();
    collectedIds.clear();
    followedIds.clear();
    for (final s in StreamKind.values) {
      _feeds[s]!.loaded = false;
      _feeds[s]!.posts = const [];
      _feeds[s]!.epoch++;
    }
    showNotice('已退出登录');
    notifyListeners();
    await loadRealFeed();
  }

  // ===== 四条流的数据加载（对应 FeedModel）=====

  /// 按流拉取一批内容
  Future<({List<Post> posts, String cursor, bool hasMore})> _fetchStreamPage(
    StreamKind kind, {
    String cursor = '0',
  }) async {
    switch (kind) {
      case StreamKind.recommended:
        List<Post> fetched = const [];
        if (feedSource == FeedSource.web && bridge.isReady) {
          try {
            fetched = await bridge.fetchRecommendedFeed();
          } catch (_) {
            fetched = const [];
          }
        }
        if (fetched.isEmpty) {
          try {
            fetched = await AppFeed.fetchHomeFeed();
          } catch (_) {
            fetched = const [];
          }
        }
        if (fetched.isEmpty) {
          try {
            fetched = await AppFeed.fetchRealPosts();
          } catch (_) {
            fetched = const [];
          }
        }
        return (posts: fetched, cursor: cursor, hasMore: true);
      case StreamKind.following:
        // 关注流需要登录；未登录时由页面引导登录
        if (!bridge.isLoggedIn) {
          return (posts: const <Post>[], cursor: cursor, hasMore: false);
        }
        try {
          final page = await bridge.fetchFollowingFeed(cursor: cursor);
          return (posts: page.items, cursor: page.cursor, hasMore: page.hasMore);
        } catch (_) {
          return (posts: const <Post>[], cursor: cursor, hasMore: false);
        }
      case StreamKind.nearby:
        try {
          final posts = await AppFeed.fetchNearby(city: nearbyCityCode);
          if (posts.isNotEmpty) {
            return (posts: posts, cursor: cursor, hasMore: true);
          }
          final fallback = await AppFeed.fetchRealPosts();
          return (posts: fallback, cursor: cursor, hasMore: true);
        } catch (_) {
          return (posts: const <Post>[], cursor: cursor, hasMore: false);
        }
      case StreamKind.live:
        // 直播流由直播网格单独展示
        return (posts: const <Post>[], cursor: cursor, hasMore: false);
    }
  }

  /// 对齐 FeedModel.loadIfNeeded：只在尚未加载时拉第一页
  Future<void> ensureStreamLoaded(StreamKind kind) async {
    final feed = _feeds[kind]!;
    if (feed.loaded || feed.loading) return;
    await _loadStream(kind);
  }

  /// 拉取指定流（供多面墙各自下拉刷新）
  Future<void> refreshStream(
    StreamKind kind, {
    bool notifyOnSuccess = false,
  }) async {
    await _loadStream(kind, notifyOnSuccess: notifyOnSuccess, force: true);
  }

  /// 切换同城城市（对齐 iOS Regions.json 选择）
  void setNearbyCity(String code, String name) {
    if (nearbyCityCode == code && nearbyCityName == name) return;
    nearbyCityCode = code;
    nearbyCityName = name;
    final feed = _feeds[StreamKind.nearby]!;
    feed.loaded = false;
    feed.posts = const [];
    feed.epoch++;
    notifyListeners();
    _scheduleSave();
    showNotice('已切换到 $name');
    if (stream == StreamKind.nearby) {
      refreshStream(StreamKind.nearby);
    }
  }

  /// 记录搜索历史（去重、最多 10 条、持久化）
  void addSearchHistory(String word) {
    final w = word.trim();
    if (w.isEmpty) return;
    searchHistory.remove(w);
    searchHistory.insert(0, w);
    if (searchHistory.length > 10) searchHistory.removeRange(10, searchHistory.length);
    notifyListeners();
    _scheduleSave();
  }

  void clearSearchHistory() {
    searchHistory.clear();
    notifyListeners();
    _scheduleSave();
  }

  /// 拉取当前流（下拉刷新 / 登录后刷新）
  Future<void> loadRealFeed({bool notifyOnSuccess = false}) async {
    await _loadStream(stream, notifyOnSuccess: notifyOnSuccess, force: true);
  }

  Future<void> _loadStream(
    StreamKind kind, {
    bool notifyOnSuccess = false,
    bool force = false,
  }) async {
    final feed = _feeds[kind]!;
    if (feed.loading) return;
    if (!force && feed.loaded && feed.posts.isNotEmpty) return;
    final epoch = ++feed.epoch;
    feed.loading = true;
    notifyListeners();
    try {
      final page = await _fetchStreamPage(kind, cursor: '0');
      if (_disposed || feed.epoch != epoch) return;
      if (page.posts.isNotEmpty) {
        feed.posts = page.posts;
        feed.loaded = true;
        feed.hasMore = page.hasMore;
        feed.cursor = page.cursor;
        for (final p in page.posts) {
          if (p.userDigged) likedIds.add(p.id);
          if (p.isCollected) collectedIds.add(p.id);
        }
        if (kind == stream) lastWatchedIndex = 0;
        if (notifyOnSuccess) {
          showNotice('已加载 ${page.posts.length} 条真实内容');
        }
      } else {
        feed.loaded = true;
        feed.hasMore = page.hasMore;
        if (feed.posts.isEmpty) feed.posts = const [];
        if (notifyOnSuccess) {
          if (kind == StreamKind.following && !bridge.isLoggedIn) {
            showNotice('登录后查看关注流');
          } else {
            showNotice('暂未拉取到内容，请稍后重试');
          }
        }
      }
    } catch (e) {
      if (notifyOnSuccess && !_disposed) {
        showNotice('拉取内容失败：$e');
      }
    } finally {
      if (!_disposed && feed.epoch == epoch) {
        feed.loading = false;
        notifyListeners();
      }
    }
  }

  /// 触底加载更多（按流独立分页，去重追加）
  Future<void> loadMoreFeed() async {
    final kind = stream;
    final feed = _feeds[kind]!;
    if (feed.loading || feed.loadingMore || !feed.hasMore) return;
    if (kind == StreamKind.live) return;
    if (kind == StreamKind.following && !bridge.isLoggedIn) return;
    if (kind == StreamKind.nearby && feed.posts.isEmpty) return;
    final epoch = feed.epoch;
    feed.loadingMore = true;
    try {
      final page = await _fetchStreamPage(kind, cursor: feed.cursor);
      if (_disposed || feed.epoch != epoch) return;
      final existing = feed.posts.map((p) => p.id).toSet();
      final fresh = page.posts.where((p) => existing.add(p.id)).toList();
      if (fresh.isNotEmpty) {
        feed.posts = [...feed.posts, ...fresh];
        feed.cursor = page.cursor;
        feed.hasMore = page.hasMore;
        for (final p in fresh) {
          if (p.userDigged) likedIds.add(p.id);
          if (p.isCollected) collectedIds.add(p.id);
        }
        notifyListeners();
      } else if (!page.hasMore) {
        feed.hasMore = false;
      }
    } catch (_) {
      // 静默失败，下次滑到末尾会再次尝试
    } finally {
      feed.loadingMore = false;
    }
  }

  // ===== 点赞 / 收藏 / 关注 =====

  /// 真点赞 / 取消点赞（乐观更新 + 真实 API 回执校验 + 失败回滚 + 未登录跳登录页）
  Future<void> toggleLike(Post post) async {
    if (!isLoggedIn) {
      showNotice('请先登录抖音');
      open(AppRoute.login);
      return;
    }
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
    if (!isLoggedIn) {
      showNotice('请先登录抖音');
      open(AppRoute.login);
      return;
    }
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
    if (!isLoggedIn) {
      showNotice('请先登录抖音');
      open(AppRoute.login);
      return;
    }
    final willFollow = !followedIds.contains(author.id);
    if (willFollow) {
      followedIds.add(author.id);
    } else {
      followedIds.remove(author.id);
    }
    notifyListeners();

    final uid = author.uid;
    if (uid == null || uid.isEmpty) {
      showNotice('缺少用户信息，无法关注');
      return;
    }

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

  // ===== 路由 =====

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

  // ===== 状态设置 =====

  void setStream(StreamKind next) {
    if (stream == next) return;
    // 直播流交给直播页/直播网格，不在播放页切过去
    if (next == StreamKind.live && stack.isNotEmpty) {
      // 在外层页面（墙/播放页）由调用方决定；这里允许切换，页面自行渲染占位
    }
    stream = next;
    lastWatchedIndex = 0;
    notifyListeners();
    ensureStreamLoaded(next);
  }

  void setAppearance(AweAppearance next) {
    appearance = next;
    notifyListeners();
    _scheduleSave();
  }

  void setGlassQuality(LiquidGlassQuality? next) {
    glassQuality = next;
    notifyListeners();
    _scheduleSave();
  }

  void setGlassTransparency(double value) {
    final next = value.clamp(0.0, 1.0);
    if (glassTransparency == next) return;
    glassTransparency = next;
    AweGlassTuning.setTransparency(next);
    notifyListeners();
    _scheduleSave();
  }

  void setUseFloatingDock(bool value) {
    useFloatingDock = value;
    notifyListeners();
    _scheduleSave();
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
    _scheduleSave();
    _feeds[StreamKind.recommended]!.loaded = false;
    loadRealFeed(notifyOnSuccess: true);
  }

  void setAutoPlayNext(bool value) {
    autoPlayNext = value;
    notifyListeners();
    _scheduleSave();
  }

  void setClarityPref(String next) {
    clarityPref = next;
    notifyListeners();
    _scheduleSave();
  }

  void setDanmakuOn(bool value) {
    danmakuOn = value;
    notifyListeners();
    _scheduleSave();
  }

  void setDanmakuLanes(int value) {
    danmakuLanes = value.clamp(1, 8);
    notifyListeners();
    _scheduleSave();
  }

  void setHideBadges(bool value) {
    hideBadges = value;
    notifyListeners();
    _scheduleSave();
  }

  void toggleStreamVisible(StreamKind kind, bool visible) {
    if (visible) {
      hiddenStreams.remove(kind);
    } else if (shownStreams.length > 1) {
      hiddenStreams.add(kind);
      if (stream == kind) stream = shownStreams.first;
    } else {
      showNotice('至少保留一个频道');
    }
    notifyListeners();
    _scheduleSave();
  }

  void moveStream(int from, int to) {
    if (from < 0 || from >= streamOrder.length) return;
    if (to < 0 || to >= streamOrder.length) return;
    final item = streamOrder.removeAt(from);
    streamOrder.insert(to, item);
    notifyListeners();
    _scheduleSave();
  }

  void dismissResume() {
    showResumePill = false;
    notifyListeners();
  }

  void showNotice(String message) {
    if (_disposed) return;
    _noticeTimer?.cancel();
    notice = message;
    notifyListeners();
    _noticeTimer = Timer(const Duration(seconds: 2), () {
      if (_disposed) return;
      notice = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _noticeTimer?.cancel();
    _saveTimer?.cancel();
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

  static AppRouter of(BuildContext context, {bool listen = true}) {
    final scope = listen
        ? context.dependOnInheritedWidgetOfExactType<RouterScope>()
        : context.getInheritedWidgetOfExactType<RouterScope>();
    assert(scope != null, 'RouterScope not found in context');
    return scope!.notifier!;
  }
}
