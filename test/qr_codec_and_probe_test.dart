import 'package:flutter_test/flutter_test.dart';

import 'package:utar_attendance_app/models/qr_vault_item.dart';
import 'package:utar_attendance_app/services/qr_codec.dart';
import 'package:utar_attendance_app/services/qr_parser.dart';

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
  });
}
