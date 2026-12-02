import 'package:flutter_test/flutter_test.dart';

import 'package:utar_attendance_app/core/constants.dart';
import 'package:utar_attendance_app/models/attendance_record.dart';
import 'package:utar_attendance_app/models/user_session.dart';
import 'package:utar_attendance_app/services/attendance_service.dart';
import 'package:utar_attendance_app/services/crypto_service.dart';
import 'package:utar_attendance_app/services/qr_parser.dart';

void main() {
  group('HiHive Crypto & Token Protocol', () {
    test('formatJsIsoUtc & splitIsoDateParts produce exact JS millisecond slots', () {
      final dt = DateTime.utc(2026, 11, 30, 4, 5, 6, 7);
      final iso = CryptoService.formatJsIsoUtc(dt);
      expect(iso, '2026-11-30T04:05:06.007Z');

      final parts = CryptoService.splitIsoDateParts(iso);
      expect(parts, ['2026', '11', '30', '04', '05', '06', '007']);
    });

    test('mappingToken interleaves splitDate across first 7 chunks in exact order', () {
      const sample = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'; // 8 chunks of 5
      final parts = ['2026', '11', '30', '04', '05', '06', '007'];
      // index 0->[6]=007, 1->[4]=05, 2->[1]=11, 3->[3]=04, 4->[0]=2026, 5->[2]=30, 6->[5]=06, 7->''
      final mapped = CryptoService.mappingToken(sample, parts);
      expect(
        mapped,
        'AAAAA007'
        'AAAAA05'
        'AAAAA11'
        'AAAAA04'
        'AAAAA2026'
        'AAAAA30'
        'AAAAA06'
        'AAAAA',
      );
    });

    test('AES-128-CBC with fixed IV and SCAN_HIVE_AES_KEY matches Java C5163e byte-for-byte', () {
      const plainQr = 'CLASS123:*:1:*:Q01:*:UTAR2026';
      final enc = CryptoService.pureDartAesEncrypt(
        plainQr,
        HiHiveConstants.scanHiveAesKey,
      );
      expect(enc, 'dXqxU40hLbrxL6i4mCAjUBIwiC6XRh0mqrE9WhX02Xk=');
      expect(enc.contains('\n'), isFalse);
      final dec = CryptoService.pureDartAesDecrypt(
        enc,
        HiHiveConstants.scanHiveAesKey,
      );
      expect(dec, plainQr);

      // Simulate full QR string scanned by camera
      final fullQr = 'Q01$enc';
      expect(QrParser.isSupportedPrefix(fullQr), isTrue);

      final parsed = QrParser.parseDecryptedPayload(
        rawQr: fullQr,
        decryptedPayload: dec,
      );
      expect(parsed.prefixType, 'Q01');
      expect(parsed.requiresGps, isTrue);
      expect(parsed.queryType, 'Q01');
    });

    test('retrieveToken & generateWebviewAppToken execute deterministically', () async {
      final dt = DateTime.utc(2026, 11, 30, 12, 0, 0, 123);
      final pair = CryptoService.retrieveToken(
        deviceId: 'android_dev_001',
        sessionId: 'sess_xyz',
        email: 'student@1utar.my',
        nowUtc: dt,
      );

      expect(pair.tokenDate, '2026-11-30T12:00:00.123Z');
      // 64 uppercase hex chars + inserted date parts (123, 00, 11, 12, 2026, 30, 00 => +17 chars)
      expect(pair.token.length, 64 + 17);
      expect(pair.token, contains('123'));
      expect(pair.token, contains('2026'));

      final webAppToken = await CryptoService.generateWebviewAppToken(
        param1: pair.token,
        param2: 'extra',
        token: pair.token,
        tokenDate: pair.tokenDate,
        nowUtc: dt,
      );
      expect(webAppToken.isNotEmpty, isTrue);
    });

    test('computeWebViewHash computes uppercase HMAC-SHA256 digest', () {
      final dt = DateTime.utc(2026, 11, 30, 8, 30, 0, 50);
      final res = CryptoService.computeWebViewHash(
        deviceId: 'dev99',
        email: 'student@1utar.my',
        nowUtc: dt,
      );
      expect(res.utcDate, '2026-11-30T08:30:00.050Z');
      expect(res.hashValue.length, 64);
      expect(res.hashValue, res.hashValue.toUpperCase());
    });
  });

  group('QR Parser & URL Builder', () {
    test('rejects unsupported QR prefixes', () {
      expect(QrParser.isSupportedPrefix('https://example.com'), isFalse);
      expect(QrParser.isSupportedPrefix('Q01'), isFalse);
      expect(QrParser.isSupportedPrefix('E01abc'), isTrue);
      expect(QrParser.isSupportedPrefix('LQRxyz'), isTrue);
      expect(QrParser.isSupportedPrefix('Q01xyz'), isTrue);
    });

    test('parses Q01 class attendance success receipt accurately', () {
      const resp =
          'Q01:*:u:*:t:*:d:*:x:*:UCCD2502:-:Lecture:-:L1:-:30 Nov 2026 10:00AM:-:2.0:*:0';
      final receipt = QrParser.parseServerResponse(
        rawResponse: resp,
        fallbackQrType: 'Q01',
        rawQrData: 'Q01encrypted',
        source: AttendanceSource.camera,
        latitude: 3.0402,
        longitude: 101.7945,
      );

      expect(receipt.isSuccess, isTrue);
      expect(receipt.qrType, 'Q01');
      expect(receipt.fields.length, 5);
      expect(receipt.fields[0].label, 'Course Code');
      expect(receipt.fields[0].value, 'UCCD2502');
      expect(receipt.fields[1].value, 'Lecture');
      expect(receipt.fields[2].value, 'L1');
    });

    test('parses Q01 duplicate/error notice when flag is 1', () {
      const resp =
          'Q01:*:u:*:t:*:d:*:x:*:You have already taken attendance for this class.:*:1';
      final receipt = QrParser.parseServerResponse(
        rawResponse: resp,
        fallbackQrType: 'Q01',
        rawQrData: 'Q01encrypted',
        source: AttendanceSource.gallery,
      );

      expect(receipt.isSuccess, isFalse);
      expect(receipt.title, 'Already Recorded');
      expect(receipt.message, 'You have already taken attendance for this class.');
    });

    test('parses Q01 online server confirmation when flag is 1 (scanhive wording)', () {
      const resp =
          'Q01:*:u:*:t:*:d:*:x:*:<b>Hi Student</b>, your attendance is taken.<br/>Thank you.:*:1';
      final receipt = QrParser.parseServerResponse(
        rawResponse: resp,
        fallbackQrType: 'Q01',
        rawQrData: 'Q01encrypted',
        source: AttendanceSource.camera,
      );

      expect(receipt.isSuccess, isTrue);
      expect(receipt.title, 'Class Attendance Recorded');
      expect(receipt.message, 'Hi Student, your attendance is taken.\nThank you.');
    });

    test('parses 6-part RevampWebPluginVersion1 Q01 response accurately', () {
      const resp =
          'Q01:*:u:*:t:*:1:*:UCCN1223:-:Lecture:-:L1:-:02 Dec 2026 09:00AM:-:2.0:*:Attendance Taken';
      final receipt = QrParser.parseServerResponse(
        rawResponse: resp,
        fallbackQrType: 'Q01',
        rawQrData: 'Q01encrypted',
        source: AttendanceSource.camera,
      );

      expect(receipt.isSuccess, isTrue);
      expect(receipt.fields.length, 5);
      expect(receipt.fields[0].value, 'UCCN1223');
      expect(receipt.message, 'Attendance Taken');
    });

    test('parses ROT redirect URL and IfT banner responses accurately', () {
      const rotResp = 'ROT:*:https://www.hi-hive.com/plugins/confirm?id=123';
      final rotReceipt = QrParser.parseServerResponse(
        rawResponse: rotResp,
        fallbackQrType: 'Q01',
        rawQrData: 'Q01encrypted',
        source: AttendanceSource.camera,
      );
      expect(rotReceipt.isSuccess, isTrue);
      expect(
        rotReceipt.redirectUrl,
        'https://www.hi-hive.com/plugins/confirm?id=123',
      );

      const iftResp = 'IfT:*:<div>Attendance is closed for this session.</div>';
      final iftReceipt = QrParser.parseServerResponse(
        rawResponse: iftResp,
        fallbackQrType: 'Q01',
        rawQrData: 'Q01encrypted',
        source: AttendanceSource.camera,
      );
      expect(iftReceipt.isSuccess, isFalse);
      expect(iftReceipt.message, 'Attendance is closed for this session.');
    });

    test('parses E01 event attendance receipt accurately', () {
      const resp =
          'E01:*:u:*:t:*:d:*:x:*:FYP Talk:-:09:00 AM:-:11:00 AM:-:DK1:*:0';
      final receipt = QrParser.parseServerResponse(
        rawResponse: resp,
        fallbackQrType: 'E01',
        rawQrData: 'E01encrypted',
        source: AttendanceSource.offlineReplay,
        wasOfflineSubmission: true,
      );

      expect(receipt.isSuccess, isTrue);
      expect(receipt.wasOfflineSubmission, isTrue);
      expect(receipt.fields.length, 4);
      expect(receipt.fields[3].label, 'Venue');
      expect(receipt.fields[3].value, 'DK1');
    });

    test('buildScanHiveUrl encodes parameters cleanly', () {
      final url = AttendanceService.buildScanHiveUrl(
        queryType: 'Q01',
        email: 'alex@1utar.my',
        token: 'TOK+123',
        encryptedData: 'a+b/c==',
      );
      expect(
        url,
        'https://www.hi-hive.com/QR?type=Q01&uid=alex%401utar.my&token=TOK%2B123&data=a%2Bb%2Fc%3D%3D',
      );
    });

    test('stripHtml removes style/script/comments/double-escaped tags and decodes entities', () {
      const messyHtml =
          '<!-- hdr --><style>body{color:red}</style><script>alert(1)</script>'
          '<div class="ok"><b>Attendance&#160;Taken!</b><br/>'
          '&lt;span&gt;Course: UCCD2123&lt;/span&gt;&#x27;s&#39;</div>';
      expect(
        QrParser.stripHtml(messyHtml),
        "Attendance Taken!\nCourse: UCCD2123's'",
      );

      const rawResp =
          'Q01:*:u:*:t:*:d:*:x:*:<b>Hi Student</b><br/>Recorded.:*:1';
      expect(
        QrParser.formatReadablePayload(rawResp, stripHtmlTags: true),
        'Q01\nu\nt\nd\nx\nHi Student\nRecorded.\n1',
      );
      expect(
        QrParser.formatReadablePayload(rawResp, stripHtmlTags: false),
        rawResp,
      );
    });
  });

  group('UserSession Serialization', () {
    test('parses getUserProfile payload and restores from storage', () {
      final session = UserSession.fromGetUserProfile(
        sessionId: 'SESS_99',
        profileData: {
          'firstName': 'Wei Ming',
          'isScanHiveBeta': true,
          'customerAddressBean': {'email': 'weiming@1utar.my'},
          'myTheme': {'cmntId': 78, 'cmntTitle': 'UTAR', 'color1': '#1E3A5F'},
          'configList': [
            {'name': 'ATTEND_KEY', 'value': '1234567890123456'},
          ],
        },
      );

      expect(session.isUtarMember, isTrue);
      expect(session.isScanHiveBeta, isTrue);
      expect(session.communityId, 78);
      expect(session.getConfigValue('ATTEND_KEY'), '1234567890123456');

      final restored = UserSession.fromStorageJson(session.toJsonString());
      expect(restored.email, 'weiming@1utar.my');
      expect(restored.sessionId, 'SESS_99');
      expect(restored.getConfigValue('ATTEND_KEY'), '1234567890123456');
    });
  });
}
