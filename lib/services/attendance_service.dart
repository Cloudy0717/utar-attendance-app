import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../core/constants.dart';
import '../models/attendance_record.dart';
import '../models/qr_vault_item.dart';
import '../models/user_session.dart';
import 'api_client.dart';
import 'auth_service.dart';
import 'crypto_service.dart';
import 'device_service.dart';
import 'location_service.dart';
import 'qr_codec.dart';
import 'qr_parser.dart';
import 'storage_service.dart';

class AttendanceFlowException implements Exception {
  AttendanceFlowException(this.message, {this.isLocationIssue = false});
  final String message;
  final bool isLocationIssue;

  @override
  String toString() => message;
}

class AttendanceSubmissionResult {
  const AttendanceSubmissionResult._({
    this.receipt,
    this.queuedItem,
  });

  factory AttendanceSubmissionResult.submitted(AttendanceReceipt receipt) =>
      AttendanceSubmissionResult._(receipt: receipt);

  factory AttendanceSubmissionResult.queuedOffline(OfflineAttendanceItem item) =>
      AttendanceSubmissionResult._(queuedItem: item);

  final AttendanceReceipt? receipt;
  final OfflineAttendanceItem? queuedItem;

  bool get isOfflineQueued => queuedItem != null;
}

class SyncSummary {
  const SyncSummary({
    required this.attempted,
    required this.succeeded,
    required this.failed,
  });

  final int attempted;
  final int succeeded;
  final int failed;
}

class AttendanceService extends ChangeNotifier {
  AttendanceService._();
  static final AttendanceService instance = AttendanceService._();

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _isSyncing = false;
  int _pendingCount = 0;

  bool get isSyncing => _isSyncing;
  int get pendingCount => _pendingCount;

  @visibleForTesting
  Future<List<ConnectivityResult>> Function()? connectivityCheckForTest;

  @visibleForTesting
  Future<String> Function(String url)? scanHiveGetForTest;

  @visibleForTesting
  Future<String> Function(String url)? webPluginGetForTest;

  Future<void> initAutoSync() async {
    await refreshPendingCount();
    try {
      _connectivitySub ??= Connectivity().onConnectivityChanged.listen(
        (results) {
          final hasNetwork = results.any((r) => r != ConnectivityResult.none);
          if (hasNetwork && _pendingCount > 0) {
            syncOfflineQueue();
          }
        },
        onError: (_) {},
      );
    } on MissingPluginException {
      // Ignore when connectivity plugin is unavailable in unit/widget tests.
    }
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }

  Future<void> refreshPendingCount() async {
    final email = AuthService.instance.currentSession?.email.trim() ?? '';
    if (email.isEmpty) {
      _pendingCount = 0;
      notifyListeners();
      return;
    }
    final items = await StorageService.instance.getOfflineQueue(userEmail: email);
    _pendingCount = items.length;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _connectivitySub?.cancel();
    _connectivitySub = null;
    _isSyncing = false;
    _pendingCount = 0;
    connectivityCheckForTest = null;
    scanHiveGetForTest = null;
    webPluginGetForTest = null;
  }

