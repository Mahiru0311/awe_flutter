// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../shared/poke_gesture.dart';
import '../../shared/stream_tabs.dart';
import '../../theme/palette.dart';
import 'corner_buttons.dart';
import 'danmaku_bar.dart';
import 'danmaku_layer.dart';
import 'gallery_view.dart';
import 'glass_bar.dart';
import 'post_panel.dart';
import 'speed_hold.dart';
import 'video_view.dart';
import 'video_wheel.dart';

/// 对应 Awe/Feed/WatchScreen.swift + FeedPager + FeedCell：
/// - 四条主流各自独立的作品列表（router.posts 当前流），左右划换流，上下划换作品
/// - 单击优先级路由：工具条 > 写弹幕 > 评论面板 > 清屏 > 直播入口 > 暂停/播放
/// - 长按：左右 30% 倍速区，中间 40% 轮盘（清晰度/听抖音/保存/不感兴趣）
/// - 双指：张开进清屏，清屏内捏合/缩放 + 单指平移，捏合回 1× 后退出清屏
/// - 全局液态玻璃全部走 prism_ui（LiquidGlass / LiquidGlassFade / LiquidGlassGroup / AweMotion）
class WatchScreen extends StatefulWidget {
  const WatchScreen({
    super.key,
    this.initialIndex = 0,
    this.isMain = false,
    this.overridePosts,
  });

  final int initialIndex;
  final bool isMain;
  /// 从搜索/作者页/卡片墙打开时携带的独立作品列表（不写回 router 当前流）
  final List<Post>? overridePosts;

  @override
  State<WatchScreen> createState() => _WatchScreenState();
}

