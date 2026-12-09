import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/constants.dart';
import '../models/user_session.dart';
import 'api_client.dart';
import 'attendance_service.dart';
import 'crypto_service.dart';
import 'device_service.dart';
import 'location_service.dart';
import 'storage_service.dart';

typedef RequestQrScanCallback = Future<String?> Function({bool specialQr});
typedef WebTitleChangedCallback = void Function(String title);
typedef WebPromptCallback = void Function(String title, String message, String buttonLabel);
typedef RunJavaScriptCallback = Future<void> Function(String javaScript);
typedef CurrentUrlCallback = Future<String?> Function();

/// Handles `window.ReactNativeWebView.postMessage` requests from HiHive
/// `/plugins/WebPlugIn` and `/hi-hive/AppStore` (Hive Store) pages,
/// invoking `nativeCallback(id, value)` in JavaScript.
class WebPluginBridge {
  WebPluginBridge({
    this.controller,
    required this.session,
    required this.onRequestQrScan,
    this.onTitleChanged,
    this.onGoBack,
    this.onBackConfigured,
    this.onPromptPopup,
    this.runJavaScriptOverride,
    this.currentUrlOverride,
  });

  final WebViewController? controller;
  final UserSession session;
  final RequestQrScanCallback onRequestQrScan;
  final WebTitleChangedCallback? onTitleChanged;
  final VoidCallback? onGoBack;
  final ValueChanged<String>? onBackConfigured;
  final WebPromptCallback? onPromptPopup;

  @visibleForTesting
  final RunJavaScriptCallback? runJavaScriptOverride;

  @visibleForTesting
  final CurrentUrlCallback? currentUrlOverride;

  String _lastHashUtc = '';
  String _lastToken = '';
  String _lastTokenDate = '';
  String _encodedWebToken = '';
  String _generalDataPrefix = '';
  Completer<void>? _authCompleter;
  int _messageCount = 0;

  int get messageCount => _messageCount;

  /// Clears cached dynamic tokens and auth completion state before a full portal reload
  /// so refreshed pages always perform a fresh WebPlugIn auth handshake.
  void resetAuthTokens() {
    _lastHashUtc = '';
    _lastToken = '';
    _lastTokenDate = '';
    _encodedWebToken = '';
    _messageCount = 0;
    final pending = _authCompleter;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
    _authCompleter = null;
  }

