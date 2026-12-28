// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import '../../app/router.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 对应 Awe/Profile/SettingsScreen.swift
/// 全部使用 prism_ui 原生控件：SegmentedControl（玻璃透镜拉伸）+ Switch（抬起透镜滑块）
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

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

    return Surface(
      color: AweColors.grouped(context),
      child: AweGlassHost(
        child: Stack(
          children: [
            Positioned.fill(
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, topPad + 72, 16, 40),
                children: [
                  _SectionLabel('账号'),
                  const SizedBox(height: 8),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (router.isLoggedIn) {
                        router.logout();
                      } else {
                        router.open(AppRoute.login);
                      }
                    },
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AweColors.card(context),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Padding(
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
                                      color: scheme.onSurface,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    router.isLoggedIn
                                        ? '推荐流、评论、点赞与收藏已启用（点击退出登录）'
                                        : '登录后启用真实推荐流、评论列表、点赞与收藏',
                                    style: TextStyle(
                                      color: scheme.onSurfaceVariant,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            GlyphIcon(
                              AweGlyphs.chevronForward,
                              size: 16,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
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
                  _SectionLabel('液态玻璃质量 (prism_ui shaders/liquid_glass.frag)'),
                  const SizedBox(height: 8),
                  SegmentedControl<int>(
                    segments: const [
                      (0, '关闭'),
                      (1, '标准'),
                      (2, '超高'),
                    ],
                    value: qualityValue,
                    onChanged: (v) {
                      router.setGlassQuality(switch (v) {
                        0 => null,
                        1 => LiquidGlassQuality.standard,
                        _ => LiquidGlassQuality.ultra,
                      });
                    },
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('交互实验'),
                  const SizedBox(height: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AweColors.card(context),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Padding(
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
                                  '悬浮 NavigationDock 预览',
                                  style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '开启 FlClash 原版可拖拽放大透镜底栏',
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: router.useFloatingDock,
                            onChanged: router.setUseFloatingDock,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _SectionLabel('播放与推荐（Awe 1.1.1）'),
                  const SizedBox(height: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '自动连播',
                                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      '一条视频播放完毕后自动切到下一条',
                                      style: TextStyle(fontSize: 12, color: Color(0x998E8E93)),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: router.autoPlayNext,
                                onChanged: router.setAutoPlayNext,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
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
                  ),
                  const SizedBox(height: 24),
                  _SectionLabel('关于'),
                  const SizedBox(height: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AweColors.card(context),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Awe Flutter Android · v1.1.0',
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
                        ],
                      ),
                    ),
                  ),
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
  steadyFrost: true,
                      height: 44,
                      padding: EdgeInsets.zero,
                      onTap: () => Navigator.of(context).maybePop(),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: GlyphIcon(
                            AweGlyphs.back,
                            size: 20,
                            color: scheme.onSurface,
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
      )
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
