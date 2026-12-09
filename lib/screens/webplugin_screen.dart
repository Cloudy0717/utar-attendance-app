import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/constants.dart';
import '../models/user_session.dart';
import '../services/auth_service.dart';
import '../services/webplugin_bridge.dart';
import 'scanner_tab.dart';

/// Embeddable portal widget used both for the Hive Store portal (Attendance & Leave)
/// bottom navigation tab and for pushed WebPlugIn/confirmation pages.
class WebPlugInPortalView extends StatefulWidget {
  const WebPlugInPortalView({
    super.key,
    required this.session,
    this.initialUrl,
    this.autoOpenQrRecord = false,
    this.headerTitle,
    this.onTitleChanged,
    this.onRequestExit,
    this.disableWebViewForTest = false,
  });

  final UserSession session;
  final String? initialUrl;
  final bool autoOpenQrRecord;
  final String? headerTitle;
  final ValueChanged<String>? onTitleChanged;
  final VoidCallback? onRequestExit;

  @visibleForTesting
  final bool disableWebViewForTest;

  @override
  State<WebPlugInPortalView> createState() => _WebPlugInPortalViewState();
}

class _WebPlugInPortalViewState extends State<WebPlugInPortalView> {
  static const MethodChannel _nativeChannel =
      MethodChannel('com.utar.attendance/native');

  /// Fallback guard run at `onPageFinished` if Android WebView restored a cached
  /// Hive Store page before `initMe()` or `showService()` completed.
  static const String _selfHealInitJs = '''
    (function() {
      if (typeof g_strCommunityID !== "undefined" && typeof initMe === "function") {
        if (!g_strCommunityID || !g_strEmail || !g_strSessionID) {
          initMe();
        } else if (typeof showService === "function") {
          showService();
        }
      }
    })();
  ''';

  WebViewController? _controller;
  late WebPluginBridge _bridge;

  int _progress = 0;
  bool _loadingUrl = true;
  bool _canGoBack = false;
  String? _jsBackHandler;
  bool _autoClickedQrRecord = false;
  bool _isRefreshing = false;
  int _autoOpenGen = 0;
  int? _activeLoopGen;
  String? _resolvedHomeUrl;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    if (widget.disableWebViewForTest) {
      _loadingUrl = false;
      _progress = 100;
      return;
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    _initPortal();
  }

  Future<String> _resolveTargetUrl() async {
    if (widget.initialUrl != null && widget.initialUrl!.trim().isNotEmpty) {
      return widget.initialUrl!.trim();
    }

    var currentSession =
        AuthService.instance.currentSession ?? widget.session;
    var hiveStoreUrl = currentSession.getConfigValue('HiveStoreURL')?.trim() ?? '';

    if (hiveStoreUrl.isEmpty) {
      try {
        currentSession = await AuthService.instance.fetchAndPersistUserProfile(
          sessionId: currentSession.sessionId,
          fallbackEmail: currentSession.email,
        );
        hiveStoreUrl = currentSession.getConfigValue('HiveStoreURL')?.trim() ?? '';
      } catch (_) {
        // Ignore network error here; fallback below or show retry
      }
    }

    if (hiveStoreUrl.isNotEmpty) {
      return hiveStoreUrl;
    }
    return HiHiveConstants.hiveStoreFallbackUrl;
  }

