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
import '../core/inbox.dart';
import '../core/native_im.dart';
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
    this.zoomFrom,
    this.liveTarget,
    this.liveLineup,
    this.imConversation,
  });

  final AppRouteType type;
  final int? postIndex;
  final Author? author;
  final List<Post>? posts;
  final String? chatTitle;

  /// 进入直播间时携带的房间与同批推荐列表（上下滑切换）
  final LiveRoom? liveTarget;
  final List<LiveRoom>? liveLineup;

  /// 进入私信会话时携带的会话对象
  final ImConversation? imConversation;

  /// 从源矩形（如首页「回到刚才的视频」胶囊）放大的 zoom 转场起点；
  /// 为 null 时走普通卡片页滑入。
  final Rect? zoomFrom;

  /// 主播放页（带频道栏与完整侧边工具）；可带起始作品下标，
  /// 供首页「回到刚才的视频」直接回到上次看的那条。
  static AppRoute feed([int index = 0, Rect? zoomFrom]) =>
      AppRoute._(AppRouteType.feed, postIndex: index, zoomFrom: zoomFrom);
  static const wall = AppRoute._(AppRouteType.wall);
  static const live = AppRoute._(AppRouteType.live);
  static AppRoute liveRoom(LiveRoom room, {List<LiveRoom> rooms = const []}) =>
      AppRoute._(AppRouteType.live, liveTarget: room, liveLineup: rooms);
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
  static AppRoute chat(ImConversation conversation) => AppRoute._(
    AppRouteType.chat,
    chatTitle: conversation.displayName,
    imConversation: conversation,
  );

  Widget buildScreen() {
    switch (type) {
      case AppRouteType.feed:
        return WatchScreen(isMain: true, initialIndex: postIndex ?? 0);
      case AppRouteType.wall:
        return const WallScreen();
      case AppRouteType.live:
        return LiveRoomScreen(
          initialRoom: liveTarget,
          rooms: liveLineup ?? const [],
        );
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
        return ChatScreen(
          conversation: imConversation,
          title: chatTitle ?? '私信',
        );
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
    Inbox.instance.addListener(notifyListeners);
    NativeIm.instance.bind(bridge);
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

  /// 液态玻璃视频动态渲染开关：false = 静态（默认，不随视频动态重绘），
  /// true = 动态（每 33ms 抓取视频小图驱动玻璃实时折射）。
  bool glassDynamic = false;
  bool useFloatingDock = false;
  bool showResumePill = true;
  bool autoPlayNext = false;

  /// 对齐 AppFeed.swift:67-73：默认走 Web 推荐流（登录后），失败自动回退匿名 App 推荐流
  FeedSource feedSource = FeedSource.web;
  int lastWatchedIndex = 0;
  StreamKind lastWatchedStream = StreamKind.recommended;
  String? lastWatchedPostId;

  /// 清晰度偏好（设置页使用）：auto / 标清 / 高清 / 超清
  String clarityPref = 'auto';
  bool danmakuOn = true;
  int danmakuLanes = 4;
  double danmakuFontSize = 17;
  double danmakuOpacity = 0.95;
  double danmakuVertical = 0;
  int danmakuSolidColor = 0xFFFFFF;
  String danmakuColorMode = 'solid';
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
  final Map<String, Object> _likePending = {};
  final Map<String, Object> _collectPending = {};
  final Map<String, Object> _followPending = {};
  int _interactionEpoch = 0;

  String? notice;
  Timer? _noticeTimer;
  Timer? _saveTimer;
  bool _disposed = false;
  bool _authTransition = false;
  int _authEpoch = 0;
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

  int get allUnread => Inbox.instance.unread;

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
    var migrateGlassQuality = false;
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
        final glassQualityVersion =
            (raw['glassQualityVersion'] as num?)?.toInt() ?? 0;
        // v2：恢复实时动态液态玻璃的完整质量。v1 曾把 ultra 强制迁回 standard，
        // 这里把旧版本保存的 standard 一并升回 ultra（关闭仍尊重用户选择）。
        migrateGlassQuality = glassQualityVersion < 2;
        glassQuality = switch (gq) {
          'off' => null,
          'standard' when glassQualityVersion >= 2 =>
            LiquidGlassQuality.standard,
          _ => LiquidGlassQuality.ultra,
        };
        useFloatingDock = raw['floatingDock'] == true;
        autoPlayNext = raw['autoPlayNext'] == true;
        feedSource = raw['feedSource'] == 'app'
            ? FeedSource.app
            : FeedSource.web;
        clarityPref = (raw['clarityPref'] ?? 'auto').toString();
        danmakuOn = raw['danmakuOn'] != false;
        danmakuLanes = ((raw['danmakuLanes'] as num?)?.toInt() ?? 4).clamp(
          1,
          10,
        );
        danmakuFontSize = ((raw['danmakuFontSize'] as num?)?.toDouble() ?? 17)
            .clamp(14, 20);
        danmakuOpacity = ((raw['danmakuOpacity'] as num?)?.toDouble() ?? 0.95)
            .clamp(0.3, 1);
        danmakuVertical = ((raw['danmakuVertical'] as num?)?.toDouble() ?? 0)
            .clamp(-1, 1);
        danmakuSolidColor =
            ((raw['danmakuSolidColor'] as num?)?.toInt() ?? 0xFFFFFF) &
            0xFFFFFF;
        final dcm = (raw['danmakuColorMode'] ?? 'solid').toString();
        danmakuColorMode = const ['solid', 'random', 'rainbow'].contains(dcm)
            ? dcm
            : 'solid';
        hideBadges = raw['hideBadges'] == true;
        glassTransparency =
            ((raw['glassTransparency'] as num?)?.toDouble() ?? 0.5).clamp(
              0.0,
              1.0,
            );
        AweGlassTuning.setTransparency(glassTransparency);
        glassDynamic = raw['glassDynamic'] == true;
        nearbyCityCode = (raw['nearbyCityCode'] ?? '110000').toString();
        nearbyCityName = (raw['nearbyCityName'] ?? '北京').toString();
        if (raw['searchHistory'] is List) {
          searchHistory
            ..clear()
            ..addAll(
              (raw['searchHistory'] as List)
                  .map((e) => e.toString())
                  .where((e) => e.isNotEmpty),
            );
        }
        final order = (raw['streamOrder'] is List)
            ? (raw['streamOrder'] as List)
                  .map((e) => StreamKind.values.where((s) => s.name == e))
                  .expand((e) => e)
                  .toList()
            : <StreamKind>[];
        streamOrder = [
          ...order,
          ...StreamKind.values.where((s) => !order.contains(s)),
        ];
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
      if (migrateGlassQuality) _scheduleSave();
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
        'glassQualityVersion': 2,
        'floatingDock': useFloatingDock,
        'autoPlayNext': autoPlayNext,
        'feedSource': feedSource.name,
        'clarityPref': clarityPref,
        'danmakuOn': danmakuOn,
        'danmakuLanes': danmakuLanes,
        'danmakuFontSize': danmakuFontSize,
        'danmakuOpacity': danmakuOpacity,
        'danmakuVertical': danmakuVertical,
        'danmakuSolidColor': danmakuSolidColor,
        'danmakuColorMode': danmakuColorMode,
        'hideBadges': hideBadges,
        'glassTransparency': glassTransparency,
        'glassDynamic': glassDynamic,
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

  void _invalidateFeed(
    StreamKind kind, {
    bool clearPosts = false,
    bool resetPagination = true,
  }) {
    final feed = _feeds[kind]!;
    feed.epoch++;
    feed.loading = false;
    feed.loadingMore = false;
    feed.loaded = false;
    if (clearPosts) feed.posts = const [];
    if (resetPagination) {
      feed.cursor = '0';
      feed.hasMore = true;
    }
  }

  void _invalidateAllFeeds({bool clearPosts = false}) {
    for (final kind in StreamKind.values) {
      _invalidateFeed(kind, clearPosts: clearPosts);
    }
  }

  Future<void> onLoginSuccess() async {
    final authEpoch = ++_authEpoch;
    _authTransition = true;
    _interactionEpoch++;
    _likePending.clear();
    _collectPending.clear();
    _followPending.clear();
    // 登录完成后重新以当前账号服务端数据为准，避免沿用上一个账号的本地关系状态。
    likedIds.clear();
    collectedIds.clear();
    followedIds.clear();
    // 登录可能是切换账号；让上一个账号仍在途中的收件箱请求立即失效。
    Inbox.instance.reset();
    _invalidateAllFeeds();
    showNotice('登录成功，正在更新推荐流…');
    notifyListeners();
    try {
      await bridge.reload();
      await bridge.waitReady();
      await bridge.checkLogin();
      // 登录页面重载期间可能有 UI 触发的预加载，再次作废这些过渡请求。
      _invalidateAllFeeds();
    } finally {
      if (_authEpoch == authEpoch) _authTransition = false;
    }
    if (_disposed || _authEpoch != authEpoch) return;
    await refreshStream(stream, notifyOnSuccess: true);
  }

  Future<void> logout() async {
    final authEpoch = ++_authEpoch;
    _authTransition = true;
    _interactionEpoch++;
    _likePending.clear();
    _collectPending.clear();
    _followPending.clear();
    likedIds.clear();
    collectedIds.clear();
    followedIds.clear();
    _invalidateAllFeeds(clearPosts: true);
    Inbox.instance.reset();
    notifyListeners();
    try {
      await bridge.clearCookiesAndLogout();
    } finally {
      if (_authEpoch == authEpoch) _authTransition = false;
    }
    if (_disposed || _authEpoch != authEpoch) return;
    showNotice('已退出登录');
    await refreshStream(stream);
  }

  // ===== 四条流的数据加载（对应 FeedModel）=====

  /// 按流拉取一页内容。所有分页游标都来自服务端响应或该接口定义的
  /// refresh_index；本地兜底数据只作为一次性结果，不伪造后续页。
  Future<({List<Post> posts, String cursor, bool hasMore})> _fetchStreamPage(
    StreamKind kind, {
    String cursor = '0',
  }) async {
    final source = feedSource;
    final cityCode = nearbyCityCode;
    switch (kind) {
      case StreamKind.recommended:
        final useAppCursor = cursor.startsWith('app:');
        final useWebCursor = cursor.startsWith('web:');
        final isFirstPage = cursor == '0';
        // 未登录时网页推荐流只有游客兜底内容（泛生活/中老年居多），优先走匿名
        // App 推荐流（竖屏短视频、内容多样）；登录后仍用网页推荐流跟随账号喜好。
        final preferWeb =
            source == FeedSource.web &&
            !useAppCursor &&
            (bridge.isLoggedIn || useWebCursor);
        if (preferWeb && bridge.isReady) {
          final apiCursor = useWebCursor ? cursor.substring(4) : cursor;
          try {
            final page = await bridge.fetchRecommendedFeedPage(
              cursor: apiCursor,
            );
            if (page.items.isNotEmpty || page.hasMore || !isFirstPage) {
              return (
                posts: page.items,
                cursor: 'web:${page.cursor}',
                hasMore: page.hasMore,
              );
            }
          } catch (_) {
            // 只有第一页允许切换数据源；中途失败保留游标，让触底加载可重试。
            if (!isFirstPage) rethrow;
          }
        } else if (useWebCursor && !bridge.isReady) {
          throw StateError('推荐流签名页暂不可用');
        }

        final appCursor = useAppCursor ? cursor.substring(4) : '0';
        try {
          final page = await AppFeed.fetchHomeFeedPage(cursor: appCursor);
          if (page.items.isNotEmpty || page.hasMore || !isFirstPage) {
            return (
              posts: page.items,
              cursor: 'app:${page.cursor}',
              hasMore: page.hasMore,
            );
          }
        } catch (_) {
          // 后续页失败保留原游标，交由 loadMoreFeed 在下次触底时重试。
          if (!isFirstPage) rethrow;
        }
        try {
          final fallback = await AppFeed.fetchRealPosts();
          return (posts: fallback, cursor: cursor, hasMore: false);
        } catch (_) {
          return (posts: const <Post>[], cursor: cursor, hasMore: false);
        }
      case StreamKind.following:
        if (!bridge.isLoggedIn) {
          return (posts: const <Post>[], cursor: cursor, hasMore: false);
        }
        try {
          final page = await bridge.fetchFollowingFeed(cursor: cursor);
          return (
            posts: page.items,
            cursor: page.cursor,
            hasMore: page.hasMore,
          );
        } catch (_) {
          if (cursor != '0') rethrow;
          return (posts: const <Post>[], cursor: cursor, hasMore: false);
        }
      case StreamKind.nearby:
        try {
          final page = await AppFeed.fetchNearbyPage(
            city: cityCode,
            cursor: cursor,
          );
          if (page.items.isNotEmpty || page.hasMore || cursor != '0') {
            return (
              posts: page.items,
              cursor: page.cursor,
              hasMore: page.hasMore,
            );
          }
        } catch (_) {
          // 第一页同城接口失败时才回退一次性内容；后续页保留游标供重试。
          if (cursor != '0') rethrow;
        }
        try {
          final fallback = await AppFeed.fetchRealPosts(city: cityCode);
          return (posts: fallback, cursor: cursor, hasMore: false);
        } catch (_) {
          return (posts: const <Post>[], cursor: cursor, hasMore: false);
        }
      case StreamKind.live:
        return (posts: const <Post>[], cursor: cursor, hasMore: false);
    }
  }

  /// 对齐 FeedModel.loadIfNeeded：只在尚未加载时拉第一页
  Future<void> ensureStreamLoaded(StreamKind kind) async {
    if (_authTransition || _disposed) return;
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
    _invalidateFeed(StreamKind.nearby, clearPosts: true);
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
    if (searchHistory.length > 10) {
      searchHistory.removeRange(10, searchHistory.length);
    }
    notifyListeners();
    _scheduleSave();
  }

  void removeSearchHistory(String word) {
    if (searchHistory.remove(word)) {
      notifyListeners();
      _scheduleSave();
    }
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
    if (_authTransition || _disposed) return;
    final feed = _feeds[kind]!;
    if (feed.loading && !force) return;
    if (!force && feed.loaded && feed.posts.isNotEmpty) return;

    // force=true 表示用新请求替换旧请求；epoch 令旧响应失效。
    final epoch = ++feed.epoch;
    feed.loading = true;
    feed.loadingMore = false;
    feed.cursor = '0';
    final requestedCursor = feed.cursor;
    notifyListeners();
    try {
      final page = await _fetchStreamPage(kind, cursor: requestedCursor);
      if (_disposed || feed.epoch != epoch) return;
      feed.cursor = page.cursor;
      feed.hasMore = page.hasMore;
      if (page.posts.isNotEmpty) {
        feed.posts = page.posts;
        feed.loaded = true;
        for (final post in page.posts) {
          // 刷新回包不能覆盖尚未完成的乐观写操作。
          if (!_likePending.containsKey(post.id)) {
            if (post.userDigged) {
              likedIds.add(post.id);
            } else {
              likedIds.remove(post.id);
            }
          }
          if (!_collectPending.containsKey(post.id)) {
            if (post.isCollected) {
              collectedIds.add(post.id);
            } else {
              collectedIds.remove(post.id);
            }
          }
        }
        if (kind == lastWatchedStream) {
          if (lastWatchedPostId != null) {
            final found = page.posts.indexWhere(
              (p) => p.id == lastWatchedPostId,
            );
            lastWatchedIndex = found >= 0 ? found : 0;
            if (found < 0) lastWatchedPostId = null;
          } else {
            lastWatchedIndex = 0;
          }
        }
        if (notifyOnSuccess) {
          showNotice('已加载 ${page.posts.length} 条真实内容');
        }
      } else {
        feed.loaded = true;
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
      if (notifyOnSuccess && !_disposed && feed.epoch == epoch) {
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
    if (_authTransition || _disposed) return;
    final kind = stream;
    final feed = _feeds[kind]!;
    if (feed.loading || feed.loadingMore || !feed.hasMore) return;
    if (kind == StreamKind.live) return;
    if (kind == StreamKind.following && !bridge.isLoggedIn) return;

    final epoch = feed.epoch;
    final requestedCursor = feed.cursor;
    feed.loadingMore = true;
    notifyListeners();
    try {
      final page = await _fetchStreamPage(kind, cursor: requestedCursor);
      if (_disposed || feed.epoch != epoch) return;

      final existing = feed.posts.map((post) => post.id).toSet();
      final fresh = page.posts.where((post) => existing.add(post.id)).toList();
      final cursorAdvanced = page.cursor != requestedCursor;
      feed.cursor = page.cursor;
      // 不允许服务端游标停滞时无限重复请求同一页。
      feed.hasMore = page.hasMore && cursorAdvanced;
      if (fresh.isNotEmpty) {
        feed.posts = [...feed.posts, ...fresh];
        for (final post in fresh) {
          if (!_likePending.containsKey(post.id)) {
            if (post.userDigged) {
              likedIds.add(post.id);
            } else {
              likedIds.remove(post.id);
            }
          }
          if (!_collectPending.containsKey(post.id)) {
            if (post.isCollected) {
              collectedIds.add(post.id);
            } else {
              collectedIds.remove(post.id);
            }
          }
        }
      }
      if (fresh.isNotEmpty || !feed.hasMore) notifyListeners();
    } catch (_) {
      // 保留游标和 hasMore，允许下次触底重试。
    } finally {
      if (!_disposed && feed.epoch == epoch) {
        feed.loadingMore = false;
        notifyListeners();
      }
    }
  }

  // ===== 点赞 / 收藏 / 关注 =====

  /// 真点赞 / 取消点赞。单个作品同一时刻只允许一个写请求，避免回执乱序。
  Future<void> toggleLike(Post post) async {
    if (_authTransition || _disposed) return;
    if (!isLoggedIn) {
      showNotice('请先登录抖音');
      open(AppRoute.login);
      return;
    }
    if (_likePending.containsKey(post.id)) return;
    final willLike = !likedIds.contains(post.id);
    final token = Object();
    final actionEpoch = _interactionEpoch;
    if (post.isReal) _likePending[post.id] = token;
    if (willLike) {
      likedIds.add(post.id);
    } else {
      likedIds.remove(post.id);
    }
    notifyListeners();
    if (!post.isReal || _disposed || actionEpoch != _interactionEpoch) return;
    try {
      final result = await bridge.digg(
        post.id,
        like: willLike,
        itemType: post.diggItemType,
      );
      if (_disposed || actionEpoch != _interactionEpoch) return;
      if (result.needsLogin) {
        _revertLike(post.id, willLike);
        showNotice('请先登录抖音');
        open(AppRoute.login);
      } else if (!result.isOk) {
        _revertLike(post.id, willLike);
        showNotice(result.message.isEmpty ? '点赞失败' : result.message);
      }
    } catch (e) {
      if (!_disposed && actionEpoch == _interactionEpoch) {
        _revertLike(post.id, willLike);
        showNotice('点赞失败：$e');
      }
    } finally {
      if (identical(_likePending[post.id], token)) {
        _likePending.remove(post.id);
      }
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

  /// 真收藏 / 取消收藏。
  Future<void> toggleCollect(Post post) async {
    if (_authTransition || _disposed) return;
    if (!isLoggedIn) {
      showNotice('请先登录抖音');
      open(AppRoute.login);
      return;
    }
    if (_collectPending.containsKey(post.id)) return;
    final willAdd = !collectedIds.contains(post.id);
    final token = Object();
    final actionEpoch = _interactionEpoch;
    if (post.isReal) _collectPending[post.id] = token;
    if (willAdd) {
      collectedIds.add(post.id);
    } else {
      collectedIds.remove(post.id);
    }
    notifyListeners();
    if (!post.isReal || _disposed || actionEpoch != _interactionEpoch) return;
    try {
      final result = await bridge.collect(post.id, add: willAdd);
      if (_disposed || actionEpoch != _interactionEpoch) return;
      if (result.needsLogin) {
        _revertCollect(post.id, willAdd);
        showNotice('请先登录抖音');
        open(AppRoute.login);
      } else if (!result.isOk) {
        _revertCollect(post.id, willAdd);
        showNotice(result.message.isEmpty ? '收藏失败' : result.message);
      }
    } catch (e) {
      if (!_disposed && actionEpoch == _interactionEpoch) {
        _revertCollect(post.id, willAdd);
        showNotice('收藏失败：$e');
      }
    } finally {
      if (identical(_collectPending[post.id], token)) {
        _collectPending.remove(post.id);
      }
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

  /// 真关注 / 取消关注。必须先验证 UID，再更新本地乐观状态。
  Future<void> toggleFollow(Author author) async {
    if (_authTransition || _disposed) return;
    if (!isLoggedIn) {
      showNotice('请先登录抖音');
      open(AppRoute.login);
      return;
    }
    final uid = author.uid;
    if (uid == null || uid.isEmpty) {
      showNotice('缺少用户信息，无法关注');
      return;
    }
    if (_followPending.containsKey(author.id)) return;

    final willFollow = !followedIds.contains(author.id);
    final token = Object();
    final actionEpoch = _interactionEpoch;
    _followPending[author.id] = token;
    if (willFollow) {
      followedIds.add(author.id);
    } else {
      followedIds.remove(author.id);
    }
    notifyListeners();
    if (_disposed || actionEpoch != _interactionEpoch) return;
    try {
      final result = await bridge.followUser(uid, follow: willFollow);
      if (_disposed || actionEpoch != _interactionEpoch) return;
      if (result.needsLogin) {
        _revertFollow(author.id, willFollow);
        showNotice('请先登录抖音');
        open(AppRoute.login);
      } else if (!result.isOk) {
        _revertFollow(author.id, willFollow);
        showNotice(result.message.isEmpty ? '操作失败' : result.message);
      }
    } catch (e) {
      if (!_disposed && actionEpoch == _interactionEpoch) {
        _revertFollow(author.id, willFollow);
        showNotice('关注失败：$e');
      }
    } finally {
      if (identical(_followPending[author.id], token)) {
        _followPending.remove(author.id);
      }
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
    if (_authTransition || _disposed) return;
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
      stack.isNotEmpty &&
      (stack.last.type == AppRouteType.feed ||
          stack.last.type == AppRouteType.watch ||
          stack.last.type == AppRouteType.live);

  /// 启动首帧是否已经推入主播放页（在此之前根路由只画深色底，避免卡片墙闪一下）
  final ValueNotifier<bool> booted = ValueNotifier(false);

  /// 对齐 iOS Router.init 的 `path = [.feed]`：卡片墙是根，启动时在栈上直接放
  /// 主播放页（不播打开动画）。返回时缩回卡片墙底部「回到刚才的视频」胶囊。
  void startFeed() {
    if (booted.value) return;
    booted.value = true;
    open(AppRoute.feed(0), instant: true);
  }

  void open(AppRoute route, {bool instant = false}) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    stack.add(route);
    notifyListeners();
    final settings = RouteSettings(name: route.type.name);
    final origin = route.zoomFrom;
    final Route<void> page = route.type == AppRouteType.feed
        ? ZoomOriginPageRoute<void>(
            settings: settings,
            origin: origin,
            pillRectOf: resumePillScreenRect,
            instant: instant,
            builder: (_) => route.buildScreen(),
          )
        : CardPageRoute<void>(
            settings: settings,
            builder: (_) => route.buildScreen(),
          );
    nav.push<void>(page).whenComplete(() {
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

  void setGlassDynamic(bool value) {
    if (glassDynamic == value) return;
    glassDynamic = value;
    notifyListeners();
    _scheduleSave();
  }

  void setUseFloatingDock(bool value) {
    useFloatingDock = value;
    notifyListeners();
    _scheduleSave();
  }

  /// 回到刚才的视频（对齐 iOS Router.resume）：切回上次看的流，以主播放页
  /// 打开并停在上次的作品上，侧边工具、频道栏与之前一致。
  /// [zoomFrom] 为胶囊在屏幕上的矩形时，从胶囊原地放大进入（iOS zoom 转场）。
  void resumeWatching(StreamKind kind, int index, {Rect? zoomFrom}) {
    var target = kind;
    var list = postsOf(target);
    var at = index;
    final postId = lastWatchedPostId;
    // 上次的作品可能已随流刷新不在原流里：优先以作品 id 在已加载的流里找，
    // 避免出现「流对不上作品」而打开别的频道（如误落到同城占位页）。
    if (postId != null) {
      var found = list.indexWhere((p) => p.id == postId);
      if (found < 0) {
        for (final s in [
          shownStreams.contains(target) ? target : null,
          ...shownStreams,
        ]) {
          if (s == null || s == target) continue;
          final other = postsOf(s);
          final hit = other.indexWhere((p) => p.id == postId);
          if (hit >= 0) {
            target = s;
            list = other;
            found = hit;
            break;
          }
        }
      }
      if (found >= 0) at = found;
    }
    if (list.isEmpty) {
      // 目标流还没内容（如未定位的同城）：退到有内容的流，避免打开占位页
      final candidates = [
        if (shownStreams.contains(StreamKind.recommended))
          StreamKind.recommended,
        ...shownStreams,
      ];
      for (final s in candidates) {
        final other = postsOf(s);
        if (other.isNotEmpty) {
          target = s;
          list = other;
          final hit = postId == null
              ? -1
              : other.indexWhere((p) => p.id == postId);
          at = hit >= 0 ? hit : at.clamp(0, other.length - 1);
          break;
        }
      }
    }
    if (list.isEmpty) {
      at = 0;
    } else {
      at = at.clamp(0, list.length - 1);
    }
    stream = target;
    lastWatchedStream = target;
    lastWatchedIndex = at;
    notifyListeners();
    ensureStreamLoaded(target);
    open(AppRoute.feed(at, zoomFrom));
  }

  void setResumeIndex(int index, {StreamKind? stream, String? postId}) {
    lastWatchedIndex = index;
    if (stream != null) lastWatchedStream = stream;
    if (postId != null) lastWatchedPostId = postId;
    showResumePill = true;
    notifyListeners();
  }

  void setFeedSource(FeedSource next) {
    if (feedSource == next) return;
    feedSource = next;
    _invalidateFeed(StreamKind.recommended, clearPosts: true);
    notifyListeners();
    _scheduleSave();
    refreshStream(StreamKind.recommended, notifyOnSuccess: true);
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
    final next = value.clamp(1, 10);
    if (danmakuLanes == next) return;
    danmakuLanes = next;
    notifyListeners();
    _scheduleSave();
  }

  void setDanmakuFontSize(double value) {
    final next = value.clamp(14.0, 20.0);
    if (danmakuFontSize == next) return;
    danmakuFontSize = next;
    notifyListeners();
    _scheduleSave();
  }

  void setDanmakuOpacity(double value) {
    final next = value.clamp(0.3, 1.0);
    if (danmakuOpacity == next) return;
    danmakuOpacity = next;
    notifyListeners();
    _scheduleSave();
  }

  void setDanmakuVertical(double value) {
    final next = value.clamp(-1.0, 1.0);
    if (danmakuVertical == next) return;
    danmakuVertical = next;
    notifyListeners();
    _scheduleSave();
  }

  void setDanmakuSolidColor(int value) {
    final next = value & 0xFFFFFF;
    if (danmakuSolidColor == next) return;
    danmakuSolidColor = next;
    danmakuColorMode = 'solid';
    notifyListeners();
    _scheduleSave();
  }

  void setDanmakuColorMode(String mode) {
    if (danmakuColorMode == mode) return;
    danmakuColorMode = mode;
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
    _authEpoch++;
    _interactionEpoch++;
    _likePending.clear();
    _collectPending.clear();
    _followPending.clear();
    _noticeTimer?.cancel();
    _saveTimer?.cancel();
    bridge.removeListener(_onBridgeChanged);
    Inbox.instance.removeListener(notifyListeners);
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
