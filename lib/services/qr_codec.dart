import '../core/constants.dart';
import '../models/qr_vault_item.dart';
import 'crypto_service.dart';
import 'qr_parser.dart';

/// Pure-Dart encoder/decoder and probe response classifier compatible with
/// both `Q01:*:<b64>` (qr-aio) and `Q01<b64>` (HiHive) formats.
class QrCodec {
  QrCodec._();

  static final RegExp _zeroWidthRegex = RegExp(r'[\u200b\u200e\u200f\ufeff]');
  static final RegExp _serialRegex = RegExp(r'^\d{4,}$');
  static final RegExp _dtRegex = RegExp(r'^\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}');
  static final RegExp _envStatusRegex = RegExp(
    r'^(ONLINE|OFFLINE)$',
    caseSensitive: false,
  );

  /// Extracts the Base64 body after an optional `E01`/`LQR`/`Q01` prefix and
  /// optional `:*:` delimiter.
  static String extractBase64AfterPrefix(String raw) {
    return QrParser.extractEncryptedBody(raw);
  }

  /// Decodes raw user input (plaintext `:*:`/`:-:` payload, `Q01:*:<b64>`,
  /// `Q01<b64>`, or bare Base64) into structured fields.
  static DecodedGeneratorInput decodeInput(String raw) {
    final cleaned = raw.replaceAll(_zeroWidthRegex, '').trim();
    if (cleaned.isEmpty) {
      throw const FormatException('输入为空');
    }

    if (cleaned.contains(HiHiveConstants.scanHiveParamSeparator) ||
        cleaned.split(HiHiveConstants.scanHiveSeparator).length >= 3) {
      final plain = cleaned.replaceAll(RegExp(r'[\r\n]+'), '').trim();
      return _parseValidatedPlaintext(plain);
    }

    final b64 = _normalizeBase64(QrParser.extractEncryptedBody(cleaned));
    late final String plaintext;
    try {
      plaintext = CryptoService.pureDartAesDecrypt(
        b64,
        HiHiveConstants.scanHiveAesKey,
      );
    } catch (_) {
      throw const FormatException('AES 解密失败：密文不完整或非 UTAR 二维码');
    }

    return _parseValidatedPlaintext(
      plaintext,
      nonStructMsg: '解密结果不是 :*: 分隔结构，无法解析',
    ).copyWith(
      mode: GeneratorInputMode.cipher,
      base64Cipher: b64,
    );
  }

  static String _normalizeBase64(String rawB64) {
    var b64 = rawB64
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/');
    while (b64.length % 4 != 0) {
      b64 += '=';
    }
    return b64;
  }

  static DecodedGeneratorInput _parseValidatedPlaintext(
    String plaintext, {
    String nonStructMsg = '明文不是 :*: 分隔结构，无法解析',
  }) {
    if (!plaintext.contains(HiHiveConstants.scanHiveSeparator)) {
      throw FormatException(nonStructMsg);
    }
    final parsed = parsePlaintext(plaintext);
    if (parsed.serialId.isEmpty) {
      throw const FormatException('明文里找不到排课流水号（4 位以上纯数字）');
    }
    return parsed;
  }

  /// Parses an already-decrypted `:*:`-delimited QR plaintext payload.
  static DecodedGeneratorInput parsePlaintext(String plaintext) {
    final parts = plaintext.split(HiHiveConstants.scanHiveSeparator);
    final rawPrefix = parts.isNotEmpty ? parts[0].trim() : 'Q01';
    final qrType =
        HiHiveConstants.allowedQrTypes.contains(rawPrefix) ? rawPrefix : 'Q01';
    final gpsFlag = parts.length > 1 ? parts[1].trim() : '';
    final queryTypeRaw = parts.length > 2 ? parts[2].trim() : '';
    final queryType = queryTypeRaw.isNotEmpty ? queryTypeRaw : '2';

    var serialIndex = -1;
    var serialId = '';
    var serialNum = 0;
    for (var i = 0; i < parts.length; i++) {
      final candidate = parts[i].trim();
      if (_serialRegex.hasMatch(candidate)) {
        serialIndex = i;
        serialId = candidate;
        serialNum = int.tryParse(candidate) ?? 0;
        break;
      }
    }

    var course = '';
    var kind = '';
    var sess = '';
    var when = '';
    var dur = '';

    final block = parts.cast<String?>().firstWhere(
          (p) =>
              p != null && p.contains(HiHiveConstants.scanHiveParamSeparator),
          orElse: () => null,
        );
    if (block != null) {
      final fields = block.split(HiHiveConstants.scanHiveParamSeparator);
      course = fields.isNotEmpty ? fields[0].trim() : '';
      kind = fields.length > 1 ? fields[1].trim() : '';
      sess = fields.length > 2 ? fields[2].trim() : '';
      when = fields.length > 3 ? fields[3].trim() : '';
      dur = fields.length > 4 ? fields[4].trim() : '';
    }

    return DecodedGeneratorInput(
      mode: GeneratorInputMode.plain,
      plaintext: plaintext,
      base64Cipher: '',
      qrType: qrType,
      queryType: queryType,
      gpsFlag: gpsFlag,
      serialIndex: serialIndex,
      serialId: serialId,
      serialNumber: serialNum,
      courseCode: course,
      classType: kind,
      sessionNo: sess,
      qrDatetime: when,
      duration: dur,
    );
  }

