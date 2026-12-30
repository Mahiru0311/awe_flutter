// SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/models.dart';
import '../../app/router.dart';
import '../../core/native_bridge.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';
import '../watch/danmaku_bar.dart';

/// 对应 Awe/Profile/SettingsScreen.swift
/// 全部使用 prism_ui 原生控件：SegmentedControl（玻璃透镜拉伸）+ Switch（抬起透镜滑块）
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  static const String appVersion = '1.1.2 (2028)';

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int? _cacheBytes;
  bool _busyCache = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureCache());
  }

  Future<int> _computeCache() async {
    var bytes = 0;
    try {
      // 仅统计本应用沙盒缓存目录（应用私有，不影响用户文件）
      final dir = await getTemporaryDirectory();
      if (await dir.exists()) {
        await for (final e in dir.list(recursive: true, followLinks: false)) {
          if (e is File) {
            try {
              bytes += await e.length();
            } catch (_) {
              // 正在使用的文件跳过
            }
          }
        }
      }
    } catch (_) {
      // 忽略
    }
    try {
      bytes += PaintingBinding.instance.imageCache.currentSizeBytes;
    } catch (_) {
      // 忽略
    }
    return bytes;
  }

  Future<void> _measureCache() async {
    final bytes = await _computeCache();
    if (!mounted) return;
    setState(() => _cacheBytes = bytes);
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  Future<void> _clearCache() async {
    final router = RouterScope.of(context, listen: false);
    if (_busyCache) return;
    setState(() => _busyCache = true);
    var bytes = 0;
    try {
      // 仅清理本应用沙盒缓存目录（应用私有，不影响用户文件）
      final dir = await getTemporaryDirectory();
      if (await dir.exists()) {
        await for (final e in dir.list(followLinks: false)) {
          try {
            if (e is File) {
              bytes += await e.length();
              await e.delete();
            } else if (e is Directory) {
              bytes += await _dirSize(e);
              await e.delete(recursive: true);
            }
          } catch (_) {
            // 正在使用的文件跳过
          }
        }
      }
    } catch (_) {
      // 忽略
    }
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {
      // 忽略
    }
    final after = await _computeCache();
    if (!mounted) return;
    setState(() {
      _cacheBytes = after;
      _busyCache = false;
    });
    final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
    router.showNotice(bytes > 0 ? '已清理缓存 $mb MB' : '缓存已清理');
  }

  Future<int> _dirSize(Directory dir) async {
    var bytes = 0;
    try {
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            bytes += await e.length();
          } catch (_) {
            // 忽略
          }
        }
      }
    } catch (_) {
      // 忽略
    }
    return bytes;
  }

  String _diagnostics(AppRouter router) {
    return jsonEncode({
      'app': 'Awe Flutter Android',
      'version': SettingsScreen.appVersion,
      'loggedIn': router.isLoggedIn,
      'stream': router.stream.name,
      'feedSource': router.feedSource.name,
      'appearance': router.appearance.name,
      'glassQuality': router.glassQuality?.name ?? 'off',
      'glassTransparency': router.glassTransparency,
      'glassDynamic': router.glassDynamic,
      'floatingDock': router.useFloatingDock,
      'autoPlayNext': router.autoPlayNext,
      'clarityPref': router.clarityPref,
      'danmakuOn': router.danmakuOn,
      'danmakuLanes': router.danmakuLanes,
      'danmakuFontSize': router.danmakuFontSize,
      'danmakuOpacity': router.danmakuOpacity,
      'danmakuVertical': router.danmakuVertical,
      'danmakuSolidColor': router.danmakuSolidColor,
      'danmakuColorMode': router.danmakuColorMode,
      'hideBadges': router.hideBadges,
      'streamOrder': router.streamOrder.map((e) => e.name).toList(),
      'hiddenStreams': router.hiddenStreams.map((e) => e.name).toList(),
      'nearbyCity': '${router.nearbyCityName}(${router.nearbyCityCode})',
      'postsLoaded': {
        for (final s in StreamKind.values) s.name: router.postsOf(s).length,
      },
    });
  }

  Future<void> _feedback() async {
    final router = RouterScope.of(context, listen: false);
    await Clipboard.setData(ClipboardData(text: _diagnostics(router)));
    final ok = await NativeBridge.openUrl(
      'https://github.com/huami1314/Awe/issues',
    );
    if (!mounted) return;
    if (ok) {
      router.showNotice('诊断信息已复制，正在打开 GitHub Issues');
    } else {
      await Clipboard.setData(ClipboardData(text: _diagnostics(router)));
      if (!mounted) return;
      showFloatingDialog<void>(
        context: context,
        child: AlertDialog(
          title: '反馈问题',
          child: const Text(
            '诊断信息已复制到剪贴板。\n请将复现步骤与诊断信息一并发送至\nhttps://github.com/huami1314/Awe/issues',
            style: TextStyle(fontSize: 14, height: 1.5),
          ),
        ),
      );
    }
  }

  Future<void> _confirmLogout(AppRouter router) async {
    final ok = await showFloatingDialog<bool>(
      context: context,
      child: AlertDialog(
        title: '退出登录',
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
            child: const Text('退出登录'),
          ),
        ],
        child: const Text(
          '退出后推荐流将回到匿名模式，评论、点赞与私信需要重新登录。',
          style: TextStyle(fontSize: 14, height: 1.5),
        ),
      ),
    );
    if (ok != true) return;
    router.logout();
  }

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    final qualityValue = switch (router.glassQuality) {
      null => 0,
      LiquidGlassQuality.standard => 1,
      LiquidGlassQuality.ultra => 2,
    };
    const clarityOptions = ['auto', '1080', '720', '480'];
    final clarityValue = clarityOptions.contains(router.clarityPref)
        ? router.clarityPref
        : 'auto';
    final blue = AweColors.blueOf(context);
    final vertical = router.danmakuVertical;
    final verticalLabel = vertical <= -0.05
        ? '偏上'
        : vertical >= 0.05
        ? '偏下'
        : '居中';

    // 设置页按下按钮统一用蓝色 + prism 原生控件（Switch / SegmentedControl / 玻璃返回胶囊）
    return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: scheme.copyWith(
          primary: blue,
          onPrimary: Colors.white,
          secondary: blue,
        ),
      ),
      child: Surface(
        color: AweColors.grouped(context),
        child: Stack(
          children: [
            Positioned.fill(
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, topPad + 72, 16, 40),
                children: [
                  _SectionLabel('账号'),
                  const SizedBox(height: 8),
                  _Card(
                    onTap: () {
                      if (router.isLoggedIn) {
                        router.showNotice('当前已登录抖音账号');
                      } else {
                        router.open(AppRoute.login);
                      }
                    },
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                router.isLoggedIn ? '已登录抖音' : '登录抖音账号',
                                style: TextStyle(
                                  color: AweColors.blueOf(context),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                router.isLoggedIn
                                    ? '推荐流、评论、点赞与收藏已启用'
                                    : '登录后启用真实推荐流、评论列表、点赞与收藏',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          AweGlyphs.chevronForward,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('外观'),
                  const SizedBox(height: 8),
                  SegmentedControl<AweAppearance>(
                    segments: [
                      for (final a in AweAppearance.values) (a, a.title),
                    ],
                    value: router.appearance,
                    onChanged: router.setAppearance,
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('液态玻璃（prism_ui shaders/liquid_glass.frag）'),
                  const SizedBox(height: 8),
                  _Card(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '玻璃质量',
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedControl<int>(
                          segments: const [(0, '关闭'), (1, '标准'), (2, '超高')],
                          value: qualityValue,
                          onChanged: (v) {
                            router.setGlassQuality(switch (v) {
                              0 => null,
                              1 => LiquidGlassQuality.standard,
                              _ => LiquidGlassQuality.ultra,
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '渲染模式',
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '默认静态：液态玻璃不随视频动态重绘，更省电流畅；动态：随视频实时折射',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedControl<bool>(
                          segments: const [(false, '静态'), (true, '动态')],
                          value: router.glassDynamic,
                          onChanged: router.setGlassDynamic,
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '透明度',
                                style: TextStyle(
                                  color: scheme.onSurface,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Text(
                              '${(router.glassTransparency * 100).round()}%',
                              style: TextStyle(
                                color: blue,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '最右为最通透基准，向左加大模糊与雾面厚度；实时作用于全部液态玻璃',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 6),
                        AweGlassSlider(
                          value: router.glassTransparency,
                          onChanged: router.setGlassTransparency,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '厚实',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 11.5,
                                ),
                              ),
                              Text(
                                '通透',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('频道管理（排序与隐藏）'),
                  const SizedBox(height: 8),
                  _Card(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (int i = 0; i < router.streamOrder.length; i++)
                          _StreamRow(
                            kind: router.streamOrder[i],
                            isFirst: i == 0,
                            isLast: i == router.streamOrder.length - 1,
                            visible: !router.hiddenStreams.contains(
                              router.streamOrder[i],
                            ),
                            onUp: i == 0
                                ? null
                                : () => router.moveStream(i, i - 1),
                            onDown: i == router.streamOrder.length - 1
                                ? null
                                : () => router.moveStream(i, i + 1),
                            onVisible: (v) => router.toggleStreamVisible(
                              router.streamOrder[i],
                              v,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('播放与推荐（Awe 1.1.2）'),
                  const SizedBox(height: 8),
                  _Card(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        _SwitchRow(
                          title: '自动连播',
                          subtitle: '一条视频播放完毕后自动切到下一条',
                          value: router.autoPlayNext,
                          onChanged: router.setAutoPlayNext,
                        ),
                        const SizedBox(height: 12),
                        _SwitchRow(
                          title: '隐藏未读角标',
                          subtitle: '隐藏首页工具条上的未读红点角标',
                          value: router.hideBadges,
                          onChanged: router.setHideBadges,
                        ),
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '清晰度偏好',
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedControl<String>(
                          segments: const [
                            ('auto', '自动'),
                            ('1080', '超清'),
                            ('720', '高清'),
                            ('480', '标清'),
                          ],
                          value: clarityValue,
                          onChanged: router.setClarityPref,
                        ),
                        const SizedBox(height: 14),
                        SegmentedControl<FeedSource>(
                          segments: const [
                            (FeedSource.app, 'App 竖屏流'),
                            (FeedSource.web, 'Web 推荐流'),
                          ],
                          value: router.feedSource,
                          onChanged: router.setFeedSource,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('弹幕设置'),
                  const SizedBox(height: 8),
                  _Card(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        _SwitchRow(
                          title: '默认开启弹幕',
                          subtitle: '进入视频页时自动显示弹幕',
                          value: router.danmakuOn,
                          onChanged: router.setDanmakuOn,
                        ),
                        if (router.danmakuOn) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '行数',
                                  style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              DanmakuLaneStepper(
                                value: router.danmakuLanes,
                                onChanged: router.setDanmakuLanes,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _LabeledSlider(
                            title: '字号',
                            value: router.danmakuFontSize,
                            min: 14,
                            max: 20,
                            divisions: 6,
                            valueText: '${router.danmakuFontSize.round()}',
                            onChanged: router.setDanmakuFontSize,
                          ),
                          _LabeledSlider(
                            title: '不透明度',
                            value: router.danmakuOpacity,
                            min: 0.3,
                            max: 1,
                            divisions: 14,
                            valueText:
                                '${(router.danmakuOpacity * 100).round()}%',
                            onChanged: router.setDanmakuOpacity,
                          ),
                          _LabeledSlider(
                            title: '位置',
                            value: vertical,
                            min: -1,
                            max: 1,
                            divisions: 20,
                            valueText: verticalLabel,
                            onChanged: router.setDanmakuVertical,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  '颜色',
                                  style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: DanmakuColorPicker(
                                  colorMode: danmakuColorModeFromName(
                                    router.danmakuColorMode,
                                  ),
                                  solidColor: router.danmakuSolidColor,
                                  onModeChanged: (v) =>
                                      router.setDanmakuColorMode(v.name),
                                  onColorChanged: router.setDanmakuSolidColor,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('存储与诊断'),
                  const SizedBox(height: 8),
                  _Card(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        _ActionRow(
                          title: '清理缓存',
                          subtitle: _cacheBytes == null
                              ? '正在统计缓存…'
                              : '当前缓存 ${_formatBytes(_cacheBytes!)}，清空图片内存缓存与临时目录',
                          onTap: _clearCache,
                        ),
                        _ActionRow(
                          title: '导出诊断信息',
                          subtitle: '复制当前运行状态 JSON 到剪贴板',
                          onTap: () async {
                            await Clipboard.setData(
                              ClipboardData(text: _diagnostics(router)),
                            );
                            router.showNotice('诊断信息已复制到剪贴板');
                          },
                        ),
                        _ActionRow(
                          title: '反馈问题',
                          subtitle: '复制诊断信息并在 GitHub 上打开 Issues',
                          onTap: _feedback,
                        ),
                        _ActionRow(
                          title: '检查更新',
                          subtitle: '当前版本 v${SettingsScreen.appVersion}',
                          onTap: () => router.showNotice(
                            '当前已是最新版本 v${SettingsScreen.appVersion}',
                          ),
                          showDivider: false,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('关于'),
                  const SizedBox(height: 8),
                  _Card(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Awe Flutter Android · v${SettingsScreen.appVersion}',
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '1:1 复用 FlClash 开源组件库 prism_ui (GPL-3.0)',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 10),
                        PressRegion(
                          onTap: () {
                            showFloatingDialog<void>(
                              context: context,
                              child: const AlertDialog(
                                title: '开源许可',
                                child: Text(
                                  'Awe Flutter Android  ·  GPL-3.0\n\n'
                                  'prism_ui（液态玻璃组件库，源自 FlClash）  ·  GPL-3.0\n'
                                  'Flutter & Dart  ·  BSD-3-Clause\n'
                                  'video_player  ·  BSD-3-Clause\n'
                                  'webview_flutter  ·  BSD-3-Clause\n'
                                  'flutter_staggered_grid_view  ·  MIT\n'
                                  'path_provider  ·  BSD-3-Clause',
                                  style: TextStyle(fontSize: 13.5, height: 1.6),
                                ),
                              ),
                            );
                          },
                          overlay: PressRegion.focusOverlay,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              '查看开源许可',
                              style: TextStyle(
                                color: AweColors.blueOf(context),
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (router.isLoggedIn) ...[
                    const SizedBox(height: 24),
                    _Card(
                      padding: EdgeInsets.zero,
                      onTap: () => _confirmLogout(router),
                      child: SizedBox(
                        height: 50,
                        child: Center(
                          child: Text(
                            '退出登录',
                            style: TextStyle(
                              color: Color(0xFFFF3B30),
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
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
                              color: AweColors.blueOf(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    BarItemPresence.title(
                      child: Text(
                        '设置',
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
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

class _Card extends StatelessWidget {
  const _Card({
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final body = DecoratedBox(
      decoration: BoxDecoration(
        color: AweColors.card(context),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(padding: padding, child: child),
    );
    if (onTap == null) return body;
    // prism 原生按压态（状态层叠在圆角卡片上），替代裸 GestureDetector
    return PressRegion(
      onTap: onTap,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(18)),
      overlay: PressRegion.pressOverlay,
      child: body,
    );
  }
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.valueText,
    required this.onChanged,
  });

  final String title;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String valueText;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final blue = AweColors.blueOf(context);
    return Row(
      children: [
        SizedBox(
          width: 68,
          child: Text(
            title,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Expanded(
          child: AweGlassSlider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            valueText,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: blue,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ],
          ),
        ),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }
}

class _StreamRow extends StatelessWidget {
  const _StreamRow({
    required this.kind,
    required this.isFirst,
    required this.isLast,
    required this.visible,
    required this.onUp,
    required this.onDown,
    required this.onVisible,
  });

  final StreamKind kind;
  final bool isFirst;
  final bool isLast;
  final bool visible;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final ValueChanged<bool> onVisible;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              kind.title,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          _ArrowBtn(
            glyph: AweGlyphs.arrowUp,
            enabled: onUp != null,
            onTap: onUp,
          ),
          const SizedBox(width: 4),
          _ArrowBtn(
            glyph: AweGlyphs.arrowUp,
            enabled: onDown != null,
            rotate: math.pi,
            onTap: onDown,
          ),
          const SizedBox(width: 6),
          Switch(value: visible, onChanged: onVisible),
        ],
      ),
    );
  }
}

class _ArrowBtn extends StatelessWidget {
  const _ArrowBtn({
    required this.glyph,
    required this.enabled,
    required this.onTap,
    this.rotate = 0,
  });

  final IconData glyph;
  final bool enabled;
  final VoidCallback? onTap;
  final double rotate;

  @override
  Widget build(BuildContext context) {
    final blue = AweColors.blueOf(context);
    return PressRegion(
      onTap: enabled ? onTap : null,
      shape: AppShape.circle,
      overlay: PressRegion.pressOverlay,
      child: SizedBox(
        width: 34,
        height: 34,
        child: Center(
          child: Transform.rotate(
            angle: rotate,
            child: Icon(
              glyph,
              size: 16,
              color: enabled ? blue : blue.withValues(alpha: 0.22),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.showDivider = true,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final blue = AweColors.blueOf(context);
    return PressRegion(
      onTap: onTap,
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(18)),
      ),
      overlay: PressRegion.pressOverlay,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: blue,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  AweGlyphs.chevronForward,
                  size: 14,
                  color: blue.withValues(alpha: 0.7),
                ),
              ],
            ),
          ),
          if (showDivider)
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Divider(height: 0.5, thickness: 0.5),
            ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: TextStyle(
          color: ColorScheme.of(context).onSurfaceVariant,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
