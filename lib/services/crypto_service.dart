import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/services.dart';

import '../core/constants.dart';

/// Exact replica of HiHive 2.1.3 cryptography and dynamic token generation.
class CryptoService {
  CryptoService._();

  static const MethodChannel _channel = MethodChannel('com.utar.attendance/native');
  static const String _fixedAesIv = '0000000000000000';

  /// Formats a [DateTime] into JS `Date.prototype.toISOString()` UTC format:
  /// `YYYY-MM-DDTHH:mm:ss.sssZ` (exact 3 millisecond digits).
  static String formatJsIsoUtc(DateTime dateTime) {
    final utc = dateTime.toUtc();
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    final h = utc.hour.toString().padLeft(2, '0');
    final min = utc.minute.toString().padLeft(2, '0');
    final s = utc.second.toString().padLeft(2, '0');
    final ms = utc.millisecond.toString().padLeft(3, '0');
    return '$y-$m-${d}T$h:$min:$s.${ms}Z';
  }

  /// Splits `YYYY-MM-DDTHH:mm:ss.sssZ` into `[YYYY, MM, DD, hh, mm, ss, ms]`,
  /// matching HiHive `splitDateStringFor...`.
  static List<String> splitIsoDateParts(String isoUtc) {
    final tParts = isoUtc.split('T');
    final datePart = tParts.isNotEmpty ? tParts[0] : '';
    final timePart = tParts.length > 1 ? tParts[1] : '';

    final ymd = datePart.split('-');
    final dotParts = timePart.split('.');
    final hmsPart = dotParts.isNotEmpty ? dotParts[0] : '';
    final msPart = (dotParts.length > 1 ? dotParts[1] : '').replaceAll('Z', '');
    final hms = hmsPart.split(':');

    return <String>[
      ymd.isNotEmpty ? ymd[0] : '',
      ymd.length > 1 ? ymd[1] : '',
      ymd.length > 2 ? ymd[2] : '',
      hms.isNotEmpty ? hms[0] : '',
      hms.length > 1 ? hms[1] : '',
      hms.length > 2 ? hms[2] : '',
      msPart,
    ];
  }

  static String md5LowerHex(String input) {
    return md5.convert(utf8.encode(input)).toString().toLowerCase();
  }

  /// Mirrors `convertHMACSHA256(msg, key)`: returns uppercase hex digest.
  static String hmacSha256UpperHex({
    required String message,
    required String key,
  }) {
    final hmac = Hmac(sha256, utf8.encode(key));
    return hmac.convert(utf8.encode(message)).toString().toUpperCase();
  }

  /// Mirrors `mappingToken(token, splitDate)`:
  /// splits [token] into 5-character chunks and interleaves date parts by chunk index.
  static String mappingToken(String token, List<String> splitDate) {
    final matches = RegExp(r'.{1,5}', dotAll: true).allMatches(token);
    final buffer = StringBuffer();
    var index = 0;
    for (final m in matches) {
      final chunk = m.group(0) ?? '';
      buffer.write(chunk);
      switch (index) {
        case 0:
          if (splitDate.length > 6) buffer.write(splitDate[6]);
        case 1:
          if (splitDate.length > 4) buffer.write(splitDate[4]);
        case 2:
          if (splitDate.length > 1) buffer.write(splitDate[1]);
        case 3:
          if (splitDate.length > 3) buffer.write(splitDate[3]);
        case 4:
          if (splitDate.isNotEmpty) buffer.write(splitDate[0]);
        case 5:
          if (splitDate.length > 2) buffer.write(splitDate[2]);
        case 6:
          if (splitDate.length > 5) buffer.write(splitDate[5]);
        default:
          break;
      }
      index++;
    }
    return buffer.toString();
  }

  /// Generates `{token, tokenDate}` matching HiHive `retrieveToken()`.
  static ({String token, String tokenDate}) retrieveToken({
    required String deviceId,
    required String sessionId,
    required String email,
    DateTime? nowUtc,
  }) {
    final tokenDate = formatJsIsoUtc(nowUtc ?? DateTime.now().toUtc());
    final splitDate = splitIsoDateParts(tokenDate);
    final base = '$deviceId$sessionId$email';
    final md5Key = md5LowerHex(base);
    final hmacDigest = hmacSha256UpperHex(
      message: '$base$tokenDate',
      key: md5Key,
    );
    final mapped = mappingToken(hmacDigest, splitDate);
    return (token: mapped, tokenDate: tokenDate);
  }

