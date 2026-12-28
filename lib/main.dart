// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'app/router.dart';
import 'screens/messages/messages_screen.dart';
import 'screens/profile/profile_screen.dart';
import 'screens/profile/settings_screen.dart';
import 'screens/search/search_screen.dart';
import 'screens/wall/wall_screen.dart';
import 'screens/watch/watch_screen.dart';
import 'shared/glass_surface.dart';
import 'theme/palette.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const AweApp());
}

/// 对应 FlClash application.dart：直接使用 PrismApp 作为根组件，
/// 自动挂载 LiquidGlassScope、HeroController、ThemeCrossFade 与 BannerHost。
class AweApp extends StatefulWidget {
  const AweApp({super.key});

  @override
  State<AweApp> createState() => _AweAppState();
}

class _AweAppState extends State<AweApp> {
  final AppRouter _router = AppRouter();

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _router,
      builder: (context, _) {
        return RouterScope(
          router: _router,
          child: PrismApp(
            title: 'Awe',
            debugShowCheckedModeBanner: false,
            themeMode: _router.appearance.themeMode,
            theme: AweTheme.light(),
            darkTheme: AweTheme.dark(),
            liquidGlass: _router.glassQuality,
            onGenerateRoute: (settings) => HomeRoute(
              settings: settings,
              builder: (_) => const KeyboardInsetHold(child: _RootView()),
            ),
          ),
        );
      },
    );
  }
}

/// 对应 AweApp.swift 的 RootView：
/// - 全部子页面使用 prism_ui 的 CardPageRoute（iOS 27 实测 300ms 临界阻尼弹簧 + 全屏侧滑返回）
/// - 全局顶部 Toast 使用 LiquidGlassStyle.banner + dropletSpring 缩放弹入
class _RootView extends StatelessWidget {
  const _RootView();

  @override
  Widget build(BuildContext context) {
    final router = RouterScope.of(context);
    final scheme = ColorScheme.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        statusBarIconBrightness: router.isImmersive ||
                scheme.brightness == Brightness.dark
            ? Brightness.light
            : Brightness.dark,
      ),
      child: Stack(
        children: [
          Navigator(
            pages: [
              const _PrismCardPage(
                key: ValueKey('wall'),
                child: WallScreen(),
              ),
              for (final route in router.stack) _buildPage(route),
            ],
            onDidRemovePage: (page) {
              if (router.stack.isNotEmpty) {
                router.pop();
              }
            },
          ),
          // 全局顶部液态玻璃 Toast（dropletSpring 弹入）
          Positioned(
            top: MediaQuery.paddingOf(context).top + 10,
            left: 24,
            right: 24,
            child: IgnorePointer(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 360),
                switchInCurve: AweMotion.springCurve(AweMotion.droplet),
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) {
                  return FadeTransition(
                    opacity: anim,
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.88, end: 1.0).animate(anim),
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
                child: router.notice == null
                    ? const SizedBox.shrink(key: ValueKey('notice_empty'))
                    : Center(
                        key: ValueKey(router.notice),
                        child: AweGlassBanner(
                          child: Text(
                            router.notice!,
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
  }

  Page<void> _buildPage(AppRoute route) {
    switch (route.type) {
      case AppRouteType.feed:
        return const _PrismCardPage(
          key: ValueKey('feed'),
          child: WatchScreen(isMain: true),
        );
      case AppRouteType.watch:
        return _PrismCardPage(
          key: ValueKey('watch_${route.postIndex ?? 0}'),
          child: WatchScreen(initialIndex: route.postIndex ?? 0),
        );
      case AppRouteType.search:
        return const _PrismCardPage(
          key: ValueKey('search'),
          child: SearchScreen(),
        );
      case AppRouteType.messages:
        return const _PrismCardPage(
          key: ValueKey('messages'),
          child: MessagesScreen(),
        );
      case AppRouteType.me:
        return const _PrismCardPage(
          key: ValueKey('me'),
          child: MeScreen(),
        );
      case AppRouteType.author:
        return _PrismCardPage(
          key: ValueKey('author_${route.author?.id ?? 'unknown'}'),
          child: AuthorScreen(author: route.author!),
        );
      case AppRouteType.settings:
        return const _PrismCardPage(
          key: ValueKey('settings'),
          child: SettingsScreen(),
        );
    }
  }
}

/// 将 prism_ui 的 CardPageRoute（含 DragBackRouteMixin 全屏跟手侧滑返回）封装为 Declarative Page
class _PrismCardPage extends Page<void> {
  const _PrismCardPage({super.key, required this.child});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) {
    return CardPageRoute<void>(
      settings: this,
      builder: (_) => child,
    );
  }
}