  /// Processes a scanned or gallery-decoded QR code end-to-end:
  /// 1. Validates prefix (`E01`, `LQR`, `Q01`) & AES decrypts payload (supporting both `Q01:*:<b64>` and `Q01<b64>`).
  /// 2. Saves decrypted QR entry to the current user's QR vault.
  /// 3. Resolves selected fixed Block coordinates or acquires real device GPS if required (`parts[1] == '1'`).
  /// 4. Submits encrypted attendance request if online; queues locally per user if offline or timed out.
  Future<AttendanceSubmissionResult> processQrCode({
    required String rawQr,
    required AttendanceSource source,
  }) async {
    final session = AuthService.instance.currentSession ??
        await AuthService.instance.restoreSession();
    if (session == null) {
      throw AttendanceFlowException('Session expired. Please log in again.');
    }

    final trimmed = rawQr.trim();
    if (!QrParser.isSupportedPrefix(trimmed)) {
      throw AttendanceFlowException(
        'Unrecognized QR code. Expected a UTAR HiHive attendance QR (Q01 / E01 / LQR).',
      );
    }

    String decrypted;
    try {
      final cipherBody = QrParser.extractEncryptedBody(trimmed);
      decrypted = await CryptoService.aesDecrypt(
        cipherBody,
        HiHiveConstants.scanHiveAesKey,
      );
    } catch (e) {
      throw AttendanceFlowException('Unable to decrypt UTAR attendance QR: $e');
    }

    final parsed = QrParser.parseDecryptedPayload(
      rawQr: trimmed,
      decryptedPayload: decrypted,
    );

    await _saveScannedQrToVault(email: session.email, parsed: parsed);

    double? lat;
    double? lng;
    var gpsCoords = '0${HiHiveConstants.scanHiveSeparator}0';
    if (parsed.requiresGps) {
      final resolved = await resolveSubmissionLocation();
      lat = resolved.latitude;
      lng = resolved.longitude;
      gpsCoords = resolved.scanHiveGpsCoords;
    }

    final connectivity = connectivityCheckForTest != null
        ? await connectivityCheckForTest!()
        : await Connectivity().checkConnectivity();
    if (!connectivity.any((r) => r != ConnectivityResult.none)) {
      return _enqueueScanHiveOffline(
        email: session.email,
        parsed: parsed,
        gpsCoords: gpsCoords,
        source: source,
        errorReason: 'No internet connection (queued automatically)',
      );
    }

    try {
      final receipt = await _submitScanHiveOnline(
        session: session,
        parsed: parsed,
        gpsCoords: gpsCoords,
        networkMode: HiHiveConstants.networkOnline,
        source: source,
        latitude: lat,
        longitude: lng,
      );
      await StorageService.instance.insertReceipt(receipt);
      await _enrichVaultCourseFromReceipt(
        email: session.email,
        parsed: parsed,
        receipt: receipt,
      );
      notifyListeners();
      return AttendanceSubmissionResult.submitted(receipt);
    } on DioException catch (e) {
      if (_isNetworkFailure(e)) {
        return _enqueueScanHiveOffline(
          email: session.email,
          parsed: parsed,
          gpsCoords: gpsCoords,
          source: source,
          errorReason: _friendlyDioError(e),
        );
      }
      rethrow;
    } on SocketException catch (e) {
      return _enqueueScanHiveOffline(
        email: session.email,
        parsed: parsed,
        gpsCoords: gpsCoords,
        source: source,
        errorReason: e.message,
      );
    }
  }

  Future<AttendanceSubmissionResult> _enqueueScanHiveOffline({
    required String email,
    required DecryptedQrData parsed,
    required String gpsCoords,
    required AttendanceSource source,
    required String errorReason,
  }) async {
    final normalizedEmail = StorageService.normalizeEmail(email);
    final item = OfflineAttendanceItem(
      userEmail: normalizedEmail,
      kind: OfflineKind.scanHiveQr,
      qrType: parsed.queryType,
      decryptedQrPayload: parsed.decryptedPayload,
      gpsCoordinates: gpsCoords,
      rawQrData: parsed.rawQr,
      webPluginType: 0,
      webPluginData: '',
      createdAtIso: DateTime.now().toIso8601String(),
      source: source,
      lastError: errorReason,
    );
    final id = await StorageService.instance.enqueueOffline(item);
    await refreshPendingCount();
    final saved = OfflineAttendanceItem(
      id: id,
      userEmail: item.userEmail,
      kind: item.kind,
      qrType: item.qrType,
      decryptedQrPayload: item.decryptedQrPayload,
      gpsCoordinates: item.gpsCoordinates,
      rawQrData: item.rawQrData,
      webPluginType: item.webPluginType,
      webPluginData: item.webPluginData,
      createdAtIso: item.createdAtIso,
      source: item.source,
      lastError: item.lastError,
    );
    return AttendanceSubmissionResult.queuedOffline(saved);
  }

