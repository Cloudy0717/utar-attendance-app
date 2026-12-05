import '../core/constants.dart';
import '../models/attendance_record.dart';

class DecryptedQrData {
  const DecryptedQrData({
    required this.rawQr,
    required this.prefixType,
    required this.decryptedPayload,
    required this.parts,
    required this.requiresGps,
    required this.queryType,
  });

  final String rawQr;
  final String prefixType;
  final String decryptedPayload;
  final List<String> parts;
  final bool requiresGps;
  final String queryType;
}

class QrParser {
  QrParser._();

  static final RegExp _negativeRegex = RegExp(
    r'\b(fail|failed|failure|invalid|expired|error|unable|denied|outside|not\s+found|not\s+enrolled|not\s+registered|not\s+in\s+class|cannot|can\x27t|sorry|closed|inactive|ended|not\s+started|reject|rejected|blocked|unauthorized|wrong|unsuccessful|not\s+taken|not\s+recorded)\b',
    caseSensitive: false,
  );

  static final RegExp _alreadyTakenRegex = RegExp(
    r'\b(already|duplicate)\b',
    caseSensitive: false,
  );

  /// Validates the 3-character HiHive prefix (`E01`, `LQR`, `Q01`).
  static bool isSupportedPrefix(String rawQr) {
    final trimmed = rawQr.trim();
    if (trimmed.length <= 3) return false;
    final prefix = trimmed.substring(0, 3);
    return HiHiveConstants.allowedQrTypes.contains(prefix);
  }

  /// Extracts the Base64 ciphertext after `E01`/`LQR`/`Q01`, tolerating an
  /// optional `:*:` delimiter (e.g. both `Q01<b64>` and `Q01:*:<b64>`).
  static String extractEncryptedBody(String rawQr) {
    final trimmed = rawQr.trim();
    var body = isSupportedPrefix(trimmed) ? trimmed.substring(3) : trimmed;
    if (body.startsWith(HiHiveConstants.scanHiveSeparator)) {
      body = body.substring(HiHiveConstants.scanHiveSeparator.length);
    } else if (trimmed.contains(HiHiveConstants.scanHiveSeparator)) {
      final idx = trimmed.indexOf(HiHiveConstants.scanHiveSeparator);
      body = trimmed.substring(idx + HiHiveConstants.scanHiveSeparator.length);
    }
    return body.trim();
  }

  /// Splits already-decrypted QR payload (`parts = decrypted.split(':*:')`).
  static DecryptedQrData parseDecryptedPayload({
    required String rawQr,
    required String decryptedPayload,
  }) {
    final trimmed = rawQr.trim();
    final prefix = trimmed.length >= 3 ? trimmed.substring(0, 3) : '';
    final parts = decryptedPayload.split(HiHiveConstants.scanHiveSeparator);
    if (parts.length < 3) {
      throw const FormatException('Invalid UTAR attendance QR structure.');
    }
    final gpsFlag = parts[1].trim();
    final queryType = parts[2].trim();
    return DecryptedQrData(
      rawQr: trimmed,
      prefixType: prefix,
      decryptedPayload: decryptedPayload,
      parts: parts,
      requiresGps: gpsFlag == '1',
      queryType: queryType.isNotEmpty ? queryType : prefix,
    );
  }

  /// Converts HTML-formatted HiHive responses (`<style>`, `<script>`, `<br/>`,
  /// tags, and named/numeric entities) into clean readable plain text.
  static String stripHtml(String raw) {
    if (raw.isEmpty) return '';
    var text = raw
        .replaceAll(
          RegExp(r'<!--[\s\S]*?-->', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false),
          '',
        );

    text = _removeTagsPass(text);
    text = _decodeHtmlEntities(text);

    // Handle double-escaped HTML such as `&lt;div&gt;...&lt;/div&gt;`.
    if (RegExp(r'<\/?[a-zA-Z][^>]*>').hasMatch(text)) {
      text = _removeTagsPass(text);
      text = _decodeHtmlEntities(text);
    }

    final lines = text
        .replaceAll('\u00A0', ' ')
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
        .where((line) => line.isNotEmpty)
        .toList();
    return lines.join('\n');
  }

