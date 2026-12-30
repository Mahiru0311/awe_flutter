// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../shared/awe_animations.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/card_wall.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 1:1 复刻 Awe/Search/SearchHome.swift + FlClash scaffold_search.dart：
/// - 顶部搜索栏复刻 FlClash GooSurface 液态拉丝动效：聚焦或输入文字时，右侧圆形取消按钮从搜索框末端弹性弹出融合
/// - 历史记录两列 WordGrid（支持清空）
/// - 猜你想搜两列 WordGrid（「换一换」分页 + AweSpinGlyph 旋转）
/// - 多榜单 HotBoards（横滑 tab + 排名底色：置顶蓝 0.09 / 前三橙 0.08 / 其余 0.025 + 热度数字）
/// - 宽屏（>= 800dp）自动双栏布局：左侧词条+笔记墙，右侧热榜，各滚各的
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  // 搜索状态（对齐 iOS SearchScreen：提交后进入结果墙，清空输入返回首页）
  String _query = '';
  List<Post> _results = const [];
  bool _searching = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  String _cursor = '0';
  int _searchEpoch = 0;
  bool _searchFailed = false;

  static const _defaultHistory = ['东京夜景', '手冲咖啡', 'FlClash 液态玻璃', '北海道自驾'];
  static const _allGuesses = [
    '液态玻璃着色器',
    '慢门扫街参数',
    '镰仓日落机位',
    '极简桌面改造',
    '京都雨夜氛围',
    '陶瓷滤杯对比',
    '城市高架延时',
    '手机夜景调色',
    'Impeller 渲染帧率',
    '富士胶片模拟',
    '公路片构图',
    '白噪音雨声',
  ];

  static const _boards = ['抖音热榜', '娱乐榜', '社会榜', '挑战榜'];
  static const Map<int, List<({int? rank, String title, String heat})>>
  _boardData = {
    0: [
      (rank: null, title: '如何用镜头记录城市里最温柔的蓝调时刻', heat: ''),
      (rank: 1, title: '2026 年度摄影作品里的光影细节盘点', heat: '1248万'),
      (rank: 2, title: '手冲咖啡三段注水到底要不要闷蒸', heat: '1092万'),
      (rank: 3, title: '北海道冬季自驾需要注意的五个路况细节', heat: '986万'),
      (rank: 4, title: 'Flutter Impeller 在安卓端实测液态玻璃帧率', heat: '842万'),
      (rank: 5, title: '阴天拍海边不用调色的小技巧', heat: '715万'),
      (rank: 6, title: '深夜地铁站里的慢门人群流动感', heat: '634万'),
    ],
    1: [
      (rank: 1, title: '跨年音乐现场最值得回看的三个舞台', heat: '930万'),
      (rank: 2, title: '近期口碑最高的独立电影片单', heat: '782万'),
      (rank: 3, title: '老歌翻唱怎么编曲更有现场感', heat: '614万'),
      (rank: 4, title: '动画分镜里的镜头推拉节奏解析', heat: '520万'),
    ],
    2: [
      (rank: 1, title: '多地推出冬季公共交通便民延时方案', heat: '1120万'),
      (rank: 2, title: '社区图书馆夜间自习室开放时间整理', heat: '645万'),
      (rank: 3, title: '手机影像无障碍辅助功能实用指南', heat: '498万'),
    ],
    3: [
      (rank: 1, title: '#一张照片证明冬天到了', heat: '2310万'),
      (rank: 2, title: '#我的极简工作台', heat: '1540万'),
      (rank: 3, title: '#慢门拍出城市心跳', heat: '890万'),
    ],
  };

  int _guessPage = 0;
  int _refreshTick = 0;
  int _selectedBoard = 0;
  bool _showsAllHistory = false;
  final Set<String> _hiddenDefaults = {};
  List<({int? rank, String title, String heat})> _realHot = const [];

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFieldChanged);
    _controller.addListener(_onFieldChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRealHot());
  }

  Future<void> _loadRealHot() async {
    if (!mounted) return;
    try {
      final list = await RouterScope.of(context).bridge.fetchHotBoard();
      if (mounted && list.isNotEmpty) {
        setState(() => _realHot = list);
      }
    } catch (_) {
      // 离线/未就绪时保留本地热榜兜底
    }
  }

  void _onFieldChanged() {
    if (!mounted) return;
    // 清空输入 → 回到搜索首页并重置结果
    if (_controller.text.trim().isEmpty && _query.isNotEmpty) {
      _query = '';
      _results = const [];
      _searching = false;
      _searchFailed = false;
      _searchEpoch++;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFieldChanged);
    _controller.removeListener(_onFieldChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit(String word) async {
    final trimmed = word.trim();
    if (trimmed.isEmpty) return;
    _controller.text = trimmed;
    _focusNode.unfocus();
    final router = RouterScope.of(context, listen: false);
    router.addSearchHistory(trimmed);
    final epoch = ++_searchEpoch;
    setState(() {
      _query = trimmed;
      _results = const [];
      _searching = true;
      _searchFailed = false;
      _hasMore = false;
      _cursor = '0';
    });
    final bridge = router.bridge;
    if (!bridge.isReady) {
      if (mounted && epoch == _searchEpoch) {
        setState(() {
          _searching = false;
          _searchFailed = true;
        });
      }
      router.showNotice('签名页尚未就绪，请稍后重试');
      return;
    }
    try {
      final page = await bridge.searchGeneral(trimmed);
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _results = page.items;
        _cursor = page.cursor;
        _hasMore = page.hasMore && page.items.isNotEmpty;
        _searching = false;
        _searchFailed = false;
      });
      if (page.items.isEmpty && !bridge.isLoggedIn) {
        router.showNotice('登录后可搜索更多抖音内容');
      }
    } catch (e) {
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _searching = false;
        _searchFailed = true;
      });
      router.showNotice('搜索失败，请检查网络或登录状态');
    }
  }

  Future<void> _loadMoreResults() async {
    if (_loadingMore || !_hasMore || _query.isEmpty) return;
    final router = RouterScope.of(context, listen: false);
    final epoch = _searchEpoch;
    setState(() => _loadingMore = true);
    try {
      final page = await router.bridge.searchGeneral(_query, cursor: _cursor);
      if (!mounted || epoch != _searchEpoch) return;
      final existing = _results.map((p) => p.id).toSet();
      final fresh = page.items.where((p) => existing.add(p.id)).toList();
      setState(() {
        _results = [..._results, ...fresh];
        _cursor = page.cursor;
        _hasMore = page.hasMore && fresh.isNotEmpty;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted && epoch == _searchEpoch) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _resetSearch() {
    _searchEpoch++;
    _controller.clear();
    _focusNode.unfocus();
    setState(() {
      _query = '';
      _results = const [];
      _searching = false;
      _searchFailed = false;
      _hasMore = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final router = RouterScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final active = _focusNode.hasFocus || _controller.text.isNotEmpty;
    final showResults = _query.isNotEmpty;

    return Surface(
      color: AweColors.page(context),
      child: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 800;
                final pad = EdgeInsets.fromLTRB(16, topPad + 72, 16, 28);
                if (showResults) {
                  return _buildResults(scheme, router, pad, wide: wide);
                }
                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 368,
                        child: ListView(
                          padding: pad,
                          children: [
                            _buildHistory(scheme, router),
                            _buildGuesses(scheme, count: 8),
                            const SizedBox(height: 12),
                            Text(
                              '猜你想看',
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 10),
                            CardWall(posts: router.posts.take(4).toList()),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          padding: pad,
                          children: [_buildHotBoards(scheme)],
                        ),
                      ),
                    ],
                  );
                }
                return ListView(
                  padding: pad,
                  children: [
                    _buildHistory(scheme, router),
                    _buildGuesses(scheme, count: 6),
                    const SizedBox(height: 8),
                    _buildHotBoards(scheme),
                  ],
                );
              },
            ),
          ),

          // 顶部搜索栏：1:1 复刻 FlClash scaffold_search.dart 的 GooSurface 液态融合拉丝动画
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
                  const SizedBox(width: 10),
                  Expanded(
                    child: GooSurface(
                      glass: LiquidGlassScope.of(context)
                          ? AweGlassStyle.regular(scheme)
                          : null,
                      color: scheme.brightness == Brightness.dark
                          ? const Color(0x99252836)
                          : const Color(0x93F4F4F4),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: active ? 1.0 : 0.0),
                        duration: const Duration(milliseconds: 280),
                        curve: AweMotion.springCurve(AweMotion.travel),
                        builder: (context, t, _) {
                          final grown = t.clamp(0.0, 1.0);
                          return SizedBox(
                            height: 44,
                            child: Stack(
                              children: [
                                // 右侧圆形取消/清空按钮从搜索框末端弹性长出
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  width: 44,
                                  height: 44,
                                  child: IgnorePointer(
                                    ignoring: !active,
                                    child: Transform.translate(
                                      offset: Offset(22 * (1 - t), 0),
                                      child: Transform.scale(
                                        scale: grown,
                                        child: Opacity(
                                          opacity: grown,
                                          child: GooPane(
                                            child: PressRegion(
                                              onTap: _resetSearch,
                                              shape: AppShape.circle,
                                              overlay: PressRegion.pressOverlay,
                                              child: SizedBox(
                                                width: 44,
                                                height: 44,
                                                child: Center(
                                                  child: Icon(
                                                    AweGlyphs.close,
                                                    size: 18,
                                                    color: scheme.onSurface,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                // 搜索输入框本体随 t 收缩腾出位置
                                Positioned.fill(
                                  right: 52 * t,
                                  child: GooPane(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            AweGlyphs.search,
                                            size: 18,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: EditableText(
                                              controller: _controller,
                                              focusNode: _focusNode,
                                              style: TextStyle(
                                                color: scheme.onSurface,
                                                fontSize: 15,
                                              ),
                                              cursorColor: AweColors.brand,
                                              backgroundCursorColor:
                                                  scheme.onSurfaceVariant,
                                              onSubmitted: _submit,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResults(
    ColorScheme scheme,
    AppRouter router,
    EdgeInsets pad, {
    required bool wide,
  }) {
    if (_searching) {
      return ListView(
        padding: pad,
        children: [
          const SizedBox(height: 80),
          Center(
            child: Text(
              '正在搜索「$_query」…',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14),
            ),
          ),
        ],
      );
    }
    if (_results.isEmpty) {
      return ListView(
        padding: pad,
        children: [
          const SizedBox(height: 72),
          Center(
            child: Column(
              children: [
                Icon(
                  AweGlyphs.search,
                  size: 36,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
                const SizedBox(height: 14),
                Text(
                  _searchFailed ? '搜索失败' : '没有找到「$_query」相关结果',
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _searchFailed
                      ? '请检查网络或稍后重试'
                      : (router.isLoggedIn ? '换个关键词试试' : '登录抖音后可搜索更多内容'),
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AweGlassPill(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      style: AweGlassStyle.regular(scheme),
                      onTap: () => _submit(_query),
                      child: Text(
                        '重新搜索',
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!router.isLoggedIn) ...[
                      const SizedBox(width: 10),
                      AweGlassPill(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        style: AweGlassStyle.regular(scheme),
                        onTap: () => router.open(AppRoute.login),
                        child: Text(
                          '去登录',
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
              ],
            ),
          ),
        ],
      );
    }

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
      child: Text(
        '「$_query」的搜索结果 · ${_results.length} 条',
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    final body = CardWall(posts: _results, onBeforeOpen: router.setResumeIndex);
    final footer = Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Center(
        child: _hasMore
            ? AweGlassPill(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                style: AweGlassStyle.regular(scheme),
                onTap: _loadMoreResults,
                child: Text(
                  _loadingMore ? '正在加载…' : '加载更多',
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            : Text(
                '没有更多了',
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12.5,
                ),
              ),
      ),
    );

    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ListView(padding: pad, children: [header, body, footer]),
          ),
          SizedBox(
            width: 320,
            child: ListView(padding: pad, children: [_buildHotBoards(scheme)]),
          ),
        ],
      );
    }
    return ListView(padding: pad, children: [header, body, footer]);
  }

  Widget _buildHistory(ColorScheme scheme, AppRouter router) {
    final usingReal = router.searchHistory.isNotEmpty;
    final history = usingReal
        ? router.searchHistory
        : _defaultHistory.where((w) => !_hiddenDefaults.contains(w)).toList();
    if (history.isEmpty) return const SizedBox.shrink();
    final shown = history.take(_showsAllHistory ? 20 : 4).toList();

    Future<void> confirmClear() async {
      final ok = await showFloatingDialog<bool>(
        context: context,
        child: AlertDialog(
          title: '清空历史记录',
          actions: [
            TextButton(
              onPressed: () {
                final nav = Navigator.of(context);
                if (nav.canPop()) nav.pop(false);
              },
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                final nav = Navigator.of(context);
                if (nav.canPop()) nav.pop(true);
              },
              child: const Text('清空'),
            ),
          ],
          child: const Text('确定清空全部搜索历史记录？', style: TextStyle(fontSize: 14)),
        ),
      );
      if (ok != true) return;
      HapticFeedback.lightImpact();
      if (usingReal) {
        router.clearSearchHistory();
      } else {
        setState(() => _hiddenDefaults.addAll(history));
      }
    }

    void removeWord(String word) {
      HapticFeedback.selectionClick();
      if (usingReal) {
        router.removeSearchHistory(word);
      } else {
        setState(() => _hiddenDefaults.add(word));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '历史记录',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            PressRegion(
              onTap: confirmClear,
              shape: AppShape.circle,
              overlay: PressRegion.pressOverlay,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      AweGlyphs.trash,
                      size: 13.5,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '清空',
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        _WordGrid(
          words: shown,
          onTap: _submit,
          textColor: scheme.onSurface,
          menuBuilder: (word) => [
            PopupMenuItem(
              label: '删除',
              danger: true,
              onPressed: () => removeWord(word),
            ),
          ],
        ),
        if (history.length > 4)
          Center(
            child: PressRegion(
              onTap: () => setState(() => _showsAllHistory = !_showsAllHistory),
              shape: const StadiumBorder(),
              overlay: PressRegion.pressOverlay,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  _showsAllHistory ? '收起' : '展开更多',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 10),
      ],
    );
  }

  Widget _buildGuesses(ColorScheme scheme, {required int count}) {
    final start = (_guessPage * count) % _allGuesses.length;
    final slice = [
      for (int i = 0; i < count; i++)
        _allGuesses[(start + i) % _allGuesses.length],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '猜你想搜',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            PressRegion(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _guessPage++;
                  _refreshTick++;
                });
              },
              shape: AppShape.circle,
              overlay: PressRegion.pressOverlay,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AweSpinGlyph(
                      glyph: AweGlyphs.refresh,
                      trigger: _refreshTick,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '换一换',
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        _WordGrid(words: slice, onTap: _submit, textColor: scheme.onSurface),
      ],
    );
  }

  Widget _buildHotBoards(ColorScheme scheme) {
    final rows = (_selectedBoard == 0 && _realHot.isNotEmpty)
        ? _realHot
        : (_boardData[_selectedBoard] ?? const []);
    final isDark = scheme.brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (int i = 0; i < _boards.length; i++) ...[
                if (i > 0) const SizedBox(width: 24),
                PressRegion(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _selectedBoard = i);
                  },
                  shape: AppShape.circle,
                  overlay: PressRegion.pressOverlay,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Text(
                      _boards[i],
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: i == _selectedBoard
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: i == _selectedBoard
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: PressRegion(
              onTap: () => _submit(row.title),
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              overlay: PressRegion.pressOverlay,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: switch (row.rank) {
                    null => const Color(0xFF3B82F6).withValues(alpha: 0.09),
                    1 ||
                    2 ||
                    3 => const Color(0xFFF97316).withValues(alpha: 0.08),
                    _ => (isDark ? Colors.white : Colors.black).withValues(
                      alpha: 0.03,
                    ),
                  },
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 26,
                        child: Text(
                          row.rank == null ? '置顶' : '${row.rank}',
                          style: TextStyle(
                            fontSize: row.rank == null ? 11 : 13.5,
                            fontWeight: FontWeight.w700,
                            color: switch (row.rank) {
                              null => const Color(0xFF2563EB),
                              1 || 2 || 3 => const Color(0xFFEA580C),
                              _ => scheme.onSurfaceVariant,
                            },
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          row.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      if (row.heat.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          row.heat,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 对应 SearchHome.swift 的两列 WordGrid
class _WordGrid extends StatelessWidget {
  const _WordGrid({
    required this.words,
    required this.onTap,
    required this.textColor,
    this.menuBuilder,
  });

  final List<String> words;
  final ValueChanged<String> onTap;
  final Color textColor;
  final List<PopupMenuItem> Function(String word)? menuBuilder;

  @override
  Widget build(BuildContext context) {
    final rows = (words.length + 1) ~/ 2;
    return Column(
      children: [
        for (int r = 0; r < rows; r++)
          Row(
            children: [
              Expanded(child: _cell(words[r * 2])),
              const SizedBox(width: 16),
              Expanded(
                child: r * 2 + 1 < words.length
                    ? _cell(words[r * 2 + 1])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
      ],
    );
  }

  Widget _cell(String word) {
    final body = PressRegion(
      onTap: () => onTap(word),
      shape: const RoundedRectangleBorder(),
      overlay: PressRegion.pressOverlay,
      child: Container(
        constraints: const BoxConstraints(minHeight: 38),
        alignment: Alignment.centerLeft,
        child: Text(
          word,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: textColor, fontSize: 14.5),
        ),
      ),
    );
    final menu = menuBuilder;
    if (menu == null) return body;
    return ContextMenuRegion(menuBuilder: (_) => menu(word), child: body);
  }
}