  Future<void> _saveScannedQrToVault({
    required String email,
    required DecryptedQrData parsed,
  }) async {
    final meta = QrCodec.parsePlaintext(parsed.decryptedPayload);
    final nowIso = DateTime.now().toIso8601String();
    final fallbackCourse = parsed.prefixType == 'E01'
        ? 'Event (E01)'
        : (parsed.prefixType == 'LQR' ? 'Location (LQR)' : '');
    await StorageService.instance.upsertQrVaultItem(
      QrVaultItem(
        userEmail: StorageService.normalizeEmail(email),
        qrKey: QrCodec.buildCanonicalQrKey(parsed.decryptedPayload, parsed.rawQr),
        rawQr: parsed.rawQr,
        decryptedPayload: parsed.decryptedPayload,
        qrType: parsed.prefixType,
        serialId: meta.serialId,
        courseCode: meta.courseCode.isNotEmpty ? meta.courseCode : fallbackCourse,
        classType: meta.classType,
        qrDatetime: meta.qrDatetime,
        createdAtIso: nowIso,
        lastUsedAtIso: nowIso,
      ),
    );
    notifyListeners();
  }

  Future<void> _enrichVaultCourseFromReceipt({
    required String email,
    required DecryptedQrData parsed,
    required AttendanceReceipt receipt,
  }) async {
    final courseFromReceipt = receipt.fields
        .where((f) => f.label == 'Course Code' || f.label == 'Event')
        .map((f) => QrParser.stripHtml(f.value).trim())
        .firstWhere((v) => v.isNotEmpty, orElse: () => '');
    if (courseFromReceipt.isEmpty) return;

    final meta = QrCodec.parsePlaintext(parsed.decryptedPayload);
    final nowIso = DateTime.now().toIso8601String();
    await StorageService.instance.upsertQrVaultItem(
      QrVaultItem(
        userEmail: StorageService.normalizeEmail(email),
        qrKey: QrCodec.buildCanonicalQrKey(parsed.decryptedPayload, parsed.rawQr),
        rawQr: parsed.rawQr,
        decryptedPayload: parsed.decryptedPayload,
        qrType: parsed.prefixType,
        serialId: meta.serialId,
        courseCode: courseFromReceipt,
        classType: meta.classType,
        qrDatetime: meta.qrDatetime,
        createdAtIso: nowIso,
        lastUsedAtIso: nowIso,
      ),
    );
  }

  Future<AttendanceReceipt> _submitScanHiveOnline({
    required UserSession session,
    required DecryptedQrData parsed,
    required String gpsCoords,
    required int networkMode,
    required AttendanceSource source,
    double? latitude,
    double? longitude,
    bool wasOfflineSubmission = false,
  }) async {
    final device = await DeviceService.instance.getDeviceInfo();
    final tokenPair = CryptoService.retrieveToken(
      deviceId: device.deviceId,
      sessionId: session.sessionId,
      email: session.email,
    );

    final fullPlainPayload =
        '${parsed.decryptedPayload}${HiHiveConstants.scanHiveSeparator}$gpsCoords${HiHiveConstants.scanHiveSeparator}$networkMode';
    final encryptedData = await CryptoService.aesEncrypt(
      fullPlainPayload,
      HiHiveConstants.scanHiveAesKey,
    );

    final url = buildScanHiveUrl(
      queryType: parsed.queryType,
      email: session.email,
      token: tokenPair.token,
      encryptedData: encryptedData,
    );

    final body = scanHiveGetForTest != null
        ? await scanHiveGetForTest!(url)
        : (await ApiClient.instance.getScanHiveQr(url)).data ?? '';
    if (body.trim().isEmpty) {
      throw AttendanceFlowException('Server returned an empty attendance response.');
    }

    final parsedReceipt = QrParser.parseServerResponse(
      rawResponse: body,
      fallbackQrType: parsed.prefixType,
      rawQrData: parsed.rawQr,
      source: source,
      latitude: latitude,
      longitude: longitude,
      wasOfflineSubmission: wasOfflineSubmission,
    );
    return AttendanceReceipt(
      userEmail: StorageService.normalizeEmail(session.email),
      qrType: parsedReceipt.qrType,
      isSuccess: parsedReceipt.isSuccess,
      title: parsedReceipt.title,
      message: parsedReceipt.message,
      fields: parsedReceipt.fields,
      rawResponse: parsedReceipt.rawResponse,
      rawQrData: parsedReceipt.rawQrData,
      scannedAtIso: parsedReceipt.scannedAtIso,
      source: parsedReceipt.source,
      latitude: parsedReceipt.latitude,
      longitude: parsedReceipt.longitude,
      wasOfflineSubmission: parsedReceipt.wasOfflineSubmission,
      redirectUrl: parsedReceipt.redirectUrl,
    );
  }