  /// Formats a raw server response (`rawResponse`) into readable lines,
  /// optionally stripping HTML tags while expanding `:*:` / `:-:` delimiters.
  static String formatReadablePayload(
    String raw, {
    bool stripHtmlTags = true,
  }) {
    if (raw.isEmpty) return '';
    if (!stripHtmlTags) return raw;
    if (!raw.contains(HiHiveConstants.scanHiveSeparator)) {
      return stripHtml(raw);
    }
    final segments = raw
        .split(HiHiveConstants.scanHiveSeparator)
        .map((part) => stripHtml(part.replaceAll(HiHiveConstants.scanHiveParamSeparator, ' · ')))
        .where((part) => part.isNotEmpty)
        .toList();
    return segments.join('\n');
  }

  static String _removeTagsPass(String input) {
    var text = input.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    text = text.replaceAll(
      RegExp(r'</?(p|div|li|tr|td|th|h[1-6]|section|article|header|footer)\b[^>]*>',
          caseSensitive: false),
      '\n',
    );
    return text.replaceAll(RegExp(r'<[^>]*>', dotAll: true), '');
  }

  static String _decodeHtmlEntities(String input) {
    var text = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&rsquo;', "'")
        .replaceAll('&lsquo;', "'")
        .replaceAll('&rdquo;', '"')
        .replaceAll('&ldquo;', '"')
        .replaceAll('&mdash;', '—')
        .replaceAll('&ndash;', '–');
    text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '');
      if (code == null || code <= 0 || code > 0x10FFFF) return m.group(0)!;
      return String.fromCharCode(code);
    });
    text = text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '', radix: 16);
      if (code == null || code <= 0 || code > 0x10FFFF) return m.group(0)!;
      return String.fromCharCode(code);
    });
    return text;
  }

  static List<AttendanceField> _extractStructuredFields(
    String codeType,
    String encodedFields,
  ) {
    final cols = encodedFields.split(HiHiveConstants.scanHiveParamSeparator);
    if (codeType == 'E01') {
      return <AttendanceField>[
        if (cols.isNotEmpty && cols[0].trim().isNotEmpty)
          AttendanceField(label: 'Event', value: stripHtml(cols[0])),
        if (cols.length > 1 && cols[1].trim().isNotEmpty)
          AttendanceField(label: 'From', value: stripHtml(cols[1])),
        if (cols.length > 2 && cols[2].trim().isNotEmpty)
          AttendanceField(label: 'To', value: stripHtml(cols[2])),
        if (cols.length > 3 && cols[3].trim().isNotEmpty)
          AttendanceField(label: 'Venue', value: stripHtml(cols[3])),
      ];
    }
    return <AttendanceField>[
      if (cols.isNotEmpty && cols[0].trim().isNotEmpty)
        AttendanceField(label: 'Course Code', value: stripHtml(cols[0])),
      if (cols.length > 1 && cols[1].trim().isNotEmpty)
        AttendanceField(label: 'Class Type', value: stripHtml(cols[1])),
      if (cols.length > 2 && cols[2].trim().isNotEmpty)
        AttendanceField(label: 'Group', value: stripHtml(cols[2])),
      if (cols.length > 3 && cols[3].trim().isNotEmpty)
        AttendanceField(label: 'Class Date/Time', value: stripHtml(cols[3])),
      if (cols.length > 4 && cols[4].trim().isNotEmpty)
        AttendanceField(label: 'Class Hour', value: stripHtml(cols[4])),
    ];
  }

  static ({bool isSuccess, String title}) _classifyMessage({
    required String text,
    required String defaultSuccessTitle,
  }) {
    final normalized = stripHtml(text);
    if (_negativeRegex.hasMatch(normalized)) {
      return (isSuccess: false, title: 'Attendance Notice');
    }
    if (_alreadyTakenRegex.hasMatch(normalized)) {
      return (isSuccess: false, title: 'Already Recorded');
    }
    return (isSuccess: true, title: defaultSuccessTitle);
  }

  /// Parses the response body from `https://www.hi-hive.com/QR?...`,
  /// handling `scanhive/QRScanning.html`, `RevampWebPluginVersion1/QRScanning.html`,
  /// `ROT:*:<url>` redirects, `IfT`/`IfC` banners, and server text responses.
  static AttendanceReceipt parseServerResponse({
    required String rawResponse,
    required String fallbackQrType,
    required String rawQrData,
    required AttendanceSource source,
    double? latitude,
    double? longitude,
    bool wasOfflineSubmission = false,
  }) {
    final cleaned = rawResponse.trim();
    final nowIso = DateTime.now().toIso8601String();
    final arr = cleaned.split(HiHiveConstants.scanHiveSeparator);
    final codeType = arr.isNotEmpty && arr[0].trim().isNotEmpty
        ? arr[0].trim()
        : fallbackQrType;

    // ROT:*:<url> -> HiHive redirect URL result page
    if (codeType == 'ROT' && arr.length >= 2) {
      final targetUrl = arr[1].trim();
      return AttendanceReceipt(
        qrType: 'ROT',
        isSuccess: true,
        title: 'Attendance Confirmation Ready',
        message: 'Server returned a confirmation page ($targetUrl).',
        fields: const [],
        rawResponse: cleaned,
        rawQrData: rawQrData,
        scannedAtIso: nowIso,
        source: source,
        latitude: latitude,
        longitude: longitude,
        wasOfflineSubmission: wasOfflineSubmission,
        redirectUrl: targetUrl,
      );
    }

    // IfT / IfC -> RevampWebPluginVersion1 banner HTML/text
    if ((codeType == 'IfT' || codeType == 'IfC') && arr.length >= 2) {
      final msg = stripHtml(arr[1]);
      final status = _classifyMessage(
        text: msg,
        defaultSuccessTitle: 'Attendance Response',
      );
      return AttendanceReceipt(
        qrType: codeType,
        isSuccess: status.isSuccess,
        title: status.title,
        message: msg.isNotEmpty ? msg : cleaned,
        fields: const [],
        rawResponse: cleaned,
        rawQrData: rawQrData,
        scannedAtIso: nowIso,
        source: source,
        latitude: latitude,
        longitude: longitude,
        wasOfflineSubmission: wasOfflineSubmission,
      );
    }

    // E01 (Event Attendance) & Q01 (Class Attendance)
    if (codeType == 'E01' || codeType == 'Q01') {
      final defaultTitle = codeType == 'E01'
          ? 'Event Attendance Recorded'
          : 'Class Attendance Recorded';

      // Case 1: 7+ parts (scanhive/QRScanning.html layout)
      // - arr[6] == '0': arr[5] has ':-:' structured details
      // - arr[6] == '1': arr[5] is direct server wording (confirmation OR error!)
      if (arr.length >= 7) {
        final statusFlag = arr[6].trim();
        final slot5Raw = arr[5].trim();
        final slot4Raw = arr[4].trim();

        if (statusFlag == '0' && slot5Raw.contains(HiHiveConstants.scanHiveParamSeparator)) {
          final fields = _extractStructuredFields(codeType, slot5Raw);
          return AttendanceReceipt(
            qrType: codeType,
            isSuccess: true,
            title: defaultTitle,
            message: fields.isNotEmpty ? fields.first.value : stripHtml(slot5Raw),
            fields: fields,
            rawResponse: cleaned,
            rawQrData: rawQrData,
            scannedAtIso: nowIso,
            source: source,
            latitude: latitude,
            longitude: longitude,
            wasOfflineSubmission: wasOfflineSubmission,
          );
        }

        // If slot 4 happens to hold ':-:' fields (hybrid layout) + slot 5 holds message
        final fields = slot4Raw.contains(HiHiveConstants.scanHiveParamSeparator)
            ? _extractStructuredFields(codeType, slot4Raw)
            : (slot5Raw.contains(HiHiveConstants.scanHiveParamSeparator)
                ? _extractStructuredFields(codeType, slot5Raw)
                : const <AttendanceField>[]);

        final readableMsg = stripHtml(slot5Raw);
        final status = _classifyMessage(
          text: readableMsg,
          defaultSuccessTitle: defaultTitle,
        );

        return AttendanceReceipt(
          qrType: codeType,
          isSuccess: status.isSuccess,
          title: status.title,
          message: readableMsg.isNotEmpty
              ? readableMsg
              : (fields.isNotEmpty ? fields.first.value : stripHtml(cleaned)),
          fields: fields,
          rawResponse: cleaned,
          rawQrData: rawQrData,
          scannedAtIso: nowIso,
          source: source,
          latitude: latitude,
          longitude: longitude,
          wasOfflineSubmission: wasOfflineSubmission,
        );
      }

      // Case 2: 5 or 6 parts (RevampWebPluginVersion1/QRScanning.html layout)
      // arr[3] == status flag ('0' or non-zero), arr[4] == ':-:' fields, arr[5] == bottom message
      if (arr.length >= 5) {
        final slot4Raw = arr[4].trim();
        final slot5Raw = arr.length > 5 ? arr[5].trim() : '';
        final fields = slot4Raw.contains(HiHiveConstants.scanHiveParamSeparator)
            ? _extractStructuredFields(codeType, slot4Raw)
            : const <AttendanceField>[];

        final msg = stripHtml(slot5Raw.isNotEmpty ? slot5Raw : slot4Raw);
        final status = _classifyMessage(
          text: msg,
          defaultSuccessTitle: defaultTitle,
        );
        return AttendanceReceipt(
          qrType: codeType,
          isSuccess: status.isSuccess,
          title: status.title,
          message: msg.isNotEmpty
              ? msg
              : (fields.isNotEmpty ? fields.first.value : stripHtml(cleaned)),
          fields: fields,
          rawResponse: cleaned,
          rawQrData: rawQrData,
          scannedAtIso: nowIso,
          source: source,
          latitude: latitude,
          longitude: longitude,
          wasOfflineSubmission: wasOfflineSubmission,
        );
      }
    }

    // Q02 -> Server message response (may carry confirmation or notice in arr[5] or arr[1])
    if (codeType == 'Q02') {
      final rawMsg = arr.length > 5 && arr[5].trim().isNotEmpty
          ? arr[5].trim()
          : (arr.length > 1 ? arr[1].trim() : cleaned);
      final msg = stripHtml(rawMsg);
      final status = _classifyMessage(
        text: msg,
        defaultSuccessTitle: 'Attendance Recorded',
      );
      return AttendanceReceipt(
        qrType: codeType,
        isSuccess: status.isSuccess,
        title: status.title,
        message: msg.isNotEmpty ? msg : cleaned,
        fields: const [],
        rawResponse: cleaned,
        rawQrData: rawQrData,
        scannedAtIso: nowIso,
        source: source,
        latitude: latitude,
        longitude: longitude,
        wasOfflineSubmission: wasOfflineSubmission,
      );
    }

    // CTR -> Counter / control message
    if (codeType == 'CTR') {
      final msg = stripHtml(arr.length > 1 ? arr[1].trim() : cleaned);
      final status = _classifyMessage(
        text: msg,
        defaultSuccessTitle: 'System Message',
      );
      return AttendanceReceipt(
        qrType: codeType,
        isSuccess: status.isSuccess,
        title: status.isSuccess ? 'System Message' : status.title,
        message: msg,
        fields: const [],
        rawResponse: cleaned,
        rawQrData: rawQrData,
        scannedAtIso: nowIso,
        source: source,
        latitude: latitude,
        longitude: longitude,
        wasOfflineSubmission: wasOfflineSubmission,
      );
    }

    // LQR -> Location QR check-in
    if (codeType == 'LQR') {
      final msg = stripHtml(
        arr.length > 5 && arr[5].trim().isNotEmpty
            ? arr[5].trim()
            : (arr.length > 1 && arr[1].trim().isNotEmpty ? arr[1].trim() : cleaned),
      );
      final status = _classifyMessage(
        text: msg,
        defaultSuccessTitle: 'Location Check-In Recorded',
      );
      return AttendanceReceipt(
        qrType: codeType,
        isSuccess: status.isSuccess,
        title: status.title,
        message: msg.isNotEmpty ? msg : 'Location check-in completed.',
        fields: [
          if (latitude != null && longitude != null)
            AttendanceField(
              label: 'GPS Coordinates',
              value: '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}',
            ),
        ],
        rawResponse: cleaned,
        rawQrData: rawQrData,
        scannedAtIso: nowIso,
        source: source,
        latitude: latitude,
        longitude: longitude,
        wasOfflineSubmission: wasOfflineSubmission,
      );
    }

    // Generic fallback when server returns plain text/HTML without ':*:' delimiters
    final strippedAll = stripHtml(
      arr.length > 5 && arr[5].trim().isNotEmpty ? arr[5].trim() : cleaned,
    );
    final status = _classifyMessage(
      text: strippedAll,
      defaultSuccessTitle: 'Attendance Response',
    );
    return AttendanceReceipt(
      qrType: codeType.isNotEmpty ? codeType : fallbackQrType,
      isSuccess: status.isSuccess,
      title: status.title,
      message: strippedAll.isNotEmpty ? strippedAll : cleaned,
      fields: const [],
      rawResponse: cleaned,
      rawQrData: rawQrData,
      scannedAtIso: nowIso,
      source: source,
      latitude: latitude,
      longitude: longitude,
      wasOfflineSubmission: wasOfflineSubmission,
    );
  }
}
