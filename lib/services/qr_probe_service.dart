import 'dart:io';

import 'package:dio/dio.dart';

import '../core/constants.dart';
import '../models/qr_vault_item.dart';
import 'qr_codec.dart';

/// Isolated, read-only HiHive `/QR` probe client.
///
/// Uses a standalone cookie-free [Dio] instance and always locks `uid=""` and
/// `token=""` so probing never depends on or mutates authenticated session state.
class QrProbeService {
  QrProbeService._() : _dio = _buildCleanDio();

  /// Creates an instance backed by a custom [HttpClientAdapter] for testing.
  QrProbeService.withAdapterForTest(HttpClientAdapter adapter)
      : _dio = _buildCleanDio()..httpClientAdapter = adapter;

  static final QrProbeService instance = QrProbeService._();

  final Dio _dio;

  static Dio _buildCleanDio() {
    // Dedicated Dio instance with NO CookieManager and NO AuthService hooks.
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: 15000),
        receiveTimeout: const Duration(milliseconds: 15000),
        sendTimeout: const Duration(milliseconds: 15000),
        responseType: ResponseType.plain,
        validateStatus: (status) => status != null && status < 500,
      ),
    );
  }

  /// Probes a single QR [plaintext] against `https://www.hi-hive.com/QR` in
  /// read-only mode (`uid=""`, `token=""`) using `0:*:0:*:ONLINE` defaults.
  Future<QrProbeResult> probePlaintext({
    required String plaintext,
    required int offset,
    String lat = '0',
    String lon = '0',
    String status = 'ONLINE',
    int timeoutMs = 15000,
  }) async {
    final meta = QrCodec.parsePlaintext(plaintext);
    final basePlaintext = QrCodec.stripEnv(plaintext);
    final fullPayload = QrCodec.appendEnv(
      plaintext,
      lat: lat,
      lon: lon,
      status: status,
    );
    final enc = QrCodec.encryptPlaintext(fullPayload);
    final itemCipher = QrCodec.formatCiphertext(
      plaintext,
      QrCodec.encryptPlaintext(basePlaintext),
    );

    // Strictly lock uid='' and token='' so probing is always read-only.
    final url = HiHiveConstants.scanHiveApiTemplate
        .replaceFirst('#TYPE#', Uri.encodeComponent(meta.queryType))
        .replaceFirst('#USERID#', '')
        .replaceFirst('#TOKEN#', '')
        .replaceFirst('#ENCRYPTED#', Uri.encodeComponent(enc));

    final clampedTimeout = Duration(milliseconds: timeoutMs.clamp(3000, 60000));
    final sw = Stopwatch()..start();

    try {
      Response<String> response;
      try {
        response = await _getProbe(url, clampedTimeout);
      } on DioException catch (firstErr) {
        if (firstErr.type == DioExceptionType.receiveTimeout ||
            firstErr.type == DioExceptionType.connectionTimeout ||
            firstErr.type == DioExceptionType.sendTimeout) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
        response = await _getProbe(url, clampedTimeout);
      }
      sw.stop();

      final statusCode = response.statusCode ?? 0;
      final body = response.data ?? '';
      final classification = statusCode >= 400
          ? QrProbeClassification(
              verdict: QrProbeVerdict.error,
              label: 'HTTP ${response.statusCode}',
              note: '服务端返回异常状态码 (${response.statusCode})，不记入 QR 库。',
            )
          : QrCodec.classifyProbeResponse(body);

      return QrProbeResult(
        serialId: meta.serialNumber,
        offset: offset,
        courseCode: meta.courseCode,
        classType: meta.classType,
        qrDatetime: meta.qrDatetime,
        plaintext: basePlaintext,
        fullPayload: fullPayload,
        encryptedData: enc,
        ciphertext: itemCipher,
        requestUrl: url,
        classification: classification,
        httpStatus: response.statusCode,
        durationMs: sw.elapsedMilliseconds,
        responseBody: body,
      );
    } on DioException catch (e) {
      sw.stop();
      final isTimeout = e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout;
      return QrProbeResult(
        serialId: meta.serialNumber,
        offset: offset,
        courseCode: meta.courseCode,
        classType: meta.classType,
        qrDatetime: meta.qrDatetime,
        plaintext: basePlaintext,
        fullPayload: fullPayload,
        encryptedData: enc,
        ciphertext: itemCipher,
        requestUrl: url,
        classification: QrProbeClassification(
          verdict: QrProbeVerdict.error,
          label: isTimeout ? '请求超时' : '请求失败',
          note: isTimeout ? '请求超时，可调大超时或检查网络。' : (e.message ?? '网络异常'),
        ),
        httpStatus: e.response?.statusCode,
        durationMs: sw.elapsedMilliseconds,
        errorMessage: e.message ?? e.toString(),
        isNetworkError: isTimeout ||
            e.type == DioExceptionType.connectionError ||
            e.error is SocketException,
      );
    }
  }

  Future<Response<String>> _getProbe(String url, Duration timeout) {
    return _dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: timeout,
        sendTimeout: timeout,
        headers: const <String, dynamic>{
          'Accept': 'text/plain, */*',
        },
      ),
    );
  }
}