  Future<void> _initPortal() async {
    setState(() {
      _loadingUrl = true;
      _errorMsg = null;
      _autoClickedQrRecord = false;
    });

    final controller = _controller;
    if (controller == null) return;

    try {
      final activeSession =
          AuthService.instance.currentSession ?? widget.session;
      _bridge = WebPluginBridge(
        controller: controller,
        session: activeSession,
        onTitleChanged: widget.onTitleChanged,
        onGoBack: () async {
          if (await controller.canGoBack()) {
            await controller.goBack();
          } else {
            widget.onRequestExit?.call();
          }
        },
        onBackConfigured: (handlerName) async {
          _jsBackHandler =
              handlerName.trim().isNotEmpty ? handlerName.trim() : null;
          final back = await controller.canGoBack();
          if (mounted) {
            setState(() => _canGoBack = back || _jsBackHandler != null);
          }
        },
        onPromptPopup: (title, desc, btn) {
          if (!mounted) return;
          showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(title),
              content: Text(desc),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(btn.isNotEmpty ? btn : 'OK'),
                ),
              ],
            ),
          );
        },
        onRequestQrScan: ({bool specialQr = false}) async {
          if (!mounted) return null;
          return Navigator.of(context).push<String>(
            MaterialPageRoute(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Scan UTAR Attendance QR')),
                body: const ScannerTab(returnRawQrOnly: true),
              ),
            ),
          );
        },
      );

      await _bridge.syncCookiesToWebView();
      // Register `ReactNativeWebView` natively so `<script>` tags running during
      // `<head>` parse (e.g. hi-hive-old.js `window.onload = initMe();`) never
      // observe an undefined `window.ReactNativeWebView` on initial load or back navigation.
      await controller.addJavaScriptChannel(
        'ReactNativeWebView',
        onMessageReceived: (JavaScriptMessage message) {
          _bridge.handleJsMessage(message.message);
        },
      );
      await controller.addJavaScriptChannel(
        'ReactNativeWebViewBridge',
        onMessageReceived: (JavaScriptMessage message) {
          _bridge.handleJsMessage(message.message);
        },
      );
      await controller.setOnJavaScriptAlertDialog((request) async {
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            content: Text(request.message),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      });
      await controller.setOnJavaScriptConfirmDialog((request) async {
        if (!mounted) return false;
        final res = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            content: Text(request.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Confirm'),
              ),
            ],
          ),
        );
        return res ?? false;
      });
      await controller.setOnJavaScriptTextInputDialog((request) async {
        if (!mounted) return '';
        final textCtrl = TextEditingController(text: request.defaultText ?? '');
        final res = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(request.message),
                const SizedBox(height: 12),
                TextField(controller: textCtrl, autofocus: true),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(''),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(textCtrl.text),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        textCtrl.dispose();
        return res ?? '';
      });
      final platformController = controller.platform;
      if (platformController is AndroidWebViewController) {
        await platformController.setOnShowFileSelector((params) async {
          try {
            final picked = await _nativeChannel.invokeListMethod<String>(
              'pickWebFiles',
              <String, dynamic>{
                'acceptTypes': params.acceptTypes,
                'allowMultiple': params.mode == FileSelectorMode.openMultiple,
              },
            );
            return picked ?? const <String>[];
          } catch (_) {
            return const <String>[];
          }
        });
      }
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
            if (p >= 5 && p <= 95) {
              controller.runJavaScript(WebPluginBridge.jsShim);
            }
          },
          onPageStarted: (_) async {
            _jsBackHandler = null;
            await controller.runJavaScript(WebPluginBridge.jsShim);
          },
          onPageFinished: (_) async {
            await controller.runJavaScript(WebPluginBridge.jsShim);
            await controller.runJavaScript(_selfHealInitJs);
            final back = await controller.canGoBack();
            if (mounted) {
              setState(() => _canGoBack = back || _jsBackHandler != null);
            }
            if (widget.autoOpenQrRecord && !_autoClickedQrRecord) {
              _scheduleAutoOpenQrRecord(_autoOpenGen);
            }
          },
          onWebResourceError: (err) {
            if (err.isForMainFrame == true && mounted) {
              setState(() => _errorMsg = err.description);
            }
          },
        ),
      );

      final url = await _resolveTargetUrl();
      _resolvedHomeUrl = url;
      if (!mounted) return;
      _autoOpenGen++;
      setState(() => _loadingUrl = false);
      await controller.loadRequest(Uri.parse(url));
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingUrl = false;
          _errorMsg = e.toString();
        });
      }
    }
  }

  /// Reloads the portal cleanly on Refresh without racing cached scripts or stale auth tokens.
  Future<void> _refreshPortal() async {
    final controller = _controller;
    if (controller == null || _isRefreshing || _loadingUrl) return;
    setState(() {
      _isRefreshing = true;
      _errorMsg = null;
      _autoClickedQrRecord = false;
      _activeLoopGen = null;
    });
    _autoOpenGen++;

    try {
      _bridge.resetAuthTokens();
      await controller.clearCache();
      await _bridge.syncCookiesToWebView();
      if (_resolvedHomeUrl != null && widget.autoOpenQrRecord) {
        await controller.loadRequest(Uri.parse(_resolvedHomeUrl!));
      } else {
        await controller.reload();
      }
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  /// Waits for Hive Store auth handshake & tile rendering before clicking
  /// "QR Class Attendance Record" (Image 2 -> Image 3) so we never click
  /// while the menu only shows `Feedback` or before cookies/tokens are ready.
  Future<void> _scheduleAutoOpenQrRecord(int gen) async {
    if (_activeLoopGen == gen) return;
    _activeLoopGen = gen;

    const tryClickJs = '''
      (function() {
        var bodyTxt = (document.body && (document.body.innerText || document.body.textContent)) || '';
        if (bodyTxt.indexOf('Total Class Hours') !== -1 || bodyTxt.indexOf('Student ID:') !== -1) {
          return 'ALREADY_OPEN';
        }
        var nodes = document.querySelectorAll('a, button, div, span, li, p, h1, h2, h3, h4');
        for (var i = 0; i < nodes.length; i++) {
          var txt = (nodes[i].innerText || nodes[i].textContent || '').trim();
          if (txt === 'QR Class Attendance Record' ||
              (txt.indexOf('QR Class') !== -1 && txt.indexOf('Attendance Record') !== -1 && txt.length < 90)) {
            var clickable = nodes[i].closest('a, button, [onclick], [role="button"]') || nodes[i];
            var rect = clickable.getBoundingClientRect();
            if (rect.width > 0 && rect.height > 0) {
              clickable.click();
              return 'CLICKED';
            }
          }
        }
        return 'NOT_FOUND';
      })();
    ''';

    // Let initial page JS fire its `103` auth request before polling for tiles
    await Future<void>.delayed(const Duration(milliseconds: 450));

    try {
      for (var attempt = 0; attempt < 24; attempt++) {
        if (!mounted || gen != _autoOpenGen || _autoClickedQrRecord) return;
        final waitedAuth = await _bridge.waitForPendingAuth(
          timeout: const Duration(seconds: 5),
        );
        if (!mounted || gen != _autoOpenGen || _autoClickedQrRecord) return;
        if (waitedAuth) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        if (!mounted || gen != _autoOpenGen || _autoClickedQrRecord) return;

        final controller = _controller;
        if (controller == null) return;

        try {
          final res = await controller.runJavaScriptReturningResult(tryClickJs);
          final str = res.toString().replaceAll('"', '');
          if (str == 'CLICKED' || str == 'ALREADY_OPEN') {
            _autoClickedQrRecord = true;
            return;
          }
        } catch (_) {
          // Ignore while DOM settles
        }
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
    } finally {
      if (_activeLoopGen == gen) {
        _activeLoopGen = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(
            children: [
              IconButton(
                onPressed: _canGoBack && _controller != null
                    ? () async {
                        final ctrl = _controller!;
                        if (await ctrl.canGoBack()) {
                          await ctrl.goBack();
                          final stillBack = await ctrl.canGoBack();
                          if (mounted) {
                            setState(() => _canGoBack = stillBack);
                          }
                        } else if (_jsBackHandler != null &&
                            RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$')
                                .hasMatch(_jsBackHandler!)) {
                          await ctrl.runJavaScript(
                            'if (typeof $_jsBackHandler === "function") { $_jsBackHandler(); }',
                          );
                        }
                      }
                    : null,
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
                tooltip: 'Back',
              ),
              if (_resolvedHomeUrl != null && _controller != null)
                IconButton(
                  onPressed: () {
                    _autoOpenGen++;
                    _activeLoopGen = null;
                    _autoClickedQrRecord = true;
                    _controller!.loadRequest(Uri.parse(_resolvedHomeUrl!));
                  },
                  icon: const Icon(Icons.storefront_outlined, size: 20),
                  tooltip: 'Hive Store Menu',
                ),
              Expanded(
                child: Text(
                  widget.headerTitle ??
                      (widget.autoOpenQrRecord
                          ? 'UTAR Official Attendance Record (Hive Store)'
                          : 'WebPlugIn Portal'),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _isRefreshing ? null : _refreshPortal,
                icon: _isRefreshing
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('刷新'),
              ),
            ],
          ),
        ),
        if (_loadingUrl || _progress < 100)
          LinearProgressIndicator(
            value: _loadingUrl ? null : _progress / 100,
            minHeight: 2.5,
          ),
        if (_errorMsg != null)
          MaterialBanner(
            backgroundColor: scheme.errorContainer,
            content: Text(
              '页面加载失败：$_errorMsg',
              style: TextStyle(fontSize: 12.5, color: scheme.onErrorContainer),
            ),
            actions: [
              TextButton(
                onPressed: _initPortal,
                child: const Text('重试'),
              ),
            ],
          ),
        Expanded(
          child: widget.disableWebViewForTest || _controller == null
              ? const Center(child: Text('Hive Store Portal Preview'))
              : (_loadingUrl
                  ? const Center(child: CircularProgressIndicator())
                  : WebViewWidget(controller: _controller!)),
        ),
      ],
    );
  }
}

class WebPlugInScreen extends StatefulWidget {
  const WebPlugInScreen({
    super.key,
    required this.session,
    this.initialUrl,
    this.title = 'UTAR WebPlugIn Portal',
    this.autoOpenQrRecord = false,
  });

  final UserSession session;
  final String? initialUrl;
  final String title;
  final bool autoOpenQrRecord;

  @override
  State<WebPlugInScreen> createState() => _WebPlugInScreenState();
}

class _WebPlugInScreenState extends State<WebPlugInScreen> {
  late String _title = widget.title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: WebPlugInPortalView(
        session: widget.session,
        initialUrl: widget.initialUrl ?? HiHiveConstants.webPlugInBaseUrl,
        autoOpenQrRecord: widget.autoOpenQrRecord,
        onTitleChanged: (t) {
          if (mounted && t.trim().isNotEmpty) {
            setState(() => _title = t.trim());
          }
        },
        onRequestExit: () {
          if (mounted) Navigator.of(context).maybePop();
        },
      ),
    );
  }
}
