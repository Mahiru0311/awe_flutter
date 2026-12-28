// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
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

  @override
  void initState() {
    super.initState();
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

  Future<void> _checkSession() async {
    if (_done || !mounted) return;
    try {
      final result = await _controller.runJavaScriptReturningResult(
        "(document.cookie || '').includes('sessionid') ? '1' : '0'",
      );
      final raw = result.toString().replaceAll('"', '').trim();
      if (raw == '1') {
        _done = true;
        _poll?.cancel();
        HapticFeedback.mediumImpact();
        if (!mounted) return;
        final router = RouterScope.of(context);
        await router.onLoginSuccess();
        if (mounted) Navigator.of(context).maybePop();
      }
    } catch (_) {
      // 页面跳转中忽略瞬时异常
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
  steadyFrost: true,
                        height: 44,
                        padding: EdgeInsets.zero,
                        onTap: () => _controller.loadRequest(Uri.parse(_loginUrl)),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: GlyphIcon(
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
