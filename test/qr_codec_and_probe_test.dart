import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:utar_attendance_app/models/qr_vault_item.dart';
import 'package:utar_attendance_app/services/qr_codec.dart';
import 'package:utar_attendance_app/services/qr_parser.dart';
import 'package:utar_attendance_app/services/qr_probe_service.dart';

class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter({
    this.body = '',
    this.statusCode = 200,
    this.errorType,
  });

  final String body;
  final int statusCode;
  final DioExceptionType? errorType;
  final List<RequestOptions> requests = <RequestOptions>[];

  RequestOptions? get lastRequest => requests.isEmpty ? null : requests.last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (errorType != null) {
      throw DioException(
        requestOptions: options,
        type: errorType!,
        response: errorType == DioExceptionType.badResponse
            ? Response<dynamic>(
                requestOptions: options,
                statusCode: statusCode,
              )
            : null,
        message: 'Simulated $errorType',
      );
    }
    return ResponseBody.fromString(body, statusCode);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('QrCodec compatibility with qr-aio', () {
    const sampleCipherColon =
        'Q01:*:PACkNWVoPGvQQJ0Htc32chCQ3Qb46uV4rTvzfsCYhBc1DxaZ4+h4UbWLpSQJLvz5n10KyBRR+HO9ALBbXNP8Bz5FkNEaCNUMxofe18wiPg9eImSj7oinBEayltoWJyYw';
    const samplePlain =
        'Q01:*:1:*:2:*:0:*:9000001:*:DEMO-101:-:Tutorial:-:1:-:2026-11-02 12:00:-:1.0:*:0';

    test('decodes Q01:*:<b64>, Q01<b64>, bare b64, and plaintext identically', () {
      final fromColon = QrCodec.decodeInput(sampleCipherColon);
      expect(fromColon.mode, GeneratorInputMode.cipher);
      expect(fromColon.plaintext, samplePlain);
      expect(fromColon.serialId, '9000001');
      expect(fromColon.courseCode, 'DEMO-101');
      expect(fromColon.classType, 'Tutorial');
      expect(fromColon.sessionNo, '1');
      expect(fromColon.qrDatetime, '2026-11-02 12:00');
      expect(fromColon.queryType, '2');
      expect(fromColon.gpsFlag, '1');

      final bareB64 = sampleCipherColon.substring(6);
      final fromNoColon = QrCodec.decodeInput('Q01$bareB64');
      expect(fromNoColon.plaintext, samplePlain);

      final fromBare = QrCodec.decodeInput(bareB64);
      expect(fromBare.plaintext, samplePlain);

      final fromPlain = QrCodec.decodeInput(samplePlain);
      expect(fromPlain.mode, GeneratorInputMode.plain);
      expect(fromPlain.serialId, '9000001');
      expect(fromPlain.courseCode, 'DEMO-101');
    });

    test('replaces serial ID preserving padding and replaces datetime', () {
      final updatedTime = QrCodec.replaceDatetime(samplePlain, '2026-12-04 14:30');
      expect(updatedTime, contains('2026-12-04 14:30'));

      final parsed = QrCodec.parsePlaintext(updatedTime);
      final updatedId = QrCodec.replaceSerialId(updatedTime, 9000005, parsed.serialIndex);
      expect(updatedId, contains(':*:9000005:*:'));
      expect(QrCodec.parsePlaintext(updatedId).serialId, '9000005');
    });

    test('strips and appends default env params 0:*:0:*:ONLINE', () {
      const withEnv = '$samplePlain:*:4.34:*:101.14:*:OFFLINE';
      expect(QrCodec.hasEnv(withEnv), isTrue);
      expect(QrCodec.stripEnv(withEnv), samplePlain);
      expect(QrCodec.appendEnv(withEnv), '$samplePlain:*:0:*:0:*:ONLINE');
    });

    test('classifies HiHive probe server responses accurately', () {
      expect(QrCodec.classifyProbeResponse('').verdict, QrProbeVerdict.notfound);
      expect(
        QrCodec.classifyProbeResponse('Q01:*:Wrong datetime for the class:*:1').verdict,
        QrProbeVerdict.closed,
      );
      expect(
        QrCodec.classifyProbeResponse('Q01:*:This version has bug to scan QR code:*:1').verdict,
        QrProbeVerdict.ok,
      );
      expect(
        QrCodec.classifyProbeResponse('Q01:*:Custom server notice:*:0').verdict,
        QrProbeVerdict.unknown,
      );
    });

    test('QrParser.extractEncryptedBody handles both Q01<b64> and Q01:*:<b64>', () {
      expect(
        QrParser.extractEncryptedBody('Q01abc123=='),
        'abc123==',
      );
      expect(
        QrParser.extractEncryptedBody('Q01:*:abc123=='),
        'abc123==',
      );
    });

    test('decodes plaintext without :-: separator (e.g. Q01:*:0:*:2:*:0:*:9001234)', () {
      const noParamPlain = 'Q01:*:0:*:2:*:0:*:9001234';
      final decoded = QrCodec.decodeInput(noParamPlain);
      expect(decoded.mode, GeneratorInputMode.plain);
      expect(decoded.qrType, 'Q01');
      expect(decoded.gpsFlag, '0');
      expect(decoded.queryType, '2');
      expect(decoded.serialId, '9001234');
      expect(decoded.serialNumber, 9001234);
      expect(decoded.courseCode, isEmpty);
    });
  });

  group('QrProbeService isolation', () {
    const samplePlain =
        'Q01:*:1:*:2:*:0:*:9000001:*:DEMO-101:-:Tutorial:-:1:-:2026-11-02 12:00:-:1.0:*:0';

    test('always sends empty uid and token, no cookies, and 0:*:0:*:ONLINE defaults', () async {
      final adapter = _CapturingAdapter(
        body: 'Q01:*:Wrong datetime for the class:*:1',
      );
      final probe = QrProbeService.withAdapterForTest(adapter);

      final result = await probe.probePlaintext(
        plaintext: samplePlain,
        offset: 1,
      );

      final req = adapter.lastRequest!;
      expect(req.uri.host, 'www.hi-hive.com');
      expect(req.uri.path, '/QR');
      expect(req.uri.queryParameters['uid'], '');
      expect(req.uri.queryParameters['token'], '');
      expect(req.uri.queryParameters['type'], '2');
      expect(req.headers.containsKey('cookie'), isFalse);
      expect(req.headers.containsKey('Cookie'), isFalse);
      expect(result.fullPayload, '$samplePlain:*:0:*:0:*:ONLINE');
      expect(result.classification.verdict, QrProbeVerdict.closed);
      expect(result.classification.shouldSaveToVault, isTrue);

      // Verify encryptPlaintext + formatCiphertext round-trip on emitted ciphertext
      final decoded = QrCodec.decodeInput(result.ciphertext);
      expect(decoded.plaintext, samplePlain);
    });

    test('classifies ok and notfound responses accurately', () async {
      final okAdapter = _CapturingAdapter(
        body: 'Q01:*:This version has bug to scan QR code:*:1',
      );
      final okResult = await QrProbeService.withAdapterForTest(okAdapter)
          .probePlaintext(plaintext: samplePlain, offset: 0);
      expect(okResult.classification.verdict, QrProbeVerdict.ok);
      expect(okResult.classification.shouldSaveToVault, isTrue);
      expect(okResult.serialId, 9000001);
      expect(okResult.courseCode, 'DEMO-101');
      expect(okResult.httpStatus, 200);

      final notFoundAdapter = _CapturingAdapter(body: '');
      final notFoundResult =
          await QrProbeService.withAdapterForTest(notFoundAdapter)
              .probePlaintext(plaintext: samplePlain, offset: 2);
      expect(notFoundResult.classification.verdict, QrProbeVerdict.notfound);
      expect(notFoundResult.classification.shouldSaveToVault, isFalse);
    });

    test('returns error verdict without retrying on receiveTimeout', () async {
      final adapter = _CapturingAdapter(
        errorType: DioExceptionType.receiveTimeout,
      );
      final result = await QrProbeService.withAdapterForTest(adapter)
          .probePlaintext(plaintext: samplePlain, offset: 0);

      expect(adapter.requests.length, 1);
      expect(result.classification.verdict, QrProbeVerdict.error);
      expect(result.classification.shouldSaveToVault, isFalse);
      expect(result.isNetworkError, isTrue);
      expect(result.errorMessage, isNotEmpty);
    });

    test('retries once on connectionError and returns error verdict', () async {
      final adapter = _CapturingAdapter(
        errorType: DioExceptionType.connectionError,
      );
      final result = await QrProbeService.withAdapterForTest(adapter)
          .probePlaintext(plaintext: samplePlain, offset: 0);

      expect(adapter.requests.length, 2);
      expect(result.classification.verdict, QrProbeVerdict.error);
      expect(result.isNetworkError, isTrue);
    });

    test('returns error verdict without retrying on sendTimeout', () async {
      final adapter = _CapturingAdapter(
        errorType: DioExceptionType.sendTimeout,
      );
      final result = await QrProbeService.withAdapterForTest(adapter)
          .probePlaintext(plaintext: samplePlain, offset: 0);

      expect(adapter.requests.length, 1);
      expect(result.classification.verdict, QrProbeVerdict.error);
      expect(result.classification.shouldSaveToVault, isFalse);
      expect(result.isNetworkError, isTrue);
    });

    test('classifies HTTP 403 and 404 responses as error without saving to vault', () async {
      for (final status in [403, 404]) {
        final adapter = _CapturingAdapter(
          body: '<html>HTTP $status - This version has bug to scan QR code</html>',
          statusCode: status,
        );
        final result = await QrProbeService.withAdapterForTest(adapter)
            .probePlaintext(plaintext: samplePlain, offset: 0);

        expect(adapter.requests.length, 1);
        expect(result.classification.verdict, QrProbeVerdict.error);
        expect(result.classification.shouldSaveToVault, isFalse);
        expect(result.classification.label, 'HTTP $status');
        expect(result.httpStatus, status);
        expect(result.responseBody, contains('HTTP $status'));
      }
    });

    test('populates httpStatus when DioException carries a response', () async {
      final adapter = _CapturingAdapter(
        errorType: DioExceptionType.badResponse,
        statusCode: 502,
      );
      final result = await QrProbeService.withAdapterForTest(adapter)
          .probePlaintext(plaintext: samplePlain, offset: 0);

      expect(result.classification.verdict, QrProbeVerdict.error);
      expect(result.httpStatus, 502);
    });
  });
}