  /// Returns whether [plaintext] already ends with `lat:*:lon:*:ONLINE|OFFLINE`.
  static bool hasEnv(String plaintext) {
    final parts = plaintext.split(HiHiveConstants.scanHiveSeparator);
    if (parts.length < 10) return false;
    return _envStatusRegex.hasMatch(parts.last.trim());
  }

  /// Strips trailing `lat:*:lon:*:ONLINE|OFFLINE` environment fields if present.
  static String stripEnv(String plaintext) {
    if (!hasEnv(plaintext)) return plaintext;
    final parts = plaintext.split(HiHiveConstants.scanHiveSeparator);
    return parts
        .sublist(0, parts.length - 3)
        .join(HiHiveConstants.scanHiveSeparator);
  }

  /// Replaces or appends `lat:*:lon:*:ONLINE|OFFLINE` environment fields.
  static String appendEnv(
    String plaintext, {
    String lat = '0',
    String lon = '0',
    String status = 'ONLINE',
  }) {
    final base = stripEnv(plaintext);
    final cleanLat = lat.trim().isEmpty ? '0' : lat.trim();
    final cleanLon = lon.trim().isEmpty ? '0' : lon.trim();
    final cleanStatus =
        (status.trim().isEmpty ? 'ONLINE' : status.trim()).toUpperCase();
    return '$base:*:$cleanLat:*:$cleanLon:*:$cleanStatus';
  }

  /// Replaces the class datetime field inside [plaintext] with [newDt].
  static String replaceDatetime(String plaintext, String newDt) {
    final trimmed = newDt.trim();
    if (trimmed.isEmpty) return plaintext;

    final parts = plaintext.split(HiHiveConstants.scanHiveSeparator);
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].contains(HiHiveConstants.scanHiveParamSeparator)) {
        final fields = parts[i].split(HiHiveConstants.scanHiveParamSeparator);
        for (var j = 0; j < fields.length; j++) {
          if (_dtRegex.hasMatch(fields[j].trim())) {
            fields[j] = trimmed;
            parts[i] = fields.join(HiHiveConstants.scanHiveParamSeparator);
            return parts.join(HiHiveConstants.scanHiveSeparator);
          }
        }
      }
    }
    return plaintext.replaceFirst(
      RegExp(r'\b\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}\b'),
      trimmed,
    );
  }

  /// Replaces the serial ID at [idx] (preserving zero-padding width) with [targetId].
  static String replaceSerialId(String plaintext, int targetId, int idx) {
    final parts = plaintext.split(HiHiveConstants.scanHiveSeparator);
    if (idx > -1 && idx < parts.length) {
      final origLen = parts[idx].trim().length;
      parts[idx] = targetId.toString().padLeft(origLen, '0');
      return parts.join(HiHiveConstants.scanHiveSeparator);
    }
    return plaintext.replaceFirst(RegExp(r'\b\d{4,}\b'), targetId.toString());
  }

  /// Encrypts [plaintext] using the HiHive ScanHive AES-128-CBC key.
  static String encryptPlaintext(String plaintext) {
    return CryptoService.pureDartAesEncrypt(
      plaintext,
      HiHiveConstants.scanHiveAesKey,
    );
  }

  /// Formats an encrypted payload as `<prefix>:*:<base64Cipher>`.
  static String formatCiphertext(String plaintext, String base64Cipher) {
    final parts = plaintext.split(HiHiveConstants.scanHiveSeparator);
    final prefix = parts.length > 1 && parts[0].trim().isNotEmpty
        ? parts[0].trim()
        : 'Q01';
    return '$prefix:*:$base64Cipher';
  }

  /// Returns a stable vault deduplication key stripped of trailing env params.
  static String buildCanonicalQrKey(String plaintext, String rawQr) {
    final base = stripEnv(plaintext).trim();
    if (base.isNotEmpty) return base;
    return rawQr.trim();
  }

  /// Classifies a HiHive probe response body into a [QrProbeClassification].
  static QrProbeClassification classifyProbeResponse(String body) {
    final t = body.trim();
    final tailMatch = RegExp(r':\*:\s*(-?\d+)\s*$').firstMatch(t);
    final tail = tailMatch?.group(1);

    if (t.isEmpty) {
      return QrProbeClassification(
        verdict: QrProbeVerdict.notfound,
        label: '查无此记录',
        note: '空 body：流水号不存在、type 不符，或密文被拒。',
        tail: tail,
      );
    }
    if (RegExp(
      r'Wrong\s*datetime\s*for\s*the\s*class',
      caseSensitive: false,
    ).hasMatch(t)) {
      return QrProbeClassification(
        verdict: QrProbeVerdict.closed,
        label: '记录存在 · 不在签到窗口',
        note: '记录存在，当前不在签到窗口。',
        tail: tail,
      );
    }
    if (RegExp(
      r'This version has bug to scan QR code',
      caseSensitive: false,
    ).hasMatch(t)) {
      return QrProbeClassification(
        verdict: QrProbeVerdict.ok,
        label: '有效 · 服务端已放行',
        note: '记录存在，服务端已放行。',
        tail: tail,
      );
    }
    return QrProbeClassification(
      verdict: QrProbeVerdict.unknown,
      label: '未识别的响应',
      note: '非已知响应，见原文。',
      tail: tail,
    );
  }
}