  static String buildScanHiveUrl({
    required String queryType,
    required String email,
    required String token,
    required String encryptedData,
  }) {
    return HiHiveConstants.scanHiveApiTemplate
        .replaceFirst('#TYPE#', Uri.encodeComponent(queryType))
        .replaceFirst('#USERID#', Uri.encodeComponent(email))
        .replaceFirst('#TOKEN#', Uri.encodeComponent(token))
        .replaceFirst('#ENCRYPTED#', Uri.encodeComponent(encryptedData));
  }

  /// Replays queued offline attendance items for the currently signed-in user
  /// when internet returns or when the user taps "Sync Now".
  Future<SyncSummary> syncOfflineQueue() async {
    if (_isSyncing) {
      return const SyncSummary(attempted: 0, succeeded: 0, failed: 0);
    }

    final session = AuthService.instance.currentSession ??
        await AuthService.instance.restoreSession();
    if (session == null) {
      return const SyncSummary(attempted: 0, succeeded: 0, failed: 0);
    }

    List<ConnectivityResult> connectivity;
    try {
      connectivity = connectivityCheckForTest != null
          ? await connectivityCheckForTest!()
          : await Connectivity().checkConnectivity();
    } on MissingPluginException {
      return const SyncSummary(attempted: 0, succeeded: 0, failed: 0);
    }
    if (!connectivity.any((r) => r != ConnectivityResult.none)) {
      return const SyncSummary(attempted: 0, succeeded: 0, failed: 0);
    }

    _isSyncing = true;
    notifyListeners();

    var attempted = 0;
    var succeeded = 0;
    var failed = 0;

    try {
      final items = await StorageService.instance.getOfflineQueue(
        userEmail: session.email,
      );
      for (final item in items) {
        final itemId = item.id;
        if (itemId == null) continue;
        attempted++;
        try {
          if (item.kind == OfflineKind.webPlugin) {
            final url =
                '${HiHiveConstants.webPlugInBaseUrl}?type=${item.webPluginType}&data=${Uri.encodeComponent(item.webPluginData)}';
            final body = webPluginGetForTest != null
                ? await webPluginGetForTest!(url)
                : (await ApiClient.instance.getWebPlugin(url)).data ?? '';
            final parsedReceipt = QrParser.parseServerResponse(
              rawResponse: body,
              fallbackQrType: item.qrType,
              rawQrData: item.rawQrData,
              source: AttendanceSource.offlineReplay,
              wasOfflineSubmission: true,
            );
            final receipt = AttendanceReceipt(
              userEmail: StorageService.normalizeEmail(session.email),
              qrType: parsedReceipt.qrType,
              isSuccess: parsedReceipt.isSuccess,
              title: parsedReceipt.title,
              message: parsedReceipt.message,
              fields: parsedReceipt.fields,
              rawResponse: parsedReceipt.rawResponse,
              rawQrData: parsedReceipt.rawQrData,
              scannedAtIso: parsedReceipt.scannedAtIso,
              source: parsedReceipt.source,
              latitude: parsedReceipt.latitude,
              longitude: parsedReceipt.longitude,
              wasOfflineSubmission: parsedReceipt.wasOfflineSubmission,
              redirectUrl: parsedReceipt.redirectUrl,
            );
            await StorageService.instance.insertReceipt(receipt);
            await StorageService.instance.removeOfflineItem(
              itemId,
              userEmail: session.email,
            );
            succeeded++;
          } else {
            final parsed = QrParser.parseDecryptedPayload(
              rawQr: item.rawQrData,
              decryptedPayload: item.decryptedQrPayload,
            );
            final coordsParts =
                item.gpsCoordinates.split(HiHiveConstants.scanHiveSeparator);
            final lat = coordsParts.length >= 2
                ? double.tryParse(coordsParts[0])
                : null;
            final lng = coordsParts.length >= 2
                ? double.tryParse(coordsParts[1])
                : null;

            final receipt = await _submitScanHiveOnline(
              session: session,
              parsed: parsed,
              gpsCoords: item.gpsCoordinates,
              networkMode: HiHiveConstants.networkOffline,
              source: AttendanceSource.offlineReplay,
              latitude: (lat != null && lat != 0) ? lat : null,
              longitude: (lng != null && lng != 0) ? lng : null,
              wasOfflineSubmission: true,
            );
            await StorageService.instance.insertReceipt(receipt);
            await _enrichVaultCourseFromReceipt(
              email: session.email,
              parsed: parsed,
              receipt: receipt,
            );
            await StorageService.instance.removeOfflineItem(
              itemId,
              userEmail: session.email,
            );
            succeeded++;
          }
        } catch (e) {
          failed++;
          await StorageService.instance.markOfflineRetryFailed(
            itemId,
            e.toString(),
          );
        }
      }
    } finally {
      _isSyncing = false;
      await refreshPendingCount();
    }

    return SyncSummary(attempted: attempted, succeeded: succeeded, failed: failed);
  }

