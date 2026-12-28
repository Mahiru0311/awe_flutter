// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'app/router.dart';
import 'screens/live/live_room_screen.dart';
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
      case AppRouteType.live:
        return const _PrismCardPage(
          key: ValueKey('live'),
          child: LiveRoomScreen(),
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
