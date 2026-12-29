// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../shared/awe_avatar.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/card_wall.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 对应 Awe/Profile/ProfileScreens.swift：我的主页
/// 登录后读取真实收藏列表（/aweme/v1/web/aweme/listcollection/）作为我的作品墙；
/// 未登录时展示登录引导。
class MeScreen extends StatefulWidget {
  const MeScreen({super.key});

  @override
  State<MeScreen> createState() => _MeScreenState();
}

class _MeScreenState extends State<MeScreen> {
  List<Post> _posts = const [];
  String _cursor = '0';
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _loaded = false;
  bool _failed = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _load(reset: true);
    });
  }

  Future<void> _load({bool reset = false}) async {
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _posts = const [];
          _failed = false;
        });
      }
      return;
    }
    if (!router.bridge.isReady) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    if (_loading || _loadingMore) return;
    final epoch = reset ? ++_epoch : _epoch;
    setState(() {
      if (reset) {
        _loading = true;
        _failed = false;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final page = await router.bridge.fetchPagedFeedList(
        'collection',
        cursor: reset ? '0' : _cursor,
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        if (reset) {
          _posts = page.items;
        } else {
          final existing = _posts.map((p) => p.id).toSet();
          _posts = [..._posts, ...page.items.where((p) => existing.add(p.id))];
        }
        _cursor = page.cursor;
        _hasMore = page.hasMore && page.items.isNotEmpty;
        _loading = false;
        _loadingMore = false;
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _loaded = true;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final loggedIn = router.isLoggedIn;
    final author = Author(
      id: 'me',
      name: loggedIn ? '我的抖音' : '未登录',
      place: '',
      avatarColor: AweColors.brand,
      bio: loggedIn
          ? '已登录抖音账号，下方展示你的收藏作品'
          : '登录后可查看个人主页、收藏与关注内容',
      followers: '—',
      likes: '—',
      following: '${router.followedIds.length}',
      worksCount: _posts.length,
    );
    return _ProfileView(
      author: author,
      isMe: true,
      loggedIn: loggedIn,
      posts: _posts,
      loading: _loading,
      loadingMore: _loadingMore,
      hasMore: _hasMore,
      loaded: _loaded,
      failed: _failed,
      onLogin: () => router.open(AppRoute.login),
      onRetry: () => _load(reset: true),
      onLoadMore: () => _load(),
      wallLabel: '我的收藏',
      onOpenPost: (i) => router.setResumeIndex(i),
    );
  }
}

/// 对应 Awe/Profile/ProfileScreens.swift：作者主页
/// 使用 /aweme/v1/web/aweme/post/ 拉取作者真实作品分页墙。
class AuthorScreen extends StatefulWidget {
  const AuthorScreen({super.key, required this.author});

  final Author author;

  @override
  State<AuthorScreen> createState() => _AuthorScreenState();
}

class _AuthorScreenState extends State<AuthorScreen> {
  List<Post> _posts = const [];
  String _cursor = '0';
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _loaded = false;
  bool _failed = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _load(reset: true);
    });
  }

  Future<void> _load({bool reset = false}) async {
    final router = RouterScope.of(context, listen: false);
    final secUid = widget.author.id;
    if (!secUid.startsWith('MS4w')) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _posts = const [];
        });
      }
      return;
    }
    if (!router.bridge.isReady) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    if (_loading || _loadingMore) return;
    final epoch = reset ? ++_epoch : _epoch;
    setState(() {
      if (reset) {
        _loading = true;
        _failed = false;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final page = await router.bridge.fetchPagedFeedList(
        'post',
        secUid: secUid,
        cursor: reset ? '0' : _cursor,
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        if (reset) {
          _posts = page.items;
        } else {
          final existing = _posts.map((p) => p.id).toSet();
          _posts = [..._posts, ...page.items.where((p) => existing.add(p.id))];
        }
        _cursor = page.cursor;
        _hasMore = page.hasMore && page.items.isNotEmpty;
        _loading = false;
        _loadingMore = false;
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _loaded = true;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final author = widget.author;
    return _ProfileView(
      author: author,
      isMe: false,
      loggedIn: router.isLoggedIn,
      posts: _posts,
      loading: _loading,
      loadingMore: _loadingMore,
      hasMore: _hasMore,
      loaded: _loaded,
      failed: _failed,
      onLogin: () => router.open(AppRoute.login),
      onRetry: () => _load(reset: true),
      onLoadMore: () => _load(),
      wallLabel: '作品',
      onOpenPost: (i) => router.setResumeIndex(i),
      trailing: AweGlassPill(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        style: AweGlassStyle.regular(ColorScheme.of(context)),
        onTap: () => router.toggleFollow(author),
        child: Text(
          router.isFollowed(author) ? '已关注' : '关注',
          style: TextStyle(
            color: ColorScheme.of(context).onSurface,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _ProfileView extends StatelessWidget {
  const _ProfileView({
    required this.author,
    required this.isMe,
    required this.loggedIn,
    required this.posts,
    required this.loading,
    required this.loadingMore,
    required this.hasMore,
    required this.loaded,
    required this.failed,
    required this.onLogin,
    required this.onRetry,
    required this.onLoadMore,
    required this.wallLabel,
    required this.onOpenPost,
    this.trailing,
  });

  final Author author;
  final bool isMe;
  final bool loggedIn;
  final List<Post> posts;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final bool loaded;
  final bool failed;
  final VoidCallback onLogin;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;
  final String wallLabel;
  final ValueChanged<int> onOpenPost;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    return Surface(
      color: AweColors.page(context),
      child: AweGlassHost(
        child: Stack(
          children: [
            Positioned.fill(
              child: ListView(
                padding: EdgeInsets.fromLTRB(14, topPad + 72, 14, 36),
                children: [
                  Row(
                    children: [
                      AweAvatar(author: author, size: 68),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    author.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: scheme.onSurface,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (trailing != null) ...[
                                  const SizedBox(width: 10),
                                  trailing!,
                                ],
                              ],
                            ),
                            if (author.place.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                author.place,
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (author.bio.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      author.bio,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 14,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      _Stat(value: author.likes, label: '获赞'),
                      const SizedBox(width: 24),
                      _Stat(value: author.following, label: '关注'),
                      const SizedBox(width: 24),
                      _Stat(value: author.followers, label: '粉丝'),
                      const SizedBox(width: 24),
                      _Stat(value: '${posts.length}', label: wallLabel),
                    ],
                  ),
                  const SizedBox(height: 22),
                  if (isMe && !loggedIn)
                    _ProfileEmpty(
                      title: '登录抖音账号',
                      subtitle: '登录后查看你的收藏作品墙',
                      actionLabel: '去登录',
                      onAction: onLogin,
                    )
                  else if (loading)
                    const _ProfileEmpty(
                      title: '正在加载…',
                      subtitle: '正在拉取作品列表',
                    )
                  else if (posts.isEmpty)
                    _ProfileEmpty(
                      title: failed
                          ? '加载失败'
                          : (isMe ? '还没有收藏作品' : '该主页暂无可展示的作品'),
                      subtitle: failed ? '请检查网络或登录状态后重试' : '稍后再来看看',
                      actionLabel: '重新加载',
                      onAction: onRetry,
                    )
                  else ...[
                    CardWall(posts: posts, onBeforeOpen: onOpenPost),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Center(
                        child: hasMore
                            ? AweGlassPill(
                                height: 40,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 20),
                                style: AweGlassStyle.regular(scheme),
                                onTap: onLoadMore,
                                child: Text(
                                  loadingMore ? '正在加载…' : '加载更多',
                                  style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              )
                            : Text(
                                loaded ? '没有更多了' : '',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 12.5,
                                ),
                              ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              top: topPad + 8,
              left: 14,
              right: 14,
              child: LiquidGlassGroup(
                child: Row(
                  children: [
                    BarItemPresence(
                      child: AweGlassPill(
                        height: 44,
                        padding: EdgeInsets.zero,
                        onTap: () => Navigator.of(context).maybePop(),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: Icon(
                              AweGlyphs.back,
                              size: 20,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (isMe)
                      BarItemPresence(
                        child: AweGlassPill(
                          height: 44,
                          padding: EdgeInsets.zero,
                          onTap: () => router.open(AppRoute.settings),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(
                              child: Icon(
                                AweGlyphs.settings,
                                size: 20,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileEmpty extends StatelessWidget {
  const _ProfileEmpty({
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 56),
      child: Center(
        child: Column(
          children: [
            Text(
              title,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              AweGlassPill(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                style: AweGlassStyle.regular(scheme),
                onTap: onAction,
                child: Text(
                  actionLabel!,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          label,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
        ),
      ],
    );
  }
}
