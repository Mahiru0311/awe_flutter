// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'app/router.dart';
import 'app/ui_localizations.dart';
import 'core/awe_audio_service.dart';
import 'screens/wall/wall_screen.dart';
import 'shared/glass_surface.dart';
import 'theme/palette.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AweGlassTuning.bind();
  // 听抖音后台播放：先初始化 MediaSession / 前台服务，失败时不影响前台使用
  await AweAudioService.init();
  // 已移除横屏播放：全程竖屏，不做任何方向切换
  SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const AweApp());
}

class AweApp extends StatefulWidget {
  const AweApp({super.key});

  @override
  State<AweApp> createState() => _AweAppState();
}

class _AweAppState extends State<AweApp> {
  final AppRouter _router = AppRouter();
  late AweAppearance _appearance = _router.appearance;

  /// 隐藏签名页只构建一次并复用同一实例，避免 router 通知时反复重建平台视图
  late final Widget _hiddenBridge = Positioned(
    left: -200,
    top: -200,
    width: 1,
    height: 1,
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: WebViewWidget(controller: _router.bridge.controller),
      ),
    ),
  );

  @override
  void initState() {
    super.initState();
    _router.addListener(_onRouterChanged);
    // 对齐 iOS Router.init `path = [.feed]`：首帧后把主播放页压到卡片墙根路由上
    WidgetsBinding.instance.addPostFrameCallback((_) => _router.startFeed());
  }

  void _onRouterChanged() {
    if (!mounted) return;
    if (_router.appearance != _appearance) {
      setState(() => _appearance = _router.appearance);
    }
  }

  @override
  void dispose() {
    _router.removeListener(_onRouterChanged);
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 仅当外观变化时才重建 PrismApp；通知/点赞/翻页等高频通知只在 builder 内局部刷新
    return RouterScope(
      router: _router,
      child: PrismApp(
        navigatorKey: _router.navigatorKey,
        title: 'Awe',
        localizationsDelegates: const [AweUiLocalizations.delegate],
        supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
        debugShowCheckedModeBanner: false,
        themeMode: _appearance.themeMode,
        theme: AweTheme.light(),
        darkTheme: AweTheme.dark(),
        liquidGlass: _router.glassQuality,
        onGenerateRoute: (settings) => HomeRoute<void>(
          settings: settings,
          // 卡片墙是根路由（对齐 iOS RootView：NavigationStack 根为 WallScreen），
          // 主播放页作为路由压在其上；未 boot 前只铺深色底避免闪一下墙。
          builder: (_) => ValueListenableBuilder<bool>(
            valueListenable: _router.booted,
            builder: (_, booted, __) => booted
                ? const KeyboardInsetHold(child: WallScreen())
                : const ColoredBox(color: Color(0xFF0B0C10)),
          ),
        ),
        // 单一根 Navigator，彻底修复系统返回 / 预测性返回直接退出应用的问题！
        builder: (context, child) {
          final scheme = ColorScheme.of(context);
          return ListenableBuilder(
            listenable: _router,
            builder: (context, _) {
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  statusBarIconBrightness:
                      _router.isImmersive ||
                          scheme.brightness == Brightness.dark
                      ? Brightness.light
                      : Brightness.dark,
                ),
                child: Stack(
                  children: [
                    // 隐藏的 DouyinBridge 签名页（离屏 1x1 挂载，不使用 Opacity SaveLayer 避免 Impeller 灰幕/吞触控）
                    _hiddenBridge,
                    if (child != null) child,
                    Positioned(
                      top: MediaQuery.paddingOf(context).top + 10,
                      left: 24,
                      right: 24,
                      child: IgnorePointer(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 360),
                          switchInCurve: AweMotion.springCurve(
                            AweMotion.droplet,
                          ),
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, anim) {
                            return FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                scale: Tween<double>(
                                  begin: 0.88,
                                  end: 1.0,
                                ).animate(anim),
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, -0.35),
                                    end: Offset.zero,
                                  ).animate(anim),
                                  child: child,
                                ),
                              ),
                            );
                          },
                          child: _router.notice == null
                              ? const SizedBox.shrink(
                                  key: ValueKey('notice_empty'),
                                )
                              : Center(
                                  key: ValueKey(_router.notice),
                                  child: AweGlassBanner(
                                    child: Text(
                                      _router.notice!,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        color: scheme.onSurface,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