  /// Checks or warms up real device GPS coordinates (without throwing on UI).
  Future<({Position? position, String statusLabel})> probeDeviceGps({
    bool requestPermissionIfDenied = false,
  }) async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        return (position: null, statusLabel: 'GPS 关闭 (请开启定位)');
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied && requestPermissionIfDenied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return (position: null, statusLabel: '未授权定位权限 (点击刷新授权)');
      }

      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 6),
          ),
        );
        return (
          position: pos,
          statusLabel:
              '当前实时定位 ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)} (±${pos.accuracy.round()}m)',
        );
      } catch (_) {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) {
          return (
            position: last,
            statusLabel:
                '上次真实定位 ${last.latitude.toStringAsFixed(5)}, ${last.longitude.toStringAsFixed(5)}',
          );
        }
        return (position: null, statusLabel: '室内 GPS 搜星中 (点右侧重试)');
      }
    } catch (e) {
      return (position: null, statusLabel: '定位检测异常: $e');
    }
  }

  /// Resolves the coordinates to attach when a QR requires GPS (`gpsFlag == '1'`):
  /// returns the selected fixed Block preset immediately if enabled, or real device GPS.
  Future<ResolvedLocation> resolveSubmissionLocation() {
    return LocationService.instance.resolveLocation(
      fetchDevicePosition: () async {
        final pos = await _acquireRealPosition();
        return (latitude: pos.latitude, longitude: pos.longitude);
      },
    );
  }

  /// Acquires real GPS position when QR explicitly sets gpsFlag == '1'.
  /// Falls back to device's last known position only on indoor timeout.
  Future<Position> _acquireRealPosition() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw AttendanceFlowException(
        'Location services (GPS) are turned off. Please enable GPS to record this attendance QR.',
        isLocationIssue: true,
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw AttendanceFlowException(
        'Location permission denied. UTAR requires GPS verification for this QR code.',
        isLocationIssue: true,
      );
    }

    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
    } on TimeoutException {
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null) return lastKnown;
      throw AttendanceFlowException(
        'GPS signal timed out indoors. Move near a window or retry.',
        isLocationIssue: true,
      );
    } catch (_) {
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null) return lastKnown;
      rethrow;
    }
  }

  bool _isNetworkFailure(DioException e) {
    return e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError ||
        e.error is SocketException;
  }

  String _friendlyDioError(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'Weak network timeout (queued offline)';
      case DioExceptionType.connectionError:
        return 'Connection lost (queued offline)';
      default:
        return e.message ?? 'Network error';
    }
  }
}