class _WatchScreenState extends State<WatchScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final PageController _pageController =
      PageController(initialPage: widget.initialIndex);
  final PokeHeartsController _hearts = PokeHeartsController();
  late int _currentIndex = widget.initialIndex;
  late int _reportedIndex = widget.initialIndex;

  bool _playing = true;
  bool _muted = false;
  bool _clean = false;
  bool _zoomed = false;
  /// 清屏缩放/平移只通知画布局部 Transform，不重建整个播放页（避免缩放/拖动时掉帧、卡顿）
  final ValueNotifier<({double scale, Offset offset})> _zoomState =
      ValueNotifier((scale: 1.0, offset: Offset.zero));
  bool _backgrounded = false;
  bool _routeVisible = true;
  bool _readsAll = false;
  final ValueNotifier<({double progress, int duration})> _progressState =
      ValueNotifier((progress: 0.0, duration: 0));
  double? _boost;
  double _rate = 1.0;
  bool _locksSpeed = false;

  // 弹幕
  bool _danmakuOn = true;
  int _danmakuLanes = 4;
  DanmakuColorMode _danmakuColorMode = DanmakuColorMode.solid;
  bool _writes = false;
  final Map<String, List<DanmakuItem>> _danmakuCache = {};
  final Set<String> _danmakuLoading = {};

  // 页面状态
  bool _channelSwiping = false;
  int _streamExpandSignal = 0;
  double _hDragAccum = 0;
  double _bottomDragAccum = 0;
  final ValueNotifier<double> _panelPull = ValueNotifier<double>(0);
  int _streamDir = 0;
  late final AnimationController _streamCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  Timer? _clockTimer;
  Timer? _theaterHideTimer;
  final Map<int, Offset> _activePointers = {};
  double? _pinchStartDist;
  double _pinchStartScale = 1.0;
  bool _pinchTriggered = false;
  bool _showsPanel = false;
  bool _toolsOpen = false;
  int _toolsCloseSignal = 0;
  int _galleryIndex = 0;
  int _galleryJumpVersion = 0;
  int? _galleryJumpIndex;
  int _seekVersion = 0;
  double? _seekTarget;
  StreamKind? _lastStream;

  // 轮盘 & 清晰度
  Offset? _wheelCenter;
  int? _wheelMain;
  bool _qualityOpen = false;
  final Map<String, VideoQuality> _qualityChoice = {};

  // 横屏全屏（theater）：只由用户手动进入、手动退出（退出按钮 / 系统返回键），
  // 不再根据窗口尺寸或重力传感器自动进入/退出，避免慢速旋转时被误判而互相打架。
  bool _theater = false;
  bool _theaterBar = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController.addListener(_onPageScroll);
    final router = RouterScope.of(context, listen: false);
    _danmakuOn = router.danmakuOn;
    _danmakuLanes = router.danmakuLanes;
    if (widget.overridePosts == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final r = RouterScope.of(context, listen: false);
        r.ensureStreamLoaded(r.stream);
        _ensureDanmaku(_currentPost(r));
        _syncOrientationAllowance();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureDanmaku(_currentPost(RouterScope.of(context, listen: false)));
      });
    }
    if (widget.isMain) _maybeShowGuide();
    _clockTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || !_playing || _backgrounded || !_routeVisible) return;
      final router = RouterScope.of(context, listen: false);
      final list = _sourcePosts(router);
      if (list.isEmpty) return;
      final idx = _currentIndex.clamp(0, list.length - 1);
      final post = list[idx];
      if (post.isLive || post.isGallery || post.durationSeconds <= 0) return;
      if (post.videoUrl != null && post.videoUrl!.isNotEmpty) return;
      final effective = _boost ?? _rate;
      var next = _progressState.value.progress +
          (0.25 * effective) / post.durationSeconds;
      if (next >= 1.0) {
        next = 0.0;
        if (router.autoPlayNext && idx + 1 < list.length) {
          _goToNextPage();
        }
      }
      _progressState.value =
          (progress: next, duration: post.durationSeconds);
    });
  }

  List<Post> _sourcePosts(AppRouter router) =>
      widget.overridePosts ?? router.posts;

  Post _currentPost(AppRouter router) {
    final list = _sourcePosts(router);
    if (list.isEmpty) return demoPosts.first;
    final idx = _currentIndex.clamp(0, list.length - 1);
    return list[idx];
  }

  void _goToNextPage() {
    if (!_pageController.hasClients) return;
    _pageController.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: AweMotion.springCurve(AweMotion.travel),
    );
  }

  /// 对齐 iOS @AppStorage("guide.seen")：手势提示整个安装只弹一次
  Future<void> _maybeShowGuide() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}awe_guide_seen');
      if (await file.exists()) return;
      await file.writeAsString('1', flush: true);
    } catch (_) {
      // 无法读写私有目录时仍按首次处理
    }
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showFloatingDialog<void>(
        context: context,
        child: AlertDialog(
          title: '手势操作提示',
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('开始浏览'),
            ),
          ],
          child: const Text(
            '· 单指上下滑：切换作品\n'
            '· 左右滑动画面：切换频道（推荐 / 关注 / 同城）\n'
            '· 双指张开：进入清屏模式；清屏内可再缩放/拖拽平移\n'
            '· 上滑底部玻璃条或底部任意区域：展开评论区（可继续上拉放大）\n'
            '· 长按左右两侧：倍速播放（左右滑换挡 / 下滑锁定）\n'
            '· 长按中间：呼出轮盘（清晰度 / 听抖音 / 保存 / 不感兴趣）',
            style: TextStyle(fontSize: 13.5, height: 1.6),
          ),
        ),
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // inactive 只是瞬时失去焦点（旋转、沉浸式过渡、通知栏下拉等），并不代表切到后台；
    // 只有 paused / hidden / detached 才停播并退出横屏，否则进入横屏的瞬间就会被误判退出。
    final backgrounded = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (backgrounded != _backgrounded && mounted) {
      if (backgrounded) {
        _cancelWheel();
        if (_theater) _leaveTheater();
      }
      setState(() => _backgrounded = backgrounded);
    }
  }

  bool _isWideVideo(Post p) => !p.isGallery && !p.isLive && p.aspect > 1.05;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _theaterHideTimer?.cancel();
    _hearts.dispose();
    _progressState.dispose();
    _streamCtrl.dispose();
    _zoomState.dispose();
    _panelPull.dispose();
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    // 恢复竖屏与系统栏，避免残留横屏
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  // ===== 横屏全屏 theater =====

  void _enterTheater() {
    if (_theater) return;
    _theaterHideTimer?.cancel();
    setState(() {
      _theater = true;
      _theaterBar = true;
      _clean = false;
      _zoomed = false;
      _zoomState.value = (scale: 1.0, offset: Offset.zero);
      _showsPanel = false;
      _panelPull.value = 0;
      _bottomDragAccum = 0;
      _toolsOpen = false;
      _writes = false;
      _readsAll = false;
    });
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _revealTheaterBar();
  }

  void _revealTheaterBar() {
    _theaterHideTimer?.cancel();
    if (!_theater) return;
    if (!_theaterBar) setState(() => _theaterBar = true);
    _theaterHideTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted && _theater) setState(() => _theaterBar = false);
    });
  }

  void _toggleTheaterBar() {
    if (_theaterBar) {
      _theaterHideTimer?.cancel();
      setState(() => _theaterBar = false);
    } else {
      _revealTheaterBar();
    }
  }

  void _leaveTheater() {
    if (!_theater) return;
    _theaterHideTimer?.cancel();
    _exitTheaterState();
    // 明确锁回竖屏：系统完成旋转后仍保持竖屏，不会因为设备横握/传感器跳回横屏
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _exitTheaterState() {
    _theaterHideTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _theater = false;
      _theaterBar = true;
    });
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  /// 非横屏全屏状态一律锁竖屏（横屏全屏只能由用户主动点击进入并手动退出）。
  void _syncOrientationAllowance() {
    if (_theater) return;
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  }

  // ===== 弹幕数据 =====

  void _ensureDanmaku(Post post) {
    if (!post.isReal || post.isGallery || post.isLive) return;
    if (_danmakuCache.containsKey(post.id) || _danmakuLoading.contains(post.id)) {
      return;
    }
    _danmakuLoading.add(post.id);
    final bridge = RouterScope.of(context, listen: false).bridge;
    final id = post.id;
    final dur = post.durationSeconds > 0 ? post.durationSeconds * 1000 : 60000;
    bridge.fetchDanmaku(id, durationMs: dur).then((raw) {
      if (!mounted) return;
      _danmakuLoading.remove(id);
      setState(() {
        _danmakuCache[id] = raw
            .map((e) => (id: e.id, text: e.text, offsetSec: e.offsetSec))
            .toList();
      });
    }).catchError((_) {
      if (!mounted) return;
      _danmakuLoading.remove(id);
      _danmakuCache[id] = const [];
    });
  }

  Future<void> _sendDanmaku(Post post, String text) async {
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) {
      router.showNotice('请先登录抖音');
      router.open(AppRoute.login);
      return;
    }
    if (!post.isReal) {
      router.showNotice('请等待真实作品加载完成');
      return;
    }
    try {
      final res = await router.bridge.postDanmaku(
        post.id,
        offsetMs: (_progressState.value.progress *
                (post.durationSeconds > 0 ? post.durationSeconds : 60) *
                1000)
            .round(),
        text: text,
      );
      if (!mounted) return;
      if (res.needsLogin) {
        router.showNotice('请先登录抖音');
        router.open(AppRoute.login);
      } else if (res.isOk) {
        router.showNotice('弹幕已发送');
      } else {
        router.showNotice(res.message.isEmpty ? '弹幕发送失败' : res.message);
      }
    } catch (e) {
      if (mounted) router.showNotice('弹幕发送失败：$e');
    }
  }

  void _startWriting() {
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) {
      router.showNotice('请先登录抖音');
      router.open(AppRoute.login);
      return;
    }
    HapticFeedback.selectionClick();
    router.setDanmakuOn(true);
    setState(() {
      _danmakuOn = true;
      _showsPanel = false;
      _panelPull.value = 0;
      _bottomDragAccum = 0;
      _writes = true;
      _clean = false;
      _zoomed = false;
      _zoomState.value = (scale: 1.0, offset: Offset.zero);
    });
  }

  // ===== 流切换 =====

  void _switchStream(int delta) {
    if (widget.overridePosts != null) return;
    final router = RouterScope.of(context, listen: false);
    final shown = router.shownStreams.where((s) => s != StreamKind.live).toList();
    if (shown.length <= 1) return;
    final curIdx = shown.indexOf(router.stream);
    final base = curIdx < 0 ? 0 : curIdx;
    final next = shown[(base + delta + shown.length) % shown.length];
    if (next == router.stream) return;
    HapticFeedback.selectionClick();
    _streamDir = delta >= 0 ? 1 : -1;
    router.setStream(next);
    if (mounted) {
      setState(() => _streamExpandSignal++);
    }
  }

  void _pickCity(AppRouter router) {
    const cities = <(String, String)>[
      ('110000', '北京'),
      ('310000', '上海'),
      ('440100', '广州'),
      ('440300', '深圳'),
      ('510100', '成都'),
      ('330100', '杭州'),
    ];
    showFloatingDialog<void>(
      context: context,
      child: AlertDialog(
        title: '选择同城',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final c in cities)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Navigator.of(context).maybePop();
                  router.setNearbyCity(c.$1, c.$2);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(c.$2, style: const TextStyle(fontSize: 15.5)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _openCommentPanel() {
    if (_showsPanel || _clean || _writes || _theater) return;
    HapticFeedback.lightImpact();
    setState(() {
      _showsPanel = true;
      _toolsOpen = false;
      _readsAll = false;
    });
  }

  void _onStreamChanged(StreamKind next) {
    _wheelCenter = null;
    _wheelMain = null;
    _qualityOpen = false;
    _clean = false;
    _zoomed = false;
    _zoomState.value = (scale: 1.0, offset: Offset.zero);
    _showsPanel = false;
    _toolsOpen = false;
    _writes = false;
    _readsAll = false;
    _currentIndex = 0;
    _reportedIndex = 0;
    _progressState.value = (progress: 0.0, duration: 0);
    _playing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pageController.hasClients) _pageController.jumpToPage(0);
      final router = RouterScope.of(context, listen: false);
      router.ensureStreamLoaded(next);
      _ensureDanmaku(_currentPost(router));
      _syncOrientationAllowance();
      if (_streamDir != 0) {
        _streamCtrl.forward(from: 0.0);
      }
    });
  }

  /// 半页即上报观看（对齐 iOS moved(to:)），同时监听触底加载更多
  void _onPageScroll() {
    if (!_pageController.hasClients) return;
    final router = RouterScope.of(context, listen: false);
    final list = _sourcePosts(router);
    if (list.isEmpty) return;
    final page = _pageController.page ?? _currentIndex.toDouble();
    final target = page.round();
    if (target == _reportedIndex) return;
    if ((page - _reportedIndex).abs() < 0.5) return;
    if (target < 0 || target >= list.length) return;
    _reportedIndex = target;
    final prevIdx = _currentIndex;
    router.bridge.reportWatch(
      list[target],
      preId: prevIdx >= 0 && prevIdx < list.length ? list[prevIdx].id : '',
      preSeen: prevIdx >= 0 && prevIdx < list.length,
    );
  }

  // ===== 手势 =====

  void _handleSingleTap(Post post) {
    final router = RouterScope.of(context, listen: false);
    if (_theater) {
      if (!_playing) {
        setState(() => _playing = true);
        _revealTheaterBar();
      } else {
        _toggleTheaterBar();
      }
      return;
    }
    if (_toolsOpen) {
      setState(() {
        _toolsOpen = false;
        _toolsCloseSignal++;
      });
      return;
    }
    if (_writes) {
      setState(() => _writes = false);
      return;
    }
    if (_showsPanel) {
      _panelPull.value = 0;
      _bottomDragAccum = 0;
      setState(() => _showsPanel = false);
      return;
    }
    if (_clean) return;
    if (post.isLive) {
      router.open(AppRoute.live);
      return;
    }
    setState(() => _playing = !_playing);
  }

  bool _allowPoke() {
    if (_clean || _showsPanel || _writes || _theater) return false;
    final router = RouterScope.of(context, listen: false);
    if (!router.isLoggedIn) {
      router.showNotice('请先登录抖音');
      router.open(AppRoute.login);
      return false;
    }
    return true;
  }

  void _onPoke(Post post, Offset point) {
    if (post.isLive) return;
    final router = RouterScope.of(context, listen: false);
    if (!router.isLiked(post)) {
      router.toggleLike(post);
    }
  }

  // ===== 轮盘 =====

  List<WheelPetal> _wheelPetals(Post post) {
    final router = RouterScope.of(context, listen: false);
    final currentQ = _effectiveQuality(post);
    return [
      WheelPetal(
        icon: AweGlyphs.sparklesTv,
        title: '清晰度',
        value: currentQ?.title ?? (router.clarityPref == 'auto' ? '自动' : router.clarityPref),
        run: () {},
      ),
      WheelPetal(
        icon: AweGlyphs.headphones,
        title: '听抖音',
        run: () => router.open(AppRoute.listen(_currentIndex)),
      ),
      WheelPetal(
        icon: AweGlyphs.download,
        title: '保存',
        run: () => _savePost(post),
      ),
      WheelPetal(
        icon: AweGlyphs.thumbsDown,
        title: '不感兴趣',
        run: () => router.dislikePost(post),
      ),
    ];
  }

  void _savePost(Post post) {
    RouterScope.of(context, listen: false).showNotice('保存到相册暂未接入系统相册权限');
  }

  void _wheelBegan(Offset p) {
    final router = RouterScope.of(context, listen: false);
    final post = _currentPost(router);
    if (_clean || _showsPanel || _writes || post.isGallery || post.isLive) return;
    final size = MediaQuery.sizeOf(context);
    const edge = VideoWheel.radius + 70;
    setState(() {
      _wheelCenter = Offset(
        p.dx.clamp(edge, math.max(edge, size.width - edge)),
        p.dy.clamp(edge, math.max(edge, size.height - edge)),
      );
      _wheelMain = null;
    });
  }

  void _wheelMoved(Offset p) {
    final c = _wheelCenter;
    if (c == null) return;
    final next = VideoWheel.pick(center: c, finger: p);
    if (next != _wheelMain) {
      if (next != null) HapticFeedback.selectionClick();
      setState(() => _wheelMain = next);
    }
  }

  void _wheelEnded() {
    final center = _wheelCenter;
    final picked = _wheelMain;
    if (center == null) return;
    setState(() {
      _wheelCenter = null;
      _wheelMain = null;
    });
    if (picked == null) return;
    final router = RouterScope.of(context, listen: false);
    final post = _currentPost(router);
    if (picked == 0) {
      if (post.qualities.isNotEmpty) {
        setState(() {
          _qualityOpen = true;
        });
      } else {
        router.showNotice('当前视频仅有一路清晰度');
      }
      return;
    }
    final petals = _wheelPetals(post);
    if (picked >= 0 && picked < petals.length) petals[picked].run();
  }

  void _cancelWheel() {
    if (_wheelCenter != null) {
      setState(() {
        _wheelCenter = null;
        _wheelMain = null;
      });
    }
  }

  /// 当前作品生效的清晰度（手动选择 > 设置里的清晰度偏好 > null=原默认地址）
  VideoQuality? _effectiveQuality(Post post) {
    final picked = _qualityChoice[post.id];
    if (picked != null) return picked;
    final qs = post.qualities;
    if (qs.isEmpty) return null;
    final router = RouterScope.of(context, listen: false);
    final pref = router.clarityPref;
    if (pref == 'auto') return null;
    int? want;
    switch (pref) {
      case '超清':
        want = 1080;
      case '高清':
        want = 720;
      case '标清':
        want = 480;
    }
    if (want == null) return null;
    int val(String s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    VideoQuality? best;
    int bestDiff = 1 << 30;
    for (final q in qs) {
      final d = (val(q.title) - want).abs();
      if (d < bestDiff) {
        bestDiff = d;
        best = q;
      }
    }
    return best;
  }

  // ===== 倍速 =====

  void _onSpeedChanged(double? boost, bool locks, double? lockedRate) {
    setState(() {
      _boost = boost;
      _locksSpeed = locks;
      // 对齐 SpeedHold.swift：暂停着长按直接倍速播放起来
      if (boost != null && !_playing) _playing = true;
      if (lockedRate != null) _rate = lockedRate;
    });
  }

  bool _canSwipeStream(Post post) =>
      !post.isGallery &&
      !_clean &&
      !_showsPanel &&
      !_writes &&
      !_theater &&
      _wheelCenter == null &&
      !_qualityOpen &&
      _boost == null;

  // ===== build =====

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final routeVisible = ModalRoute.of(context)?.isCurrent ?? true;
    if (_routeVisible != routeVisible) {
      _routeVisible = routeVisible;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!routeVisible) {
          // 被设置 / 搜索 / 首页 / 听抖音等页面盖住：立即停播并锁回竖屏
          if (_theater) _leaveTheater();
          _cancelWheel();
          SystemChrome.setPreferredOrientations(const [
            DeviceOrientation.portraitUp,
          ]);
        } else {
          _syncOrientationAllowance();
        }
      });
    }
    final raw = _sourcePosts(router);
    final StreamFeed? feed =
        widget.overridePosts == null ? router.feedOf(router.stream) : null;
    if (_lastStream != router.stream && widget.overridePosts == null) {
      final prev = _lastStream;
      _lastStream = router.stream;
      if (prev != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onStreamChanged(router.stream);
        });
      }
    }
    // 同步弹幕默认设置（设置页修改后回到播放页生效）
    if (_danmakuOn != router.danmakuOn && !_writes) {
      _danmakuOn = router.danmakuOn;
    }
    if (_danmakuLanes != router.danmakuLanes) {
      _danmakuLanes = router.danmakuLanes;
    }

    final loadingPlaceholder = raw.isEmpty && (feed?.loading ?? false);
    if (raw.isEmpty && !loadingPlaceholder) {
      return Theme(
        data: AweTheme.dark(),
        child: Surface(
          color: AweColors.pageDark,
          child: _EmptyFeed(router: router),
        ),
      );
    }
    final posts = raw.isEmpty ? demoPosts : raw;
    final cur = _currentIndex.clamp(0, posts.length - 1);
    if (cur != _currentIndex) {
      _currentIndex = cur;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final latest = _sourcePosts(RouterScope.of(context, listen: false));
        final max = (latest.isEmpty ? demoPosts.length : latest.length) - 1;
        if (_currentIndex > max) _currentIndex = max;
        if (_pageController.hasClients && _currentIndex <= max) {
          _pageController.jumpToPage(max);
        }
        if (mounted) setState(() {});
      });
    }
    final post = posts[cur];
    final galleryCount = (post.isGallery && post.imageUrls.isNotEmpty)
        ? post.imageUrls.length
        : (post.isGallery ? math.min(4, math.max(1, posts.length)) : 4);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    final quality = _effectiveQuality(post);
    final danmakuItems = _danmakuCache[post.id] ?? const <DanmakuItem>[];

    final glassBar = GlassBar(
      post: post,
      progressListenable: _progressState,
      galleryIndex: _galleryIndex,
      galleryCount: galleryCount,
      onGalleryFlip: (target) => setState(() {
        _galleryIndex = target;
        _galleryJumpIndex = target;
        _galleryJumpVersion++;
      }),
      playing: _playing,
      liked: router.isLiked(post),
      clean: _theater ? false : _clean,
      boost: _boost,
      rate: _rate,
      locksSpeed: _locksSpeed,
      onTogglePlay: () => setState(() => _playing = !_playing),
      onToggleLike: () => router.toggleLike(post),
      onScrub: (v) {
        _progressState.value = (
          progress: v,
          duration: _progressState.value.duration,
        );
      },
      onScrubEnd: (v) {
        setState(() {
          _seekTarget = v;
          _seekVersion++;
        });
      },
      onOpenPanel: _theater ? _toggleTheaterBar : _openCommentPanel,
      onExitClean: () => setState(() {
        _clean = false;
        _zoomed = false;
        _zoomState.value = (scale: 1.0, offset: Offset.zero);
      }),
      onResetRate: () => setState(() => _rate = 1.0),
      onAuthorTap: () => router.open(AppRoute.authorPage(post.author)),
    );

    return PopScope(
      canPop: !_showsPanel &&
          !_clean &&
          !_writes &&
          !_theater &&
          !_toolsOpen &&
          _wheelCenter == null &&
          !_qualityOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_qualityOpen) {
          setState(() => _qualityOpen = false);
        } else if (_wheelCenter != null) {
          _cancelWheel();
        } else if (_toolsOpen) {
          setState(() {
            _toolsOpen = false;
            _toolsCloseSignal++;
          });
        } else if (_theater) {
          _leaveTheater();
        } else if (_showsPanel) {
          _panelPull.value = 0;
          _bottomDragAccum = 0;
          setState(() => _showsPanel = false);
        } else if (_writes) {
          setState(() => _writes = false);
        } else if (_clean) {
          setState(() {
            _clean = false;
            _zoomed = false;
            _zoomState.value = (scale: 1.0, offset: Offset.zero);
          });
        }
      },
      child: Theme(
        data: AweTheme.dark(),
        child: Surface(
          color: AweColors.pageDark,
          child: Stack(
              children: [
                // 1) 视频画布 + 非阻塞狂戳点赞 + 长按倍速/轮盘
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _streamCtrl,
                    child: RepaintBoundary(
                      child: SpeedHoldDetector(
                      enabled: !post.isLive &&
                          !post.isGallery &&
                          !_clean &&
                          !_showsPanel &&
                          !_writes &&
                          _wheelCenter == null &&
                          !_qualityOpen,
                      onSpeedChanged: _onSpeedChanged,
                      onWheelBegan: _wheelBegan,
                      onWheelMoved: _wheelMoved,
                      onWheelEnded: _wheelEnded,
                      onWheelCancelled: _cancelWheel,
                      child: PokeDetector(
                        controller: _hearts,
                        allowPoke: _allowPoke,
                        onSingleTap: () => _handleSingleTap(post),
                        onPoke: (pos) => _onPoke(post, pos),
                        child: Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (e) => _onPointerDown(e, post),
                          onPointerMove: (e) => _onPointerMove(e, post),
                          onPointerUp: (e) => _onPointerUp(e),
                          onPointerCancel: (e) => _onPointerUp(e),
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onHorizontalDragStart: _canSwipeStream(post)
                                ? (_) {
                                    _hDragAccum = 0;
                                    if (!_channelSwiping) {
                                      setState(() => _channelSwiping = true);
                                    }
                                  }
                                : null,
                            onHorizontalDragUpdate: _canSwipeStream(post)
                                ? (d) {
                                    if (_activePointers.length >= 2) return;
                                    _hDragAccum += d.primaryDelta ?? 0;
                                  }
                                : null,
                            onHorizontalDragEnd: _canSwipeStream(post)
                                ? (d) {
                                    final v = d.primaryVelocity ?? 0;
                                    final dx = _hDragAccum;
                                    _hDragAccum = 0;
                                    if (!mounted) return;
                                    if (_channelSwiping) {
                                      setState(() => _channelSwiping = false);
                                    }
                                    if (dx <= -48 || v < -260) {
                                      _switchStream(1);
                                    } else if (dx >= 48 || v > 260) {
                                      _switchStream(-1);
                                    }
                                  }
                                : null,
                            onHorizontalDragCancel: () {
                              _hDragAccum = 0;
                              if (_channelSwiping && mounted) {
                                setState(() => _channelSwiping = false);
                              }
                            },
                            child: PageView.builder(
                              controller: _pageController,
                              scrollDirection: Axis.vertical,
                              allowImplicitScrolling: true,
                              // 对齐 WatchScreen.swift：清屏 / 面板 / 倍速 / 双指 / 写弹幕时锁定上下翻页
                              physics: (_clean ||
                                      _showsPanel ||
                                      _writes ||
                                      _toolsOpen ||
                                      _boost != null ||
                                      _activePointers.length >= 2 ||
                                      _wheelCenter != null ||
                                      _qualityOpen)
                                  ? const NeverScrollableScrollPhysics()
                                  : null,
                              itemCount: posts.length,
                              onPageChanged: (idx) {
                                if (idx < 0 || idx >= posts.length) return;
                                final nextPost = posts[idx];
                                _wheelCenter = null;
                                _wheelMain = null;
                                _qualityOpen = false;
                                _toolsOpen = false;
                                _writes = false;
                                _readsAll = false;
                                _clean = false;
                                _zoomed = false;
                                _zoomState.value = (scale: 1.0, offset: Offset.zero);
                                setState(() {
                                  _currentIndex = idx;
                                  _reportedIndex = idx;
                                  _galleryIndex = 0;
                                  _galleryJumpIndex = null;
                                  _progressState.value = (progress: 0.0, duration: 0);
                                  _playing = true;
                                });
                                if (widget.overridePosts == null) {
                                  router.setResumeIndex(
                                    idx,
                                    stream: router.stream,
                                    postId: nextPost.id,
                                  );
                                }
                                _ensureDanmaku(nextPost);
                                _syncOrientationAllowance();
                                if (_theater && !_isWideVideo(nextPost)) {
                                  _leaveTheater();
                                }
                                if (widget.overridePosts == null &&
                                    idx >= posts.length - 3) {
                                  router.loadMoreFeed();
                                }
                              },
                              itemBuilder: (context, idx) {
                                final item = posts[idx];
                                final isCurrent = idx == cur;
                                final itemQuality = isCurrent ? quality : null;
                                return _VideoCanvas(
                                  post: item,
                                  playing: _playing &&
                                      isCurrent &&
                                      !_backgrounded &&
                                      routeVisible,
                                  isActive: isCurrent,
                                  playbackSpeed: _boost ?? _rate,
                                  muted: _muted,
                                  videoUrlOverride:
                                      itemQuality?.url,
                                  preload: idx == cur + 1,
                                  pauseCapture: router.glassQuality == null ||
                                      _clean ||
                                      _showsPanel ||
                                      _toolsOpen ||
                                      _qualityOpen ||
                                      _wheelCenter != null,
                                  galleryJumpVersion:
                                      isCurrent ? _galleryJumpVersion : 0,
                                  galleryJumpIndex:
                                      isCurrent ? _galleryJumpIndex : null,
                                  seekVersion: isCurrent ? _seekVersion : 0,
                                  seekTarget: isCurrent ? _seekTarget : null,
                                  clean: _clean && isCurrent,
                                  zoom: _zoomState,
                                  onProgress: (p, dur) {
                                    if (!mounted || idx != cur) return;
                                    _progressState.value = (progress: p, duration: dur);
                                  },
                                  onEnded: () {
                                    if (!mounted || idx != cur) return;
                                    if (router.autoPlayNext && cur + 1 < posts.length) {
                                      _goToNextPage();
                                    }
                                  },
                                  onGalleryPageChanged: (i) {
                                    if (idx == cur) {
                                      setState(() => _galleryIndex = i);
                                    }
                                  },
                                  onGalleryZoomChanged: (z) {
                                    // 图集放大状态由 GalleryView 内部管理
                                  },
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                    builder: (context, child) {
                      final t = AweMotion.springCurve(
                        AweMotion.travel,
                        seconds: 0.36,
                      ).transform(_streamCtrl.value).clamp(0.0, 1.0);
                      if (_streamDir == 0 || t >= 0.999) return child!;
                      final w = MediaQuery.sizeOf(context).width;
                      return Transform.translate(
                        offset: Offset(w * 0.16 * (1 - t) * _streamDir, 0),
                        child: child,
                      );
                    },
                  ),
                ),

                // 弹幕渲染层
                if (!post.isGallery && !post.isLive)
                  Positioned.fill(
                    child: ValueListenableBuilder<({double progress, int duration})>(
                      valueListenable: _progressState,
                      builder: (context, ps, _) {
                        final totalSec = (ps.duration > 0 ? ps.duration : post.durationSeconds)
                            .toDouble();
                        return DanmakuLayer(
                          items: danmakuItems,
                          lanes: _danmakuLanes,
                          colorMode: _danmakuColorMode,
                          enabled: _danmakuOn && !_writes && !_showsPanel,
                          playing: _playing &&
                              !_backgrounded &&
                              routeVisible &&
                              !_showsPanel &&
                              !_writes,
                          positionSec: totalSec > 0 ? ps.progress * totalSec : 0,
                          speed: _boost ?? _rate,
                          topInset: topPad,
                          bottomInset: bottomPad,
                        );
                      },
                    ),
                  ),

                // 飘心渲染层（IgnorePointer + RepaintBoundary）
                Positioned.fill(child: HeartLayer(controller: _hearts)),

                // 2) 顶部悬浮
                if (!_theater) ...[
                  if (!post.isGallery && !post.isLive && !_clean && !_showsPanel && !_writes)
                    Positioned(
                      top: topPad + 4,
                      right: 14,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 横屏全屏入口常驻（对齐 iOS theaterEntry；竖屏视频也可强制横屏铺满）
                          AweGlassCircleButton(
                            glyph: AweGlyphs.expand,
                            size: 40,
                            iconSize: 16,
                            onTap: () => _enterTheater(),
                          ),
                          const SizedBox(width: 8),
                          AweGlassCircleButton(
                            glyph: AweGlyphs.search,
                            size: 40,
                            iconSize: 17,
                            onTap: () => router.open(AppRoute.search),
                          ),
                        ],
                      ),
                    ),
                  if (widget.isMain && !_clean && !_showsPanel && !_writes)
                    Positioned(
                      top: topPad + 4,
                      left: 14,
                      child: ChannelBar(
                        swiping: _channelSwiping,
                        expandSignal: _streamExpandSignal,
                        onCityTap: () => _pickCity(router),
                      ),
                    ),
                ],

                // 3) 工具条打开时的点击外部收起遮罩
                if (_toolsOpen && !_clean && !_showsPanel && !_theater)
                  Positioned.fill(
                    child: PressRegion(
                      onTap: () {
                        setState(() {
                          _toolsOpen = false;
                          _toolsCloseSignal++;
                        });
                      },
                      child: const SizedBox.expand(),
                    ),
                  ),

                // 4) 右下角拇指热区 50×104 竖排液态玻璃胶囊（CornerButtons + ToolStrip）
                if (!_clean && !_showsPanel && !_theater && !_writes)
                  Positioned(
                    right: 14,
                    bottom: bottomPad + 80,
                    child: BarItemPresence(
                      child: CornerButtons(
                        visible: true,
                        badge: router.hideBadges ? 0 : (widget.isMain ? router.allUnread : 0),
                        closeSignal: _toolsCloseSignal,
                        onOpenChanged: (open) {
                          if (mounted && _toolsOpen != open) {
                            setState(() => _toolsOpen = open);
                          }
                        },
                        secondaryGlyph:
                            widget.isMain ? AweGlyphs.message : AweGlyphs.back,
                        secondaryLabel: widget.isMain ? '消息' : '返回',
                        onSecondaryTap: () {
                          if (widget.isMain) {
                            router.open(AppRoute.messages);
                          } else {
                            Navigator.of(context).maybePop();
                          }
                        },
                        tools: _buildTools(router, post),
                      ),
                    ),
                  ),

                // 5) 底部：弹幕输入条 / 弹幕开关 + 文案 + 图集点 + GlassBar
                if (!_theater)
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: bottomPad + 14 + kb,
                    child: AweGlassFade(
                        visible: !_showsPanel && _wheelCenter == null && !_qualityOpen,
                        duration: const Duration(milliseconds: 160),
                        child: _writes
                          ? DanmakuInputBar(
                              onSend: (text) => _sendDanmaku(post, text),
                              onClose: () => setState(() => _writes = false),
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!_clean && !post.isLive && !post.isGallery)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 2, bottom: 4),
                                    child: DanmakuSwitch(
                                      isOn: _danmakuOn,
                                      lanes: _danmakuLanes,
                                      colorMode: _danmakuColorMode,
                                      onToggle: (v) {
                                        setState(() => _danmakuOn = v);
                                        router.setDanmakuOn(v);
                                      },
                                      onLanesChanged: (v) {
                                        setState(() => _danmakuLanes = v);
                                        router.setDanmakuLanes(v);
                                      },
                                      onWrite: _startWriting,
                                      onColorModeChanged: (v) =>
                                          setState(() => _danmakuColorMode = v),
                                    ),
                                  ),
                                if (!_clean && post.words.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(4, 0, 68, 12),
                                    child: PressRegion(
                                      onTap: () {
                                        setState(() => _readsAll = !_readsAll);
                                      },
                                      child: AnimatedSize(
                                        duration: const Duration(milliseconds: 220),
                                        curve: AweMotion.springCurve(AweMotion.travel),
                                        alignment: Alignment.topLeft,
                                        child: Text(
                                          post.words,
                                          key: ValueKey('words-${post.id}'),
                                          maxLines: _readsAll ? 8 : 3,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Colors.white.withValues(alpha: 0.92),
                                            fontSize: 15,
                                            height: 1.4,
                                            shadows: const [
                                              Shadow(
                                                color: Color(0x88000000),
                                                blurRadius: 10,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (!_clean && post.isGallery)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        for (int i = 0; i < galleryCount; i++)
                                          AnimatedContainer(
                                            duration: const Duration(milliseconds: 220),
                                            margin: const EdgeInsets.symmetric(horizontal: 3),
                                            width: i == _galleryIndex ? 16 : 6,
                                            height: 6,
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(
                                                alpha: i == _galleryIndex ? 0.92 : 0.35,
                                              ),
                                              borderRadius: BorderRadius.circular(999),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                Center(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.translucent,
                                    onVerticalDragStart: (_writes || _showsPanel || _clean)
                                        ? null
                                        : (_) {
                                            _bottomDragAccum = 0;
                                            _panelPull.value = 0;
                                          },
                                    onVerticalDragUpdate: (_writes || _showsPanel || _clean)
                                        ? null
                                        : (d) {
                                            _bottomDragAccum += d.primaryDelta ?? 0;
                                            if (_bottomDragAccum < 0) {
                                              final h = MediaQuery.sizeOf(context).height;
                                              _panelPull.value =
                                                  (-_bottomDragAccum / (h * 0.28))
                                                      .clamp(0.0, 0.96);
                                            }
                                          },
                                    onVerticalDragEnd: (_writes || _showsPanel || _clean)
                                        ? null
                                        : (d) {
                                            final v = d.primaryVelocity ?? 0;
                                            final pulled = _panelPull.value > 0.10 ||
                                                _bottomDragAccum < -16 ||
                                                v < -180;
                                            _bottomDragAccum = 0;
                                            if (pulled) {
                                              _openCommentPanel();
                                            } else {
                                              _panelPull.value = 0;
                                            }
                                          },
                                    onVerticalDragCancel: () {
                                      _bottomDragAccum = 0;
                                      _panelPull.value = 0;
                                    },
                                    child: RepaintBoundary(
                                      child: glassBar,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                      ),
                    ),

                // 6) 横屏全屏：退出按钮 + 暂停态中央可点播放键 + 自动隐藏的紧凑进度条
                if (_theater) ...[
                  if (!_playing)
                    Positioned.fill(
                      child: Center(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            setState(() => _playing = true);
                            _revealTheaterBar();
                          },
                          child: const SizedBox(width: 96, height: 96),
                        ),
                      ),
                    ),
                  // 退出按钮常驻：不随进度条 3.5s 自动隐藏，横屏随时一键回竖屏
                  if (!_clean)
                    Positioned(
                      top: topPad + 12,
                      left: 16,
                      child: AweGlassCircleButton(
                        glyph: AweGlyphs.chevronDown,
                        size: 44,
                        iconSize: 18,
                        onTap: _leaveTheater,
                      ),
                    ),
                  if (_theaterBar)
                    Positioned(
                      left: 20,
                      right: 20,
                      bottom: bottomPad + 10,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: RepaintBoundary(child: glassBar),
                        ),
                      ),
                    ),
                ],

                // 7) 轮盘（长按中间）
                if (_wheelCenter != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: RadialWheel(
                        center: _wheelCenter!,
                        petals: _wheelPetals(post),
                        selected: _wheelMain,
                      ),
                    ),
                  ),

                // 8) 清晰度档位条（松手落在清晰度上之后）
                if (_qualityOpen && post.qualities.isNotEmpty)
                  Positioned.fill(
                    child: QualityPicker(
                      levels: post.qualities,
                      current: quality,
                      onPick: (q) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _qualityChoice[post.id] = q;
                          _qualityOpen = false;
                          _seekTarget = _progressState.value.progress;
                          _seekVersion++;
                        });
                        router.showNotice('已切换清晰度：${q.title}');
                      },
                      onDismiss: () => setState(() => _qualityOpen = false),
                    ),
                  ),

                // 9) 评论区：从底部 GlassBar 原地长出的液态玻璃面板
                if (!_theater)
                  Positioned.fill(
                    child: PostPanelOverlay(
                      visible: _showsPanel,
                      post: post,
                      bottomPad: bottomPad,
                      liked: router.isLiked(post),
                      onToggleLike: () => router.toggleLike(post),
                      pull: _panelPull,
                      onClose: () => setState(() {
                        _showsPanel = false;
                        _panelPull.value = 0;
                        _bottomDragAccum = 0;
                      }),
                    ),
                  ),
              ],
            ),
        ),
      ),
    );
  }

  List<ToolStripItem> _buildTools(AppRouter router, Post post) {
    return [
      if (widget.isMain) ...[
        ToolStripItem(
          title: '刷新',
          glyph: AweGlyphs.refresh,
          onTap: () => router.loadRealFeed(),
        ),
        ToolStripItem(
          title: '首页',
          glyph: AweGlyphs.grid,
          onTap: () => router.open(AppRoute.wall),
        ),
        ToolStripItem(
          title: '我',
          glyph: AweGlyphs.person,
          onTap: () => router.open(AppRoute.me),
        ),
      ],
      ToolStripItem(
        title: '搜索',
        glyph: AweGlyphs.search,
        onTap: () => router.open(AppRoute.search),
      ),
      if (post.isGallery) ...[
        ToolStripItem(
          title: '保存',
          glyph: AweGlyphs.download,
          onTap: () => _savePost(post),
        ),
        ToolStripItem(
          title: '不感兴趣',
          glyph: AweGlyphs.thumbsDown,
          onTap: () => router.dislikePost(post),
        ),
        ToolStripItem(
          title: '设置',
          glyph: AweGlyphs.settings,
          onTap: () => router.open(AppRoute.settings),
        ),
      ] else ...[
        ToolStripItem(
          title: _muted ? '取消静音' : '静音',
          glyph: _muted ? AweGlyphs.volumeOff : AweGlyphs.volumeOn,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _muted = !_muted);
            router.showNotice(_muted ? '已静音' : '已开启声音');
          },
        ),
        ToolStripItem(
          title: _rate == 1.0 ? '倍速' : '倍速 ${SpeedLabel.format(_rate)}',
          glyph: AweGlyphs.speed,
          onTap: () {
            final next = _rate >= 2.0 ? 1.0 : _rate + 0.5;
            setState(() => _rate = next);
            router.showNotice('播放倍速：${SpeedLabel.format(next)}');
          },
        ),
        ToolStripItem(
          title: '清晰度',
          glyph: AweGlyphs.sparklesTv,
          onTap: () {
            if (post.qualities.isEmpty) {
              router.showNotice('当前视频仅有一路清晰度');
              return;
            }
            setState(() {
              _qualityOpen = true;
            });
          },
        ),
        ToolStripItem(
          title: '听抖音',
          glyph: AweGlyphs.headphones,
          onTap: () => router.open(AppRoute.listen(_currentIndex)),
        ),
        ToolStripItem(
          title: '横屏全屏',
          glyph: AweGlyphs.expand,
          onTap: () => _enterTheater(),
        ),
        ToolStripItem(
          title: '清屏',
          glyph: AweGlyphs.clean,
          onTap: () => setState(() {
            _clean = true;
            _toolsOpen = false;
          }),
        ),
        ToolStripItem(
          title: '更多',
          glyph: AweGlyphs.more,
          onTap: () => router.open(AppRoute.settings),
        ),
      ],
    ];
  }

  // ===== 多指手势：清屏 + 清屏内缩放/平移 =====

  void _onPointerDown(PointerDownEvent e, Post post) {
    final wasMulti = _activePointers.length >= 2;
    _activePointers[e.pointer] = e.position;
    final isMulti = _activePointers.length >= 2;
    if (isMulti && !wasMulti) {
      final pts = _activePointers.values.take(2).toList();
      _pinchStartDist = (pts[0] - pts[1]).distance;
      _pinchStartScale = _zoomState.value.scale;
      _pinchTriggered = false;
    }
  }

  void _onPointerMove(PointerMoveEvent e, Post post) {
    if (!_activePointers.containsKey(e.pointer)) return;
    _activePointers[e.pointer] = e.position;
    final pointers = _activePointers.values.take(2).toList();
    if (_activePointers.length >= 2 &&
        _pinchStartDist != null &&
        _pinchStartDist! > 16 &&
        !post.isLive &&
        !_showsPanel &&
        !_writes) {
      final dist = (pointers[0] - pointers[1]).distance;
      final ratio = dist / _pinchStartDist!;
      if (!_clean && ratio >= 1.18 && !_pinchTriggered) {
        _pinchTriggered = true;
        HapticFeedback.mediumImpact();
        _zoomState.value = (scale: 1.0, offset: Offset.zero);
        setState(() {
          _clean = true;
          _pinchStartScale = 1.0;
          _zoomed = false;
          _readsAll = false;
          _toolsOpen = false;
        });
        return;
      }
      if (_clean && !post.isGallery) {
        if (ratio <= 0.84 && _zoomState.value.scale <= 1.04 && !_zoomed) {
          // 捏合回 1× 以下：退出清屏
          HapticFeedback.mediumImpact();
          _zoomState.value = (scale: 1.0, offset: Offset.zero);
          setState(() {
            _clean = false;
            _zoomed = false;
          });
          _pinchTriggered = true;
          return;
        }
        final next = (_pinchStartScale * ratio).clamp(1.0, 3.0);
        final prev = _zoomState.value;
        if ((next - prev.scale).abs() > 0.005) {
          final nowZoomed = next > 1.04;
          _zoomState.value = (
            scale: next,
            offset: nowZoomed ? prev.offset : Offset.zero,
          );
          // 只在跨过放大阈值时重建一次（GlassBar 文案等），连续缩放只走画布 Transform
          if (nowZoomed != _zoomed) setState(() => _zoomed = nowZoomed);
        }
        return;
      }
      if (_clean && post.isGallery && ratio <= 0.84) {
        setState(() => _clean = false);
        _pinchTriggered = true;
      }
      return;
    }

    // 清屏放大后单指拖拽平移：只更新通知器，不重建整页/不重初始化视频
    if (_clean && _zoomed && _activePointers.length == 1 && !post.isGallery) {
      final size = MediaQuery.sizeOf(context);
      final z = _zoomState.value;
      final maxX = size.width * (z.scale - 1) / 2;
      final maxY = size.height * (z.scale - 1) / 2;
      final next = z.offset + e.delta;
      _zoomState.value = (
        scale: z.scale,
        offset: Offset(
          next.dx.clamp(-maxX, maxX),
          next.dy.clamp(-maxY, maxY),
        ),
      );
    }
  }

  void _onPointerUp(PointerEvent e) {
    final wasMulti = _activePointers.length >= 2;
    _activePointers.remove(e.pointer);
    if (_activePointers.length < 2) {
      _pinchStartDist = null;
      _pinchTriggered = false;
      _pinchStartScale = _zoomState.value.scale;
      if (wasMulti && mounted) setState(() {});
    }
  }

}