  /// Computes HMAC hash used by WebPlugIn bridge FIELDTYPE `'89'` & `'90'`.
  static ({String hashValue, String utcDate}) computeWebViewHash({
    required String deviceId,
    required String email,
    DateTime? nowUtc,
  }) {
    final utcDate = formatJsIsoUtc(nowUtc ?? DateTime.now().toUtc());
    final message = '$email$deviceId$utcDate';
    final key = '${HiHiveConstants.hhHashSecretPrefix}$deviceId';
    final hashValue = hmacSha256UpperHex(message: message, key: key);
    return (hashValue: hashValue, utcDate: utcDate);
  }

  /// AES/CBC/PKCS5Padding encryption with fixed `"0000000000000000"` IV.
  /// Delegates to native Android `HiHiveCrypto` on device, or pure-Dart fallback in tests.
  static Future<String> aesEncrypt(String plainText, String key) async {
    try {
      final result = await _channel.invokeMethod<String>(
        'aesEncrypt',
        <String, String>{'plain': plainText, 'key': key},
      );
      if (result != null) return result;
    } on MissingPluginException {
      // Pure-Dart fallback when plugin binding isn't registered
    } catch (_) {
      // Pure-Dart fallback when running without ServicesBinding (unit tests)
    }
    return pureDartAesEncrypt(plainText, key);
  }

  /// AES/CBC/PKCS5Padding decryption with fixed `"0000000000000000"` IV.
  static Future<String> aesDecrypt(String cipherText, String key) async {
    try {
      final result = await _channel.invokeMethod<String>(
        'aesDecrypt',
        <String, String>{'cipher': cipherText, 'key': key},
      );
      if (result != null) return result;
    } on MissingPluginException {
      // Pure-Dart fallback when plugin binding isn't registered
    } catch (_) {
      // Pure-Dart fallback when running without ServicesBinding (unit tests)
    }
    return pureDartAesDecrypt(cipherText, key);
  }

  static String pureDartAesEncrypt(String plainText, String key) {
    final encrypter = enc.Encrypter(
      enc.AES(enc.Key.fromUtf8(key), mode: enc.AESMode.cbc, padding: 'PKCS7'),
    );
    return encrypter.encrypt(plainText, iv: enc.IV.fromUtf8(_fixedAesIv)).base64;
  }

  static String pureDartAesDecrypt(String cipherText, String key) {
    final normalized = cipherText.replaceAll(RegExp(r'\s+'), '');
    final encrypter = enc.Encrypter(
      enc.AES(enc.Key.fromUtf8(key), mode: enc.AESMode.cbc, padding: 'PKCS7'),
    );
    return encrypter.decrypt64(normalized, iv: enc.IV.fromUtf8(_fixedAesIv));
  }

  /// Login password encryption via native Java `PBEWithMD5AndDES`.
  static Future<String> pbeEncryptPassword(String plainPassword, String deviceId) async {
    final result = await _channel.invokeMethod<String>(
      'pbeEncrypt',
      <String, String>{'plain': plainPassword, 'key': deviceId},
    );
    if (result == null) {
      throw StateError('pbeEncrypt returned null');
    }
    return result;
  }

  /// Mirrors `generateWebviewApp(param1, param2)` used for WebPlugIn auth & FIELDTYPE `'103'`/`'110'`.
  static Future<String> generateWebviewAppToken({
    required String param1,
    required String param2,
    required String token,
    required String tokenDate,
    DateTime? nowUtc,
  }) async {
    final currentIso = formatJsIsoUtc(nowUtc ?? DateTime.now().toUtc());
    final utcClean = currentIso.replaceAll('T', ' ').replaceAll('Z', '');
    final plain = '$param1:-:$utcClean:-:$param2';
    final aesKey = md5LowerHex(token).substring(0, 16);
    final encrypted = await aesEncrypt(plain, aesKey);
    final splitDate = splitIsoDateParts(tokenDate);
    return mappingToken(encrypted, splitDate);
  }
}
