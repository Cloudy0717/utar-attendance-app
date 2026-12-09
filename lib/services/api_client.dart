import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:path_provider/path_provider.dart';

import '../core/constants.dart';
import 'device_service.dart';

/// Shared HTTP client mirroring HiHive's axios configuration (`withCredentials: true`,
/// default metadata fields, and persistent cookies for session & `/plugins/WebPlugIn`).
class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  Dio? _dio;
  PersistCookieJar? _cookieJar;

  Future<void> init() async {
    if (_dio != null) return;

    Directory cookieDir;
    try {
      final appDocDir = await getApplicationDocumentsDirectory();
      cookieDir = Directory('${appDocDir.path}/hihive_cookies');
    } catch (_) {
      cookieDir = Directory.systemTemp.createTempSync('hihive_cookies_');
    }
    if (!cookieDir.existsSync()) {
      cookieDir.createSync(recursive: true);
    }

    _cookieJar = PersistCookieJar(storage: FileStorage(cookieDir.path));

    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: HiHiveConstants.httpTimeoutMs),
        receiveTimeout: const Duration(milliseconds: HiHiveConstants.httpTimeoutMs),
        sendTimeout: const Duration(milliseconds: HiHiveConstants.httpTimeoutMs),
        headers: const <String, dynamic>{
          'Accept': 'application/json, text/plain, */*',
        },
        validateStatus: (status) => status != null && status < 500,
      ),
    )..interceptors.add(CookieManager(_cookieJar!));
  }

  Future<Dio> get dio async {
    await init();
    return _dio!;
  }

  Future<PersistCookieJar> get cookieJar async {
    await init();
    return _cookieJar!;
  }

  Future<void> clearCookies() async {
    final jar = await cookieJar;
    await jar.deleteAll();
  }

  /// Mirrors `addDefaultHTTPParameter()` from HiHive bundle:
  /// always attaches `lang`, `deviceId`, `osVersion`, `deviceModel`,
  /// `appVersion`, `appName`, `deviceType`, and optionally `sessionId` + `hash`.
  Future<Map<String, dynamic>> withDefaultParameters(
    Map<String, dynamic> params, {
    String? sessionId,
  }) async {
    final device = await DeviceService.instance.getDeviceInfo();
    final merged = <String, dynamic>{...params};

    if (sessionId != null && sessionId.isNotEmpty) {
      merged['sessionId'] = sessionId;
      merged['hash'] = '$sessionId${device.deviceId}';
    }

    merged['lang'] = HiHiveConstants.defaultLang;
    merged['deviceId'] = device.deviceId;
    merged['osVersion'] = device.osVersion;
    merged['deviceModel'] = device.deviceModel;
    merged['appVersion'] = HiHiveConstants.appVersion;
    merged['appName'] = HiHiveConstants.appName;
    merged['deviceType'] = HiHiveConstants.deviceType;
    return merged;
  }

  Future<Response<dynamic>> postPreLogin(
    String path,
    Map<String, dynamic> body,
  ) async {
    final client = await dio;
    final payload = await withDefaultParameters(body);
    return client.post<dynamic>(
      '${HiHiveConstants.preLoginBaseUrl}/$path',
      data: payload,
      options: Options(contentType: Headers.jsonContentType),
    );
  }

  Future<Response<dynamic>> postPostLogin(
    String path,
    Map<String, dynamic> body, {
    required String sessionId,
  }) async {
    final client = await dio;
    final payload = await withDefaultParameters(body, sessionId: sessionId);
    return client.post<dynamic>(
      '${HiHiveConstants.postLoginBaseUrl}/$path',
      data: payload,
      options: Options(contentType: Headers.jsonContentType),
    );
  }

  /// Calls `https://www.hi-hive.com/QR?type=...&uid=...&token=...&data=...`
  /// with exact `Content-Type: text/plain`, `Content-Length: 0`, `responseType: plain`.
  Future<Response<String>> getScanHiveQr(String fullUrl) async {
    final client = await dio;
    return client.get<String>(
      fullUrl,
      options: Options(
        responseType: ResponseType.plain,
        headers: const <String, dynamic>{
          'Content-Type': 'text/plain',
          'Content-Length': '0',
        },
        receiveTimeout: const Duration(milliseconds: HiHiveConstants.httpTimeoutMs),
        sendTimeout: const Duration(milliseconds: HiHiveConstants.httpTimeoutMs),
      ),
    );
  }

  /// Calls `https://www.hi-hive.com/plugins/WebPlugIn?type=...&data=...`
  /// used both for offline record replay and WebPlugIn requests.
  Future<Response<String>> getWebPlugin(String fullUrl) async {
    final client = await dio;
    return client.get<String>(
      fullUrl,
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: const Duration(milliseconds: HiHiveConstants.httpTimeoutMs),
      ),
    );
  }

  /// Exports cookies stored for hi-hive.com to pass into `WebViewCookieManager`.
  Future<List<Cookie>> getHiHiveCookies() async {
    final jar = await cookieJar;
    final seen = <String>{};
    final result = <Cookie>[];
    for (final uri in [
      Uri.parse('https://www.hi-hive.com/'),
      Uri.parse('https://www.hi-hive.com/plugins/WebPlugIn'),
      Uri.parse('https://www.hi-hive.com/plugins/MobileLeaveApplication'),
      Uri.parse('https://www.hi-hive.com/hi-hive/AppStore/'),
    ]) {
      for (final c in await jar.loadForRequest(uri)) {
        final key = '${c.name}|${c.domain ?? ''}|${c.path ?? ''}';
        if (seen.add(key)) {
          result.add(c);
        }
      }
    }
    return result;
  }
}