class _EmptyFeed extends StatelessWidget {
  const _EmptyFeed({required this.router});

  final AppRouter router;

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final isLive = router.stream == StreamKind.live;
    final isFollowing = router.stream == StreamKind.following;
    final loadFailed = router.feedOf(router.stream).loaded && !isLive && !isFollowing;
    final title = isLive
        ? '直播频道'
        : isFollowing && !router.isLoggedIn
            ? '登录后查看关注流'
            : loadFailed
                ? '暂时没有拉到内容'
                : '正在加载…';
    final subtitle = isLive
        ? '直播间播放暂未接入，可在首页直播频道进入示例直播间'
        : isFollowing && !router.isLoggedIn
            ? '关注流需要登录抖音账号'
            : '下拉或点击下方按钮重试';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: Color(0xFFFFFFFF),
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 13.5),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isFollowing && !router.isLoggedIn)
                  AweGlassPill(
                    height: 42,
                    onTap: () => router.open(AppRoute.login),
                    child: const Text(
                      '去登录',
                      style: TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else if (isLive)
                  AweGlassPill(
                    height: 42,
                    onTap: () => router.open(AppRoute.live),
                    child: const Text(
                      '进入直播间',
                      style: TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else if (router.feedOf(router.stream).loading)
                  const Text(
                    '正在连接抖音…',
                    style: TextStyle(color: Color(0x99FFFFFF), fontSize: 13),
                  )
                else
                  AweGlassPill(
                    height: 42,
                    onTap: () => router.loadRealFeed(notifyOnSuccess: true),
                    child: const Text(
                      '重新加载',
                      style: TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _VideoCanvas extends StatelessWidget {
  const _VideoCanvas({
    required this.post,
    required this.playing,
    required this.isActive,
    required this.playbackSpeed,
    required this.clean,
    this.muted = false,
    this.galleryJumpVersion = 0,
    this.galleryJumpIndex,
    this.seekVersion = 0,
    this.seekTarget,
    this.videoUrlOverride,
    this.preload = false,
    this.pauseCapture = false,
    this.zoom,
    this.onProgress,
    this.onEnded,
    this.onGalleryPageChanged,
    this.onGalleryZoomChanged,
  });

  final Post post;
  final bool playing;
  final bool isActive;
  final double playbackSpeed;
  final bool clean;
  final bool muted;
  final int galleryJumpVersion;
  final int? galleryJumpIndex;
  final int seekVersion;
  final double? seekTarget;
  final String? videoUrlOverride;
  final bool preload;
  final bool pauseCapture;
  final ValueListenable<({double scale, Offset offset})>? zoom;
  final void Function(double progress, int durationSeconds)? onProgress;
  final VoidCallback? onEnded;
  final ValueChanged<int>? onGalleryPageChanged;
  final ValueChanged<bool>? onGalleryZoomChanged;

  @override
  Widget build(BuildContext context) {
    if (post.isGallery) {
      final base = post.gradient;
      final slides = <List<Color>>[
        base,
        base.reversed.toList(),
        [base.first, AweColors.brand.withValues(alpha: 0.55), base.last],
        [base.last, base.first],
      ];
      return Stack(
        fit: StackFit.expand,
        children: [
          GalleryView(
            slides: slides,
            imageUrls: post.imageUrls,
            jumpVersion: galleryJumpVersion,
            jumpIndex: galleryJumpIndex,
            onPageChanged: onGalleryPageChanged,
            onZoomChanged: onGalleryZoomChanged,
          ),
        ],
      );
    }

    if (post.videoUrl != null && post.videoUrl!.isNotEmpty) {
      Widget content = Stack(
        fit: StackFit.expand,
        children: [
          AweVideoView(
            post: post,
            playing: playing,
            isActive: isActive,
            playbackSpeed: playbackSpeed,
            muted: muted,
            seekVersion: seekVersion,
            seekTarget: seekTarget,
            videoUrlOverride: videoUrlOverride,
            preload: preload,
            pauseCapture: pauseCapture,
            onProgress: onProgress,
            onEnded: onEnded,
          ),
          IgnorePointer(
            child: Center(
              child: _PauseMark(playing: playing),
            ),
          ),
        ],
      );
      final zoomListenable = zoom;
      if (clean && zoomListenable != null) {
        // 只重建 Transform 层：进入/进行清屏缩放时不触碰 AweVideoView 子树，播放进度不中断
        content = ValueListenableBuilder<({double scale, Offset offset})>(
          valueListenable: zoomListenable,
          child: content,
          builder: (context, z, child) {
            if (z.scale <= 1.001 && z.offset == Offset.zero) return child!;
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..translateByDouble(z.offset.dx, z.offset.dy, 0, 1)
                ..scaleByDouble(z.scale, z.scale, 1, 1),
              child: child,
            );
          },
        );
      }
      return ClipRect(child: content);
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: post.gradient,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 140,
            right: -40,
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            bottom: 90,
            left: -30,
            child: Container(
              width: 200,
              height: 200,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AweColors.brand.withValues(alpha: 0.16),
              ),
            ),
          ),
          IgnorePointer(child: Center(child: _PauseMark(playing: playing))),
        ],
      ),
    );
  }
}

/// 播放暂停标记：对齐 FeedCell.setPaused 的 spring(0.25, bounce 0.2)：1.3× → 1× 弹入 + 淡入
class _PauseMark extends StatelessWidget {
  const _PauseMark({required this.playing});

  final bool playing;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: playing ? 0.0 : 1.0),
      duration: const Duration(milliseconds: 260),
      curve: AweMotion.springCurve(
        SpringDescription.withDurationAndBounce(
          duration: const Duration(milliseconds: 250),
          bounce: 0.2,
        ),
        seconds: 0.26,
      ),
      builder: (context, t, _) {
        if (t <= 0.001) return const SizedBox.shrink();
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.scale(
            scale: 1.3 - 0.3 * t,
            child: const Icon(
              AweGlyphs.play,
              size: 64,
              color: Color(0xCCFFFFFF),
            ),
          ),
        );
      },
    );
  }
}
