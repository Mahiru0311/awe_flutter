// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../app/router.dart';
import '../../core/app_feed.dart';
import '../../shared/awe_glyphs.dart';
import '../../shared/glass_surface.dart';
import '../../theme/palette.dart';

/// 1:1 复刻 Awe/Profile/LoginScreen.swift + DYLoginPage.swift：
/// - 直连抖音官方登录页（手机号验证码、扫码登录、人机滑块验证均走官方流程）；
/// - 与隐藏的 DouyinBridge 共享 Android CookieManager 登录态；
/// - 轮询检测到新的 sessionid 写入后，自动通知 Router 刷新签名页并拉取真实推荐流。
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const String _loginUrl =
      'https://www.douyin.com/login_page?service=https%3A%2F%2Fwww.douyin.com';

  late final WebViewController _controller;
  Timer? _poll;
  bool _loading = true;
  bool _done = false;
  bool _confirming = false;
  bool _baselineReady = false;
  String? _baseline;

  @override
  void initState() {
    super.initState();
    // 对齐 DYLoginPage.swift:41-66：记录打开登录页时已有的 sessionid，
    // 过期的旧 cookie 不会自己消失，只认「换了一个新的 sessionid」才算这次登录成功
    WidgetsBinding.instance.addPostFrameCallback((_) => _captureBaseline());
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(AppFeed.userAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
            _checkSession();
          },
        ),
      )
      ..loadRequest(Uri.parse(_loginUrl));

    _poll = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkSession(),
    );
  }

  Future<void> _captureBaseline() async {
    if (!mounted) return;
    final bridge = RouterScope.of(context).bridge;
    _baseline = await bridge.sessionId();
    _baselineReady = true;
  }

  Future<void> _checkSession() async {
    if (_done || !mounted || !_baselineReady || _confirming) return;
    _confirming = true;
    try {
      final router = RouterScope.of(context);
      final current = await router.bridge.sessionId();
      // Cookie jar 里只有出现与打开时不同的新 sessionid 才算登录成功
      if (current == null || current == _baseline) return;
      if (!mounted || _done) return;
      _done = true;
      _poll?.cancel();
      HapticFeedback.mediumImpact();
      await router.onLoginSuccess();
      if (mounted) Navigator.of(context).maybePop();
    } catch (_) {
      // 页面跳转中忽略瞬时异常
    } finally {
      _confirming = false;
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    return Surface(
      color: AweColors.page(context),
      child: AweGlassHost(
        child: Stack(
          children: [
            Positioned.fill(
              top: topPad + 60,
              child: WebViewWidget(controller: _controller),
            ),
            if (_loading)
              Positioned(
                top: topPad + 60,
                left: 0,
                right: 0,
                child: Container(
                  height: 2,
                  color: AweColors.brand.withValues(alpha: 0.8),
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
                    const SizedBox(width: 10),
                    Expanded(
                      child: BarItemPresence.title(
                        child: Text(
                          '登录抖音',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    BarItemPresence(
                      child: AweGlassPill(
                        height: 44,
                        padding: EdgeInsets.zero,
                        onTap: () => _controller.loadRequest(Uri.parse(_loginUrl)),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: Icon(
                              AweGlyphs.refresh,
                              size: 18,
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
