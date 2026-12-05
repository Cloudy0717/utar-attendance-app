/// Input format detected when decoding a generator/vault QR payload.
enum GeneratorInputMode { cipher, plain }

/// Classification verdict for a HiHive QR probe response.
enum QrProbeVerdict { ok, closed, notfound, unknown, error }

/// Parsed fields extracted from an encrypted or plaintext UTAR QR payload.
class DecodedGeneratorInput {
  const DecodedGeneratorInput({
    required this.mode,
    required this.plaintext,
    required this.base64Cipher,
    required this.qrType,
    required this.queryType,
    required this.gpsFlag,
    required this.serialIndex,
    required this.serialId,
    required this.serialNumber,
    required this.courseCode,
    required this.classType,
    required this.sessionNo,
    required this.qrDatetime,
    required this.duration,
  });

  final GeneratorInputMode mode;
  final String plaintext;
  final String base64Cipher;
  final String qrType;
  final String queryType;
  final String gpsFlag;
  final int serialIndex;
  final String serialId;
  final int serialNumber;
  final String courseCode;
  final String classType;
  final String sessionNo;
  final String qrDatetime;
  final String duration;

  /// Returns a copy with overridden input metadata ([mode], [base64Cipher]).
  DecodedGeneratorInput copyWith({
    GeneratorInputMode? mode,
    String? base64Cipher,
  }) {
    return DecodedGeneratorInput(
      mode: mode ?? this.mode,
      plaintext: plaintext,
      base64Cipher: base64Cipher ?? this.base64Cipher,
      qrType: qrType,
      queryType: queryType,
      gpsFlag: gpsFlag,
      serialIndex: serialIndex,
      serialId: serialId,
      serialNumber: serialNumber,
      courseCode: courseCode,
      classType: classType,
      sessionNo: sessionNo,
      qrDatetime: qrDatetime,
      duration: duration,
    );
  }
}

/// Interpreted probe status from a HiHive server response body.
class QrProbeClassification {
  const QrProbeClassification({
    required this.verdict,
    required this.label,
    required this.note,
    this.tail,
  });

  final QrProbeVerdict verdict;
  final String label;
  final String note;
  final String? tail;

  bool get shouldSaveToVault =>
      verdict == QrProbeVerdict.ok ||
      verdict == QrProbeVerdict.closed ||
      verdict == QrProbeVerdict.unknown;
}

/// Full result record for a single serial-ID probe attempt.
class QrProbeResult {
  const QrProbeResult({
    required this.serialId,
    required this.offset,
    required this.courseCode,
    required this.classType,
    required this.qrDatetime,
    required this.plaintext,
    required this.fullPayload,
    required this.encryptedData,
    required this.ciphertext,
    required this.requestUrl,
    required this.classification,
    this.httpStatus,
    this.durationMs = 0,
    this.responseBody = '',
    this.errorMessage,
    this.isNetworkError = false,
  });

  final int serialId;
  final int offset;
  final String courseCode;
  final String classType;
  final String qrDatetime;
  final String plaintext;
  final String fullPayload;
  final String encryptedData;
  final String ciphertext;
  final String requestUrl;
  final QrProbeClassification classification;
  final int? httpStatus;
  final int durationMs;
  final String responseBody;
  final String? errorMessage;
  final bool isNetworkError;
}

/// Persisted QR vault entry stored in the local SQLite database.
class QrVaultItem {
  const QrVaultItem({
    this.id,
    required this.userEmail,
    required this.qrKey,
    required this.rawQr,
    required this.decryptedPayload,
    required this.qrType,
    required this.serialId,
    required this.courseCode,
    required this.classType,
    required this.qrDatetime,
    required this.createdAtIso,
    required this.lastUsedAtIso,
  });

  final int? id;
  final String userEmail;
  final String qrKey;
  final String rawQr;
  final String decryptedPayload;
  final String qrType;
  final String serialId;
  final String courseCode;
  final String classType;
  final String qrDatetime;
  final String createdAtIso;
  final String lastUsedAtIso;

  Map<String, dynamic> toDbMap() => <String, dynamic>{
        if (id != null) 'id': id,
        'user_email': userEmail,
        'qr_key': qrKey,
        'raw_qr': rawQr,
        'decrypted_payload': decryptedPayload,
        'qr_type': qrType,
        'serial_id': serialId,
        'course_code': courseCode,
        'class_type': classType,
        'qr_datetime': qrDatetime,
        'created_at': createdAtIso,
        'last_used_at': lastUsedAtIso,
      };

  factory QrVaultItem.fromDbMap(Map<String, dynamic> map) => QrVaultItem(
        id: (map['id'] as num?)?.toInt(),
        userEmail: (map['user_email'] as String?) ?? '',
        qrKey: (map['qr_key'] as String?) ?? '',
        rawQr: (map['raw_qr'] as String?) ?? '',
        decryptedPayload: (map['decrypted_payload'] as String?) ?? '',
        qrType: (map['qr_type'] as String?) ?? '',
        serialId: (map['serial_id'] as String?) ?? '',
        courseCode: (map['course_code'] as String?) ?? '',
        classType: (map['class_type'] as String?) ?? '',
        qrDatetime: (map['qr_datetime'] as String?) ?? '',
        createdAtIso: (map['created_at'] as String?) ?? '',
        lastUsedAtIso: (map['last_used_at'] as String?) ?? '',
      );
}
