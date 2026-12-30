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
import '../../core/native_bridge.dart';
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
/// - 双指：张开进清屏并回弹到 1×；清屏内再次张开才放大固定，捏合回 1× 退出清屏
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
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late final PageController _pageController = PageController(
    initialPage: widget.initialIndex,
  );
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
  // 清屏缩放/还原的弹簧过渡（对齐 iOS shrink: spring(0.36, bounce 0.14)）
  AnimationController? _zoomAnim;
  double _zoomFromScale = 1.0;
  double _zoomToScale = 1.0;
  Offset _zoomFromOffset = Offset.zero;
  Offset _zoomToOffset = Offset.zero;
  Curve _zoomCurve = Curves.easeOutCubic;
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
  bool _danmakuPanelOpen = false;
  int _danmakuLanes = 4;
  DanmakuColorMode _danmakuColorMode = DanmakuColorMode.solid;
  double _danmakuFontSize = 17;
  double _danmakuOpacity = 0.95;
  double _danmakuVertical = 0;
  int _danmakuSolidColor = 0xFFFFFF;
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
  final Map<int, Offset> _activePointers = {};
  final Map<int, Offset> _pinchBases = {};
  double? _pinchStartDist;
  Offset? _pinchStartMid;
  Duration _pinchStartTime = Duration.zero;
  double _pinchStartScale = 1.0;
  bool _pinchTriggered = false;

  /// 本次触摸从双指开始过（或出现过双指）：锁住横向换流 / 纵向翻页，
  /// 直到所有手指抬起，避免双指清屏时被带成左右滑换流。
  bool _multiGesture = false;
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController.addListener(_onPageScroll);
    final router = RouterScope.of(context, listen: false);
    _danmakuOn = router.danmakuOn;
    _danmakuLanes = router.danmakuLanes;
    _danmakuColorMode = danmakuColorModeFromName(router.danmakuColorMode);
    _danmakuFontSize = router.danmakuFontSize;
    _danmakuOpacity = router.danmakuOpacity;
    _danmakuVertical = router.danmakuVertical;
    _danmakuSolidColor = router.danmakuSolidColor;
    if (widget.overridePosts == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final r = RouterScope.of(context, listen: false);
        r.ensureStreamLoaded(r.stream);
        _ensureDanmaku(_currentPost(r));
        // 初始这条也要上报，否则未翻页就返回首页时胶囊会停在旧作品上
        final list = _sourcePosts(r);
        if (list.isNotEmpty) {
          final idx = _currentIndex.clamp(0, list.length - 1);
          r.setResumeIndex(idx, stream: r.stream, postId: list[idx].id);
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _ensureDanmaku(_currentPost(RouterScope.of(context, listen: false)));
        }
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
      var next =
          _progressState.value.progress +
          (0.25 * effective) / post.durationSeconds;
      if (next >= 1.0) {
        next = 0.0;
        if (router.autoPlayNext && idx + 1 < list.length) {
          _goToNextPage();
        }
      }
      _progressState.value = (progress: next, duration: post.durationSeconds);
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
            '· 双指张开：进入清屏（页面回弹到 1×）；清屏内再次张开可放大固定、拖拽平移\n'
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
    // inactive 只是瞬时失去焦点（通知栏下拉等），并不代表切到后台；
    // 只有 paused / hidden / detached 才停播。
    final backgrounded =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (backgrounded != _backgrounded && mounted) {
      if (backgrounded) _cancelWheel();
      setState(() => _backgrounded = backgrounded);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _hearts.dispose();
    _progressState.dispose();
    _streamCtrl.dispose();
    _zoomAnim?.dispose();
    _zoomState.dispose();
    _panelPull.dispose();
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    super.dispose();
  }

  // ===== 弹幕数据 =====

  void _ensureDanmaku(Post post) {
    if (!post.isReal || post.isGallery || post.isLive) return;
    if (_danmakuCache.containsKey(post.id) ||
        _danmakuLoading.contains(post.id)) {
      return;
    }
    _danmakuLoading.add(post.id);
    final bridge = RouterScope.of(context, listen: false).bridge;
    final id = post.id;
    final dur = post.durationSeconds > 0 ? post.durationSeconds * 1000 : 60000;
    bridge
        .fetchDanmaku(id, durationMs: dur)
        .then((raw) {
          if (!mounted) return;
          _danmakuLoading.remove(id);
          setState(() {
            _danmakuCache[id] = raw
                .map((e) => (id: e.id, text: e.text, offsetSec: e.offsetSec))
                .toList();
          });
        })
        .catchError((_) {
          if (!mounted) return;
          _danmakuLoading.remove(id);
          // 失败时不写入空缓存，避免 SDK 尚未就绪时永久无弹幕。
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
        offsetMs:
            (_progressState.value.progress *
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
      _cancelZoomAnim();
      _zoomState.value = (scale: 1.0, offset: Offset.zero);
    });
  }

  // ===== 流切换 =====

  void _switchStream(int delta) {
    if (widget.overridePosts != null) return;
    final router = RouterScope.of(context, listen: false);
    final shown = router.shownStreams
        .where((s) => s != StreamKind.live)
        .toList();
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
    if (_showsPanel || _clean || _writes) return;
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
      _openLive(post);
      return;
    }
    setState(() => _playing = !_playing);
  }

  /// 打开真实直播间：推荐卡片自带 webRid 时直接进这间，否则进直播推荐列表
  void _openLive(Post post) {
    final router = RouterScope.of(context, listen: false);
    final room = post.liveRoom;
    if (room != null && room.webRid.isNotEmpty) {
      router.open(AppRoute.liveRoom(room, rooms: [room]));
    } else {
      router.open(AppRoute.live);
    }
  }

  bool _allowPoke() {
    if (_clean || _showsPanel || _writes) return false;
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
        value:
            currentQ?.title ??
            (router.clarityPref == 'auto' ? '自动' : router.clarityPref),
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

  void _sharePost(Post post) {
    final router = RouterScope.of(context, listen: false);
    final link = 'https://www.douyin.com/video/${post.id}';
    final text = post.words.isEmpty ? '分享一条抖音作品 $link' : '${post.words} $link';
    HapticFeedback.selectionClick();
    () async {
      final ok = await NativeBridge.shareText(text);
      if (!mounted || ok) return;
      router.showNotice('没有可用的分享应用');
    }();
  }

  void _savePost(Post post) {
    final router = RouterScope.of(context, listen: false);
    if (!post.isReal) {
      router.showNotice('请等待真实作品加载完成');
      return;
    }
    if (post.isLive) {
      router.showNotice('直播间暂不支持保存');
      return;
    }
    router.showNotice(post.isGallery ? '正在保存图集到相册…' : '正在保存视频到相册…');
    () async {
      try {
        final videoUrl = post.isGallery ? null : _effectiveQuality(post)?.url;
        final saved = await NativeBridge.savePostToGallery(
          post,
          videoUrl: videoUrl,
        );
        if (!mounted) return;
        if (saved <= 0) {
          router.showNotice('保存失败');
        } else if (post.isGallery) {
          router.showNotice('已保存 $saved 张图片到相册');
        } else {
          router.showNotice('已保存到相册');
        }
      } catch (e) {
        if (!mounted) return;
        final msg = e.toString().replaceFirst('Exception: ', '');
        router.showNotice('保存失败：$msg');
      }
    }();
  }

  void _wheelBegan(Offset p) {
    final router = RouterScope.of(context, listen: false);
    final post = _currentPost(router);
    if (_clean || _showsPanel || _writes || post.isGallery || post.isLive) {
      return;
    }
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
          // 被设置 / 搜索 / 首页 / 听抖音等页面盖住：收起临时浮层
          _cancelWheel();
        }
      });
    }
    final raw = _sourcePosts(router);
    final StreamFeed? feed = widget.overridePosts == null
        ? router.feedOf(router.stream)
        : null;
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
    if (_danmakuFontSize != router.danmakuFontSize) {
      _danmakuFontSize = router.danmakuFontSize;
    }
    if (_danmakuOpacity != router.danmakuOpacity) {
      _danmakuOpacity = router.danmakuOpacity;
    }
    if (_danmakuVertical != router.danmakuVertical) {
      _danmakuVertical = router.danmakuVertical;
    }
    if (_danmakuSolidColor != router.danmakuSolidColor) {
      _danmakuSolidColor = router.danmakuSolidColor;
    }
    if (_danmakuColorMode.name != router.danmakuColorMode) {
      _danmakuColorMode = danmakuColorModeFromName(router.danmakuColorMode);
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
      clean: _clean,
      // 清屏内放大是临时预览（松手即弹簧回 1×），不再常驻放大态/还原按钮
      zoomed: false,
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
      onExitClean: _exitClean,
      onRestoreZoom: _restoreZoom,
      onResetRate: () => setState(() => _rate = 1.0),
      onAuthorTap: () => router.open(AppRoute.authorPage(post.author)),
    );

    return PopScope(
      canPop:
          !_danmakuPanelOpen &&
          !_showsPanel &&
          !_clean &&
          !_writes &&
          !_toolsOpen &&
          _wheelCenter == null &&
          !_qualityOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_danmakuPanelOpen) {
          setState(() => _danmakuPanelOpen = false);
        } else if (_qualityOpen) {
          setState(() => _qualityOpen = false);
        } else if (_wheelCenter != null) {
          _cancelWheel();
        } else if (_toolsOpen) {
          setState(() {
            _toolsOpen = false;
            _toolsCloseSignal++;
          });
        } else if (_showsPanel) {
          _panelPull.value = 0;
          _bottomDragAccum = 0;
          setState(() => _showsPanel = false);
        } else if (_writes) {
          setState(() => _writes = false);
        } else if (_clean) {
          _exitClean();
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
                      enabled:
                          !post.isLive &&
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
                                    // 双指手势期间（或本次触摸出现过多指）不参与换流，
                                    // 防止双指清屏时被识别成左右滑。
                                    if (_multiGesture ||
                                        _activePointers.length > 1) {
                                      _hDragAccum = 0;
                                      return;
                                    }
                                    _hDragAccum = 0;
                                    if (!_channelSwiping) {
                                      setState(() => _channelSwiping = true);
                                    }
                                  }
                                : null,
                            onHorizontalDragUpdate: _canSwipeStream(post)
                                ? (d) {
                                    if (_multiGesture ||
                                        _activePointers.length > 1) {
                                      _hDragAccum = 0;
                                      return;
                                    }
                                    _hDragAccum += d.primaryDelta ?? 0;
                                  }
                                : null,
                            onHorizontalDragEnd: _canSwipeStream(post)
                                ? (d) {
                                    final v = d.primaryVelocity ?? 0;
                                    final dx = _hDragAccum;
                                    _hDragAccum = 0;
                                    if (!mounted) return;
                                    if (_multiGesture ||
                                        _activePointers.length > 1) {
                                      if (_channelSwiping) {
                                        setState(() => _channelSwiping = false);
                                      }
                                      return;
                                    }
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
                              physics:
                                  (_clean ||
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
                                _cancelZoomAnim();
                                _zoomState.value = (
                                  scale: 1.0,
                                  offset: Offset.zero,
                                );
                                setState(() {
                                  _currentIndex = idx;
                                  _reportedIndex = idx;
                                  _galleryIndex = 0;
                                  _galleryJumpIndex = null;
                                  _progressState.value = (
                                    progress: 0.0,
                                    duration: 0,
                                  );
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
                                  playing:
                                      _playing &&
                                      isCurrent &&
                                      !_backgrounded &&
                                      routeVisible,
                                  isActive: isCurrent,
                                  playbackSpeed: _boost ?? _rate,
                                  muted: _muted,
                                  videoUrlOverride: itemQuality?.url,
                                  dynamicGlass: router.glassDynamic,
                                  // 前后相邻页都预热（参考 flutter_video_feed 的 3 路控制器缓存）：
                                  // 回滑上一页时播放器已就绪，不再现建 ExoPlayer 造成卡顿。
                                  preload: idx == cur + 1 || idx == cur - 1,
                                  galleryJumpVersion: isCurrent
                                      ? _galleryJumpVersion
                                      : 0,
                                  galleryJumpIndex: isCurrent
                                      ? _galleryJumpIndex
                                      : null,
                                  seekVersion: isCurrent ? _seekVersion : 0,
                                  seekTarget: isCurrent ? _seekTarget : null,
                                  zoom: _zoomState,
                                  onProgress: (p, dur) {
                                    if (!mounted || idx != cur) return;
                                    _progressState.value = (
                                      progress: p,
                                      duration: dur,
                                    );
                                  },
                                  onEnded: () {
                                    if (!mounted || idx != cur) return;
                                    if (router.autoPlayNext &&
                                        cur + 1 < posts.length) {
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
                                  onSave: () => _savePost(item),
                                  onShare: () => _sharePost(item),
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
                  child:
                      ValueListenableBuilder<({double progress, int duration})>(
                        valueListenable: _progressState,
                        builder: (context, ps, _) {
                          final totalSec =
                              (ps.duration > 0
                                      ? ps.duration
                                      : post.durationSeconds)
                                  .toDouble();
                          return DanmakuLayer(
                            items: danmakuItems,
                            lanes: _danmakuLanes,
                            colorMode: _danmakuColorMode,
                            fontSize: _danmakuFontSize,
                            opacity: _danmakuOpacity,
                            vertical: _danmakuVertical,
                            solidColor: Color(0xFF000000 | _danmakuSolidColor),
                            enabled: _danmakuOn && !_writes && !_showsPanel,
                            playing:
                                _playing &&
                                !_backgrounded &&
                                routeVisible &&
                                !_showsPanel &&
                                !_writes,
                            positionSec: totalSec > 0
                                ? ps.progress * totalSec
                                : 0,
                            speed: _boost ?? _rate,
                            topInset: topPad,
                            bottomInset: bottomPad,
                          );
                        },
                      ),
                ),

              // 飘心渲染层（IgnorePointer + RepaintBoundary）
              Positioned.fill(child: HeartLayer(controller: _hearts)),

              // 2) 顶部悬浮：进出清屏 / 面板时走 prism 同款玻璃弹簧显隐，
              //    不再一帧硬切（搜索钮从 1.2 缩回 1 淡入，频道栏横向锚定）
              Positioned(
                top: topPad + 4,
                right: 14,
                child: AweGlassReveal(
                  visible:
                      !post.isGallery &&
                      !post.isLive &&
                      !_clean &&
                      !_showsPanel &&
                      !_writes,
                  scaleFrom: 1.2,
                  child: AweGlassCircleButton(
                    glyph: AweGlyphs.search,
                    size: 40,
                    iconSize: 17,
                    onTap: () => router.open(AppRoute.search),
                  ),
                ),
              ),
              Positioned(
                top: topPad + 4,
                left: 14,
                child: AweGlassReveal(
                  visible: widget.isMain && !_clean && !_showsPanel && !_writes,
                  scaleFrom: 1.08,
                  alignment: Alignment.centerLeft,
                  child: ChannelBar(
                    swiping: _channelSwiping,
                    expandSignal: _streamExpandSignal,
                    onCityTap: () => _pickCity(router),
                  ),
                ),
              ),

              // 3) 工具条打开时的点击外部收起遮罩
              if (_toolsOpen && !_clean && !_showsPanel)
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
              //    常驻挂载，仅切 visible：进入清屏/评论时玻璃胶囊弹簧淡出，
              //    回来时从 1.2 缩回 1，不再一帧消失/出现。
              Positioned(
                right: 14,
                bottom: bottomPad + 80,
                child: AweGlassReveal(
                  visible: !_clean && !_showsPanel && !_writes,
                  alignment: Alignment.bottomRight,
                  child: BarItemPresence(
                    child: CornerButtons(
                      visible: !_clean && !_showsPanel && !_writes,
                      badge: router.hideBadges
                          ? 0
                          : (widget.isMain ? router.allUnread : 0),
                      closeSignal: _toolsCloseSignal,
                      onOpenChanged: (open) {
                        if (mounted && _toolsOpen != open) {
                          setState(() => _toolsOpen = open);
                        }
                      },
                      secondaryGlyph: widget.isMain
                          ? AweGlyphs.message
                          : AweGlyphs.back,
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
              ),

              // 5) 底部：弹幕输入条 / 弹幕开关 + 文案 + 图集点 + GlassBar
              Positioned(
                left: 14,
                right: 14,
                bottom: bottomPad + 14 + kb,
                child: AweGlassFade(
                  visible:
                      !_showsPanel && _wheelCenter == null && !_qualityOpen,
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
                                padding: const EdgeInsets.only(
                                  left: 2,
                                  bottom: 4,
                                ),
                                child: DanmakuSwitch(
                                  onOpenSettings: () {
                                    setState(() {
                                      _danmakuPanelOpen = true;
                                    });
                                  },
                                  isOn: _danmakuOn,
                                  lanes: _danmakuLanes,
                                  colorMode: _danmakuColorMode,
                                  fontSize: _danmakuFontSize,
                                  opacity: _danmakuOpacity,
                                  vertical: _danmakuVertical,
                                  solidColor: _danmakuSolidColor,
                                  onToggle: (v) {
                                    setState(() => _danmakuOn = v);
                                    router.setDanmakuOn(v);
                                    if (v) _ensureDanmaku(post);
                                  },
                                  onLanesChanged: (v) {
                                    setState(() => _danmakuLanes = v);
                                    router.setDanmakuLanes(v);
                                  },
                                  onFontSizeChanged: (v) {
                                    setState(() => _danmakuFontSize = v);
                                    router.setDanmakuFontSize(v);
                                  },
                                  onOpacityChanged: (v) {
                                    setState(() => _danmakuOpacity = v);
                                    router.setDanmakuOpacity(v);
                                  },
                                  onVerticalChanged: (v) {
                                    setState(() => _danmakuVertical = v);
                                    router.setDanmakuVertical(v);
                                  },
                                  onSolidColorChanged: (v) {
                                    setState(() {
                                      _danmakuSolidColor = v;
                                      _danmakuColorMode =
                                          DanmakuColorMode.solid;
                                    });
                                    router.setDanmakuSolidColor(v);
                                  },
                                  onWrite: _startWriting,
                                  onColorModeChanged: (v) {
                                    setState(() => _danmakuColorMode = v);
                                    router.setDanmakuColorMode(v.name);
                                  },
                                ),
                              ),
                            if (!_clean && post.words.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  4,
                                  0,
                                  68,
                                  12,
                                ),
                                child: PressRegion(
                                  onTap: () {
                                    setState(() => _readsAll = !_readsAll);
                                  },
                                  child: AnimatedSize(
                                    duration: const Duration(milliseconds: 220),
                                    curve: AweMotion.springCurve(
                                      AweMotion.travel,
                                    ),
                                    alignment: Alignment.topLeft,
                                    child: Text(
                                      post.words,
                                      key: ValueKey('words-${post.id}'),
                                      maxLines: _readsAll ? 8 : 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white.withValues(
                                          alpha: 0.92,
                                        ),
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
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        margin: const EdgeInsets.symmetric(
                                          horizontal: 3,
                                        ),
                                        width: i == _galleryIndex ? 16 : 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(
                                            alpha: i == _galleryIndex
                                                ? 0.92
                                                : 0.35,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            Center(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onVerticalDragStart:
                                    (_writes || _showsPanel || _clean)
                                    ? null
                                    : (_) {
                                        _bottomDragAccum = 0;
                                        _panelPull.value = 0;
                                      },
                                onVerticalDragUpdate:
                                    (_writes || _showsPanel || _clean)
                                    ? null
                                    : (d) {
                                        _bottomDragAccum += d.primaryDelta ?? 0;
                                        if (_bottomDragAccum < 0) {
                                          final h = MediaQuery.sizeOf(
                                            context,
                                          ).height;
                                          _panelPull.value =
                                              (-_bottomDragAccum / (h * 0.28))
                                                  .clamp(0.0, 0.96);
                                        }
                                      },
                                onVerticalDragEnd:
                                    (_writes || _showsPanel || _clean)
                                    ? null
                                    : (d) {
                                        final v = d.primaryVelocity ?? 0;
                                        final pulled =
                                            _panelPull.value > 0.10 ||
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
                                child: RepaintBoundary(child: glassBar),
                              ),
                            ),
                          ],
                        ),
                ),
              ),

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

              // 8) 清晰度档位条（松手落在清晰度上之后）：常驻挂载，显隐走玻璃弹簧
              if (post.qualities.isNotEmpty)
                Positioned.fill(
                  child: QualityPicker(
                    visible: _qualityOpen,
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

              // 8.5) 独立弹幕设置弹窗层：必须关闭才能操作底下视频与控件
              if (_danmakuPanelOpen)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _danmakuPanelOpen = false),
                    onVerticalDragStart: (_) {},
                    onVerticalDragUpdate: (_) {},
                    onHorizontalDragStart: (_) {},
                    onHorizontalDragUpdate: (_) {},
                    child: ColoredBox(
                      color: const Color(0x52000000),
                      child: SafeArea(
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              16,
                              16,
                              bottomPad + 86,
                            ),
                            child: GestureDetector(
                              onTap: () {},
                              child: DanmakuSettingsPanel(
                                isOn: _danmakuOn,
                                lanes: _danmakuLanes,
                                colorMode: _danmakuColorMode,
                                fontSize: _danmakuFontSize,
                                opacity: _danmakuOpacity,
                                vertical: _danmakuVertical,
                                solidColor: _danmakuSolidColor,
                                onClose: () => setState(
                                  () => _danmakuPanelOpen = false,
                                ),
                                onToggle: (v) {
                                  setState(() => _danmakuOn = v);
                                  router.setDanmakuOn(v);
                                  if (v) _ensureDanmaku(post);
                                },
                                onLanesChanged: (v) {
                                  setState(() => _danmakuLanes = v);
                                  router.setDanmakuLanes(v);
                                },
                                onFontSizeChanged: (v) {
                                  setState(() => _danmakuFontSize = v);
                                  router.setDanmakuFontSize(v);
                                },
                                onOpacityChanged: (v) {
                                  setState(() => _danmakuOpacity = v);
                                  router.setDanmakuOpacity(v);
                                },
                                onVerticalChanged: (v) {
                                  setState(() => _danmakuVertical = v);
                                  router.setDanmakuVertical(v);
                                },
                                onSolidColorChanged: (v) {
                                  setState(() {
                                    _danmakuSolidColor = v;
                                    _danmakuColorMode =
                                        DanmakuColorMode.solid;
                                  });
                                  router.setDanmakuSolidColor(v);
                                },
                                onColorModeChanged: (v) {
                                  setState(() => _danmakuColorMode = v);
                                  router.setDanmakuColorMode(v.name);
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // 9) 评论区：从底部 GlassBar 原地长出的液态玻璃面板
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
      ToolStripItem(
        title: '刷新',
        glyph: AweGlyphs.refresh,
        onTap: () => router.loadRealFeed(),
      ),
      ToolStripItem(
        title: '首页',
        glyph: AweGlyphs.grid,
        // 卡片墙是根路由：主播放页与卡片墙打开的播放页都直接返回上一层（缩回胶囊/卡片）。
        // 点工具时本帧还处于「工具条展开」状态，PopScope 会拦住 maybePop，
        // 所以等收起工具条的这一帧重建完再返回。
        onTap: () {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) router.pop();
          });
        },
      ),
      ToolStripItem(
        title: '我',
        glyph: AweGlyphs.person,
        onTap: () => router.open(AppRoute.me),
      ),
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

  // ===== 清屏缩放弹簧 =====

  void _cancelZoomAnim() {
    _zoomAnim?.dispose();
    _zoomAnim = null;
  }

  void _springZoomTo(
    double scale,
    Offset offset, {
    Duration duration = const Duration(milliseconds: 340),
    double bounce = 0.14,
  }) {
    _cancelZoomAnim();
    final ctrl = AnimationController(vsync: this, duration: duration);
    _zoomAnim = ctrl;
    _zoomFromScale = _zoomState.value.scale;
    _zoomFromOffset = _zoomState.value.offset;
    _zoomToScale = scale;
    _zoomToOffset = offset;
    _zoomCurve = AweMotion.springCurve(
      SpringDescription.withDurationAndBounce(
        duration: duration,
        bounce: bounce,
      ),
      seconds: duration.inMilliseconds / 1000,
    );
    ctrl.addListener(() {
      if (!mounted) return;
      final t = _zoomCurve.transform(ctrl.value.clamp(0.0, 1.0));
      _zoomState.value = (
        scale: (_zoomFromScale + (_zoomToScale - _zoomFromScale) * t).clamp(
          0.2,
          4.0,
        ),
        offset: Offset.lerp(_zoomFromOffset, _zoomToOffset, t)!,
      );
    });
    ctrl.forward();
  }

  /// 清屏放大态点「还原」：缩放回 1× 并回弹，保持在清屏态
  void _restoreZoom() {
    if (!_clean) return;
    HapticFeedback.selectionClick();
    _pinchTriggered = true;
    _springZoomTo(
      1.0,
      Offset.zero,
      duration: const Duration(milliseconds: 300),
    );
    if (_zoomed) setState(() => _zoomed = false);
  }

  /// 退出清屏：弹簧缩回 1×（不再瞬间跳变、也不会停在放大后的画面）
  void _exitClean({bool spring = true}) {
    if (!_clean) return;
    _pinchStartDist = null;
    _pinchTriggered = false;
    if (spring) {
      _springZoomTo(
        1.0,
        Offset.zero,
        duration: const Duration(milliseconds: 320),
      );
    } else {
      _cancelZoomAnim();
      _zoomState.value = (scale: 1.0, offset: Offset.zero);
    }
    setState(() {
      _clean = false;
      _zoomed = false;
    });
  }

  // ===== 多指手势：清屏 + 清屏内缩放/平移 =====

  void _onPointerDown(PointerDownEvent e, Post post) {
    final wasMulti = _activePointers.length >= 2;
    _activePointers[e.pointer] = e.position;
    final isMulti = _activePointers.length >= 2;
    if (isMulti) _multiGesture = true;
    if (isMulti != wasMulti && mounted) {
      // 立刻重建：PageView 在双指期间锁定翻页，避免清屏手势顺带翻到下一条
      setState(() {
        if (isMulti && _channelSwiping) _channelSwiping = false;
      });
    }
    if (isMulti && !wasMulti) {
      final entries = _activePointers.entries.take(2).toList();
      final p0 = entries[0].value;
      final p1 = entries[1].value;
      _cancelZoomAnim();
      _pinchStartDist = (p0 - p1).distance;
      _pinchStartMid = (p0 + p1) / 2;
      _pinchStartTime = e.timeStamp;
      _pinchStartScale = _zoomState.value.scale;
      _pinchTriggered = false;
      _pinchBases
        ..clear()
        ..[entries[0].key] = p0
        ..[entries[1].key] = p1;
    }
  }

  void _onPointerMove(PointerMoveEvent e, Post post) {
    if (!_activePointers.containsKey(e.pointer)) return;
    _activePointers[e.pointer] = e.position;
    final pointers = _activePointers.values.take(2).toList();
    final startDist = _pinchStartDist;
    if (_activePointers.length >= 2 &&
        startDist != null &&
        startDist > 40 &&
        !post.isLive &&
        !_showsPanel &&
        !_writes) {
      final dist = (pointers[0] - pointers[1]).distance;
      final ratio = dist / startDist;
      if (!_clean && !_pinchTriggered) {
        // 防误触：必须两指都明显向外分开、跨度够大、且持续一小段时间，
        // 才升级为清屏；普通双指滑动（间距基本不变）或两指轻点不会触发。
        final startMid = _pinchStartMid;
        final bases = _activePointers.keys.take(2).map((k) => _pinchBases[k]);
        final elapsed = e.timeStamp - _pinchStartTime;
        final grew = dist - startDist;
        final bothOutward =
            startMid != null &&
            bases.length == 2 &&
            bases.every((b) => b != null) &&
            () {
              final keys = _activePointers.keys.take(2).toList();
              final cur = [pointers[0], pointers[1]];
              var ok = true;
              for (var i = 0; i < 2; i++) {
                final base = _pinchBases[keys[i]];
                if (base == null) {
                  ok = false;
                  break;
                }
                final before = (base - startMid).distance;
                final after = (cur[i] - startMid).distance;
                if (after < before + 12) {
                  ok = false;
                  break;
                }
              }
              return ok;
            }();
        final armed =
            ratio >= 1.28 &&
            grew >= 48 &&
            elapsed >= const Duration(milliseconds: 60) &&
            bothOutward;
        if (armed) {
          _pinchTriggered = true;
          HapticFeedback.mediumImpact();
          _cancelZoomAnim();
          _zoomState.value = (scale: 0.92, offset: Offset.zero);
          setState(() {
            _clean = true;
            _pinchStartDist = dist;
            _pinchStartMid = (pointers[0] + pointers[1]) / 2;
            _pinchBases
              ..[(_activePointers.keys.take(2).toList())[0]] = pointers[0]
              ..[(_activePointers.keys.take(2).toList())[1]] = pointers[1];
            _pinchStartScale = 1.0;
            _zoomed = false;
            _readsAll = false;
            _hDragAccum = 0;
            _channelSwiping = false;
            if (_toolsOpen) _toolsCloseSignal++;
            _toolsOpen = false;
          });
          // 进入清屏的收缩弹入（iOS shrink spring：0.92 → 1.0）
          _springZoomTo(
            1.0,
            Offset.zero,
            duration: const Duration(milliseconds: 360),
          );
        }
        return;
      }
      if (_clean && !post.isGallery) {
        // 触发清屏的那一次手势不继续缩放；抬手后再次双指张开才临时放大。
        if (_pinchTriggered) return;
        _cancelZoomAnim();
        final rawNext = _pinchStartScale * ratio;
        if (rawNext <= 0.78 && _pinchStartScale <= 1.06) {
          // 清屏基准态捏合向内：退出清屏
          HapticFeedback.mediumImpact();
          _exitClean();
          _pinchTriggered = true;
          return;
        }
        // 还原上一版手感：清屏内双指可跟手撑到任意大小（1×~3×），
        // 松手统一弹簧回弹到 1×，但仍停留在清屏页面。
        final next = rawNext.clamp(1.0, 3.0);
        final prev = _zoomState.value;
        if ((next - prev.scale).abs() > 0.002 ||
            (next <= 1.001 && prev.offset != Offset.zero)) {
          final nowZoomed = next > 1.04;
          _zoomState.value = (
            scale: next,
            offset: nowZoomed ? prev.offset : Offset.zero,
          );
          if (nowZoomed != _zoomed) setState(() => _zoomed = nowZoomed);
        }
        return;
      }
      if (_clean && post.isGallery && ratio <= 0.84 && !_pinchTriggered) {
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
        offset: Offset(next.dx.clamp(-maxX, maxX), next.dy.clamp(-maxY, maxY)),
      );
    }
  }

  void _onPointerUp(PointerEvent e) {
    final wasMulti = _activePointers.length >= 2;
    final wasTrigger = _pinchTriggered;
    _activePointers.remove(e.pointer);
    _pinchBases.remove(e.pointer);
    if (_activePointers.length < 2) {
      _pinchStartDist = null;
      _pinchStartMid = null;
      _pinchTriggered = false;
      _pinchBases.clear();
      final z = _zoomState.value;
      if (_clean &&
          !wasTrigger &&
          (z.scale > 1.001 || z.scale < 0.999 || z.offset != Offset.zero)) {
        // 松手回弹到视频本来大小，但保持清屏态
        _springZoomTo(
          1.0,
          Offset.zero,
          duration: const Duration(milliseconds: 300),
        );
        if (_zoomed) setState(() => _zoomed = false);
      }
      _pinchStartScale = 1.0;
      if (wasMulti && mounted) setState(() {});
    }
    // 所有手指都抬起才解除多指锁定（仍有一指按着时继续保持锁定）
    if (_activePointers.isEmpty) {
      _multiGesture = false;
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
    final loadFailed =
        router.feedOf(router.stream).loaded && !isLive && !isFollowing;
    final title = isLive
        ? '直播频道'
        : isFollowing && !router.isLoggedIn
        ? '登录后查看关注流'
        : loadFailed
        ? '暂时没有拉到内容'
        : '正在加载…';
    final subtitle = isLive
        ? '直播频道暂无推荐，进入直播列表看看正在开播的房间'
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
    this.muted = false,
    this.galleryJumpVersion = 0,
    this.galleryJumpIndex,
    this.seekVersion = 0,
    this.seekTarget,
    this.videoUrlOverride,
    this.dynamicGlass = false,
    this.preload = false,
    this.zoom,
    this.onProgress,
    this.onEnded,
    this.onGalleryPageChanged,
    this.onGalleryZoomChanged,
    this.onSave,
    this.onShare,
  });

  final Post post;
  final bool playing;
  final bool isActive;
  final double playbackSpeed;
  final bool muted;
  final int galleryJumpVersion;
  final int? galleryJumpIndex;
  final int seekVersion;
  final double? seekTarget;
  final String? videoUrlOverride;
  final bool dynamicGlass;
  final bool preload;
  final ValueListenable<({double scale, Offset offset})>? zoom;
  final void Function(double progress, int durationSeconds)? onProgress;
  final VoidCallback? onEnded;
  final ValueChanged<int>? onGalleryPageChanged;
  final ValueChanged<bool>? onGalleryZoomChanged;
  final VoidCallback? onSave;
  final VoidCallback? onShare;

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
            menuBuilder: (i) => [
              PopupMenuItem(
                label: post.imageUrls.isEmpty ? '保存到相册' : '保存第 ${i + 1} 张到相册',
                onPressed: () => (onSave ?? () {})(),
              ),
              PopupMenuItem(
                label: '分享作品',
                onPressed: () => (onShare ?? () {})(),
              ),
            ],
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
            dynamicGlass: dynamicGlass,
            preload: preload,
            onProgress: onProgress,
            onEnded: onEnded,
          ),
          IgnorePointer(
            child: Center(child: _PauseMark(playing: playing)),
          ),
        ],
      );
      final zoomListenable = zoom;
      if (zoomListenable != null) {
        // 始终保留同一层 Transform（即使恒等也包着）：进入/退出清屏只改矩阵数值，
        // 树结构不变，AweVideoView 不会被卸载重建，播放器不重新初始化，
        // 视频不会从头播放、也不会卡一顿。
        content = ValueListenableBuilder<({double scale, Offset offset})>(
          valueListenable: zoomListenable,
          child: content,
          builder: (context, z, child) {
            final Matrix4 transform;
            if (z.scale == 1.0 && z.offset == Offset.zero) {
              transform = Matrix4.identity();
            } else {
              transform = Matrix4.identity()
                ..translateByDouble(z.offset.dx, z.offset.dy, 0, 1)
                ..scaleByDouble(z.scale, z.scale, 1, 1);
            }
            return Transform(
              alignment: Alignment.center,
              transform: transform,
              child: child!,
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
          IgnorePointer(
            child: Center(child: _PauseMark(playing: playing)),
          ),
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
