// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'app/router.dart';
import 'app/ui_localizations.dart';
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
            navigatorKey: _router.navigatorKey,
            title: 'Awe',
            localizationsDelegates: const [AweUiLocalizations.delegate],
            supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
            debugShowCheckedModeBanner: false,
            themeMode: _router.appearance.themeMode,
            theme: AweTheme.light(),
            darkTheme: AweTheme.dark(),
            liquidGlass: _router.glassQuality,
            onGenerateRoute: (settings) => HomeRoute<void>(
              settings: settings,
              builder: (_) => const KeyboardInsetHold(child: WatchScreen(isMain: true)),
            ),
            // 单一根 Navigator，彻底修复系统返回 / 预测性返回直接退出应用的问题！
            builder: (context, child) {
              final scheme = ColorScheme.of(context);
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  statusBarIconBrightness: _router.isImmersive ||
                          scheme.brightness == Brightness.dark
                      ? Brightness.light
                      : Brightness.dark,
                ),
                child: Stack(
                  children: [
                    // 隐藏的 DouyinBridge 签名页（离屏 1x1 挂载，不使用 Opacity SaveLayer 避免 Impeller 灰幕/吞触控）
                    Positioned(
                      left: -200,
                      top: -200,
                      width: 1,
                      height: 1,
                      child: IgnorePointer(
                        child: ExcludeSemantics(
                          child: WebViewWidget(controller: _router.bridge.controller),
                        ),
                      ),
                    ),
                    if (child != null) child,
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
                                scale: Tween<double>(begin: 0.88, end: 1.0)
                                    .animate(anim),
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
                              ? const SizedBox.shrink(key: ValueKey('notice_empty'))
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
          ),
        );
      },
    );
  }
}