  /// Waits for an in-flight `WEB_APP_TOKEN` ('103') handshake if one is active.
  /// Returns `true` if a handshake was awaited.
  Future<bool> waitForPendingAuth({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final completer = _authCompleter;
    if (completer == null || completer.isCompleted) return false;
    await completer.future.timeout(timeout, onTimeout: () {});
    return true;
  }

  static const String jsShim = '''
    (function() {
      if (!window.ReactNativeWebView) {
        window.ReactNativeWebView = {
          postMessage: function(msg) {
            if (window.ReactNativeWebViewBridge && window.ReactNativeWebViewBridge.postMessage) {
              window.ReactNativeWebViewBridge.postMessage(typeof msg === 'string' ? msg : JSON.stringify(msg));
            }
          }
        };
      }
    })();
  ''';

  Future<void> syncCookiesToWebView() async {
    final cookieManager = WebViewCookieManager();
    final cookies = await ApiClient.instance.getHiHiveCookies();
    for (final c in cookies) {
      await cookieManager.setCookie(
        WebViewCookie(
          name: c.name,
          value: c.value,
          domain: c.domain ?? 'www.hi-hive.com',
          path: c.path ?? '/',
        ),
      );
    }
  }

  Future<void> _ensureSessionToken({bool forceRefresh = false}) async {
    if (!forceRefresh && _lastToken.isNotEmpty && _lastTokenDate.isNotEmpty) {
      return;
    }
    final device = await DeviceService.instance.getDeviceInfo();
    final pair = CryptoService.retrieveToken(
      deviceId: device.deviceId,
      sessionId: session.sessionId,
      email: session.email,
    );
    _lastToken = pair.token;
    _lastTokenDate = pair.tokenDate;
    _generalDataPrefix = CryptoService.md5LowerHex(_lastToken);
  }

  Future<void> handleJsMessage(String rawMessage) async {
    final trimmed = rawMessage.trim();
    if (trimmed.isEmpty) return;
    _messageCount++;

    String id = '';
    String subType = '';
    String data = '';

    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          id = (decoded['id'] ?? '').toString();
          subType = (decoded['type'] ?? '').toString();
          data = decoded['data']?.toString() ?? '';
        }
      } catch (_) {
        return;
      }
    } else {
      // Plain string call e.g. QRScanning.html postMessage("1")
      id = trimmed;
    }

    if (id.isEmpty) return;
    final device = await DeviceService.instance.getDeviceInfo();

    switch (id) {
      case HiHiveConstants.fieldDisplayName:
        await _sendNativeCallback(id, session.displayName);
      case HiHiveConstants.fieldEmail:
        await _sendNativeCallback(id, session.email);
      case HiHiveConstants.fieldMobileNo:
        await _sendNativeCallback(id, session.fullMobile);
      case HiHiveConstants.fieldDeviceUniqueId:
        await _sendNativeCallback(id, device.deviceId);
      case HiHiveConstants.fieldSessionId:
        await _sendNativeCallback(id, session.sessionId);
      case HiHiveConstants.fieldRootCheck:
        await _sendNativeCallback(id, '0');
      case HiHiveConstants.fieldVersionNumber:
        await _sendNativeCallback(id, HiHiveConstants.appVersion);
      case HiHiveConstants.fieldWebPluginVersion:
        await _sendNativeCallback(id, HiHiveConstants.webPluginVersion);
      case HiHiveConstants.fieldAppName:
        await _sendNativeCallback(id, HiHiveConstants.appName);
      case HiHiveConstants.fieldLocaleLanguage:
        await _sendNativeCallback(id, HiHiveConstants.defaultLang);
      case HiHiveConstants.fieldCommunityId:
        await _sendNativeCallback(id, '${session.communityId}');
      case HiHiveConstants.fieldCommunityTitle:
        await _sendNativeCallback(id, session.communityTitle);
      case HiHiveConstants.fieldCommunityThemeColor:
        await _sendNativeCallback(id, session.themeColor);
      case HiHiveConstants.fieldOnlineStatus:
        final conn = await Connectivity().checkConnectivity();
        final online = conn.any((r) => r != ConnectivityResult.none);
        await _sendNativeCallback(id, online ? '1' : '0');
      case HiHiveConstants.fieldLocation:
        final coords = await _getWebViewLocationPipe();
        await _sendNativeCallback(id, coords);
      case HiHiveConstants.fieldScanQr:
        final scanned = await onRequestQrScan(specialQr: false);
        if (scanned != null && scanned.isNotEmpty) {
          await _sendNativeCallback(id, scanned);
        }
      case HiHiveConstants.fieldScanSpecialQr:
        final scanned = await onRequestQrScan(specialQr: true);
        if (scanned != null && scanned.isNotEmpty) {
          await _sendNativeCallback(id, scanned);
        }
      case HiHiveConstants.fieldEncrypt:
        final key = session.getConfigValue(subType) ?? '';
        if (key.isNotEmpty) {
          final enc = await CryptoService.aesEncrypt(data, key);
          await _sendNativeCallback(id, enc);
        } else {
          await _sendNativeCallback(id, '');
        }
      case HiHiveConstants.fieldDecrypt:
        final key = session.getConfigValue(subType) ?? '';
        if (key.isNotEmpty) {
          try {
            final dec = await CryptoService.aesDecrypt(data, key);
            await _sendNativeCallback(id, dec);
          } catch (_) {
            await _sendNativeCallback(id, '');
          }
        } else {
          await _sendNativeCallback(id, '');
        }
      case HiHiveConstants.fieldStoreAttendance:
        final wpType = int.tryParse(subType) ?? 0;
        await StorageService.instance.upsertWebPluginOffline(
          userEmail: session.email,
          webPluginType: wpType,
          data: data,
        );
        await AttendanceService.instance.refreshPendingCount();
      case HiHiveConstants.fieldClearAttendance:
        final wpType = int.tryParse(subType) ?? 0;
        await StorageService.instance.clearWebPluginOffline(
          userEmail: session.email,
          webPluginType: wpType,
        );
        await AttendanceService.instance.refreshPendingCount();
      case HiHiveConstants.fieldPromptPopup:
        final parts = data.split('|');
        if (parts.length > 2) {
          onPromptPopup?.call(parts[0], parts[1], parts[2]);
        } else {
          onPromptPopup?.call('Info', data, 'OK');
        }
      case HiHiveConstants.fieldWebTitle:
        onTitleChanged?.call(data);
      case HiHiveConstants.fieldWebGoBack:
        // FIELDTYPE_WEB_GOBACK ('25') configures the portal back button / JS handler
        // (e.g. QRAttendanceReport.html?FromHiveStore sends {"id":"25","data":"goBack"}
        // on page init); it must NOT trigger an immediate goBack navigation.
        onBackConfigured?.call(data);
      case HiHiveConstants.fieldCloseWebviewScreen:
      case HiHiveConstants.fieldCloseTransparentWebview:
      case HiHiveConstants.fieldNavigateToHomeTab:
      case HiHiveConstants.fieldAndroidBack:
        onGoBack?.call();

      // AsyncStorage general key-value store (Type 30/31/32)
      case HiHiveConstants.fieldSetGeneralData:
        await _ensureSessionToken();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('wp_gen_${_generalDataPrefix}_$subType', data);
      case HiHiveConstants.fieldGetGeneralData:
        await _ensureSessionToken();
        final prefs = await SharedPreferences.getInstance();
        final stored = prefs.getString('wp_gen_${_generalDataPrefix}_$subType') ?? '';
        final payloadJson = jsonEncode(<String, String>{
          'key': subType,
          'value': stored,
        });
        await _sendNativeCallback(id, payloadJson, unquotedValue: true);
      case HiHiveConstants.fieldResetGeneralData:
        await _ensureSessionToken();
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('wp_gen_${_generalDataPrefix}_$subType');

      // Permissions (corrected indices from WebAppInterface SLP)
      case HiHiveConstants.fieldCheckCameraPermission:
        final granted = await Permission.camera.isGranted;
        await _sendNativeCallback(id, granted ? '1' : '0');
      case HiHiveConstants.fieldRequestCameraPermission:
        final status = await Permission.camera.request();
        await _sendNativeCallback(id, status.isGranted ? '1' : '0');
      case HiHiveConstants.fieldCheckLocationPermission:
        await LocationService.instance.ensureLoaded();
        if (LocationService.instance.isFixedMode) {
          await _sendNativeCallback(id, '1');
        } else {
          final granted = await Permission.locationWhenInUse.isGranted;
          await _sendNativeCallback(id, granted ? '1' : '0');
        }
      case HiHiveConstants.fieldRequestLocationPermission:
        await LocationService.instance.ensureLoaded();
        if (LocationService.instance.isFixedMode) {
          await _sendNativeCallback(id, '1');
        } else {
          final status = await Permission.locationWhenInUse.request();
          await _sendNativeCallback(id, status.isGranted ? '1' : '0');
        }
      case HiHiveConstants.fieldCheckWriteStoragePermission:
      case HiHiveConstants.fieldCheckReadStoragePermission:
        final granted = await Permission.photos.isGranted ||
            await Permission.storage.isGranted;
        await _sendNativeCallback(id, granted ? '1' : '0');
      case HiHiveConstants.fieldRequestWriteStoragePermission:
      case HiHiveConstants.fieldRequestReadStoragePermission:
        var status = await Permission.photos.request();
        if (!status.isGranted) {
          status = await Permission.storage.request();
        }
        await _sendNativeCallback(id, status.isGranted ? '1' : '0');
      case HiHiveConstants.fieldCheckMicrophonePermission:
        final granted = await Permission.microphone.isGranted;
        await _sendNativeCallback(id, granted ? '1' : '0');
      case HiHiveConstants.fieldRequestMicrophonePermission:
        final status = await Permission.microphone.request();
        await _sendNativeCallback(id, status.isGranted ? '1' : '0');

      // Profile info & counts
      case HiHiveConstants.fieldGetAvatarFilename:
        await _sendNativeCallback(
          id,
          (session.rawUserJson['avatar'] ?? '').toString(),
        );
      case HiHiveConstants.fieldGetReferralCode:
        await _sendNativeCallback(
          id,
          (session.rawUserJson['referralCode'] ?? '').toString(),
        );
      case HiHiveConstants.fieldGetPostCount:
        await _sendNativeCallback(
          id,
          (session.rawUserJson['ownPostCount'] ?? 0).toString(),
        );
      case HiHiveConstants.fieldGetCommunityCount:
        await _sendNativeCallback(
          id,
          (session.rawUserJson['communityCount'] ?? 0).toString(),
        );
      case HiHiveConstants.fieldGetUserInfo:
        await _sendNativeCallback(id, jsonEncode(session.rawUserJson));

      // Crypto / Token / WebPlugIn Auth Handshake
      case HiHiveConstants.fieldRequestHmacSha256:
        final res = CryptoService.computeWebViewHash(
          deviceId: device.deviceId,
          email: session.email,
        );
        _lastHashUtc = res.utcDate;
        await _sendNativeCallback(id, res.hashValue);
      case HiHiveConstants.fieldGetHashUtcDate:
        if (_lastHashUtc.isEmpty) {
          final res = CryptoService.computeWebViewHash(
            deviceId: device.deviceId,
            email: session.email,
          );
          _lastHashUtc = res.utcDate;
        }
        await _sendNativeCallback(id, _lastHashUtc);
      case HiHiveConstants.fieldGetToken:
        final pair = CryptoService.retrieveToken(
          deviceId: device.deviceId,
          sessionId: session.sessionId,
          email: session.email,
        );
        _lastToken = pair.token;
        _lastTokenDate = pair.tokenDate;
        _generalDataPrefix = CryptoService.md5LowerHex(_lastToken);
        await _sendNativeCallback(id, _lastToken);
      case HiHiveConstants.fieldWebAppToken:
        await _handleWebAppTokenHandshake(secretParam: data);
      case HiHiveConstants.fieldWebToken:
        if (_encodedWebToken.isEmpty) {
          await _ensureSessionToken();
          final currentUrl = await _getCurrentUrl() ?? '';
          final webAppData = await CryptoService.generateWebviewAppToken(
            param1: subType.isNotEmpty ? subType : _lastToken,
            param2: Uri.encodeComponent(currentUrl),
            token: _lastToken,
            tokenDate: _lastTokenDate,
          );
          _encodedWebToken = Uri.encodeComponent(webAppData);
        }
        await _sendNativeCallback(id, _encodedWebToken);
      default:
        break;
    }
  }

  Future<String?> _getCurrentUrl() async {
    if (currentUrlOverride != null) {
      return currentUrlOverride!();
    }
    return controller?.currentUrl();
  }

  /// Mirrors HiHive `qt` (`WEB_APP_TOKEN` '103') flow:
  /// generates `webAppData`, caches `_encodedWebToken` for `'110'`,
  /// performs `/plugins/WebPlugIn?uid=...&type=auth&data=...` handshake,
  /// and notifies JS with `'1'` (authenticated) or `'0'` (failed).
  Future<void> _handleWebAppTokenHandshake({required String secretParam}) async {
    final prev = _authCompleter;
    if (prev != null && !prev.isCompleted) {
      prev.complete();
    }
    final completer = Completer<void>();
    _authCompleter = completer;

    try {
      await _ensureSessionToken(forceRefresh: true);
      final keySeed = secretParam.isNotEmpty ? secretParam : _lastToken;
      final currentUrl = await _getCurrentUrl() ?? '';
      final encodedCurrentUrl = Uri.encodeComponent(currentUrl);
      final webAppData = await CryptoService.generateWebviewAppToken(
        param1: keySeed,
        param2: encodedCurrentUrl,
        token: _lastToken,
        tokenDate: _lastTokenDate,
      );
      _encodedWebToken = Uri.encodeComponent(webAppData);

      final authUrl =
          '${HiHiveConstants.webPlugInBaseUrl}?uid=${Uri.encodeQueryComponent(session.email)}&type=auth&data=$_encodedWebToken';

      try {
        final resp = await ApiClient.instance.getWebPlugin(authUrl);
        if (resp.statusCode == 200 && (resp.data ?? '').trim().isNotEmpty) {
          final bodyStr = resp.data!.trim();
          var dataCipher = bodyStr;
          if (bodyStr.startsWith('{')) {
            final parsed = jsonDecode(bodyStr);
            if (parsed is Map) {
              dataCipher = (parsed['data'] ?? '').toString();
            }
          }
          if (dataCipher.isNotEmpty) {
            final aesKey = CryptoService.md5LowerHex(keySeed).substring(0, 16);
            final decrypted = await CryptoService.aesDecrypt(dataCipher, aesKey);
            final parts = decrypted.split(HiHiveConstants.scanHiveParamSeparator);
            if (parts.length > 1) {
              await syncCookiesToWebView();
              await _sendNativeCallback(HiHiveConstants.fieldWebAppToken, '1',
                  unquotedValue: true);
              return;
            }
          }
        }
      } catch (_) {
        // Fall through to failure callback below
      }
      await _sendNativeCallback(HiHiveConstants.fieldWebAppToken, '0',
          unquotedValue: true);
    } finally {
      if (!completer.isCompleted) {
        completer.complete();
      }
      if (identical(_authCompleter, completer)) {
        _authCompleter = null;
      }
    }
  }

  /// HiHive WebView FIELDTYPE '11' joins coordinates with pipe `|` (`"$lat|$lng"`).
  /// Uses the selected fixed Block preset when active; otherwise reads real device GPS.
  Future<String> _getWebViewLocationPipe() async {
    try {
      await LocationService.instance.ensureLoaded();
      final preset = LocationService.instance.selectedPreset;
      if (preset != null) {
        return preset.webViewLocationPipe;
      }

      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return '0|0';
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        return '0|0';
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
      return '${pos.latitude}|${pos.longitude}';
    } catch (_) {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) return '${last.latitude}|${last.longitude}';
      return '0|0';
    }
  }

  Future<void> _sendNativeCallback(
    String id,
    String value, {
    bool unquotedValue = false,
  }) async {
    final argExpr = unquotedValue ? value : jsonEncode(value);
    final js =
        'if (typeof nativeCallback === "function") { nativeCallback(${jsonEncode(id)}, $argExpr); }';
    if (runJavaScriptOverride != null) {
      await runJavaScriptOverride!(js);
      return;
    }
    await controller?.runJavaScript(js);
  }
}
