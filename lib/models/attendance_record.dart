import 'dart:convert';

enum AttendanceSource { camera, gallery, offlineReplay, webPlugin }

enum OfflineKind { scanHiveQr, webPlugin }

class AttendanceField {
  const AttendanceField({required this.label, required this.value});

  final String label;
  final String value;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'label': label,
        'value': value,
      };

  factory AttendanceField.fromJson(Map<String, dynamic> json) => AttendanceField(
        label: (json['label'] ?? '').toString(),
        value: (json['value'] ?? '').toString(),
      );
}

class AttendanceReceipt {
  const AttendanceReceipt({
    this.id,
    this.userEmail = '',
    required this.qrType,
    required this.isSuccess,
    required this.title,
    required this.message,
    required this.fields,
    required this.rawResponse,
    required this.rawQrData,
    required this.scannedAtIso,
    required this.source,
    this.latitude,
    this.longitude,
    this.wasOfflineSubmission = false,
    this.redirectUrl = '',
  });

  final int? id;
  final String userEmail;
  final String qrType;
  final bool isSuccess;
  final String title;
  final String message;
  final List<AttendanceField> fields;
  final String rawResponse;
  final String rawQrData;
  final String scannedAtIso;
  final AttendanceSource source;
  final double? latitude;
  final double? longitude;
  final bool wasOfflineSubmission;
  final String redirectUrl;

  Map<String, dynamic> toDbMap() => <String, dynamic>{
        if (id != null) 'id': id,
        'user_email': userEmail.trim().toLowerCase(),
        'qr_type': qrType,
        'is_success': isSuccess ? 1 : 0,
        'title': title,
        'message': message,
        'fields_json': jsonEncode(fields.map((e) => e.toJson()).toList()),
        'raw_response': rawResponse,
        'raw_qr_data': rawQrData,
        'scanned_at': scannedAtIso,
        'source': source.name,
        'latitude': latitude,
        'longitude': longitude,
        'was_offline': wasOfflineSubmission ? 1 : 0,
        'redirect_url': redirectUrl,
      };

  factory AttendanceReceipt.fromDbMap(Map<String, dynamic> map) {
    final fieldsRaw = jsonDecode((map['fields_json'] as String?) ?? '[]') as List<dynamic>;
    final srcName = (map['source'] as String?) ?? AttendanceSource.camera.name;
    final source = AttendanceSource.values.firstWhere(
      (e) => e.name == srcName,
      orElse: () => AttendanceSource.camera,
    );
    return AttendanceReceipt(
      id: (map['id'] as num?)?.toInt(),
      userEmail: (map['user_email'] as String?) ?? '',
      qrType: (map['qr_type'] as String?) ?? '',
      isSuccess: ((map['is_success'] as num?)?.toInt() ?? 0) == 1,
      title: (map['title'] as String?) ?? '',
      message: (map['message'] as String?) ?? '',
      fields: fieldsRaw
          .map((e) => AttendanceField.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      rawResponse: (map['raw_response'] as String?) ?? '',
      rawQrData: (map['raw_qr_data'] as String?) ?? '',
      scannedAtIso: (map['scanned_at'] as String?) ?? '',
      source: source,
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      wasOfflineSubmission: ((map['was_offline'] as num?)?.toInt() ?? 0) == 1,
      redirectUrl: (map['redirect_url'] as String?) ?? '',
    );
  }
}

class OfflineAttendanceItem {
  const OfflineAttendanceItem({
    this.id,
    this.userEmail = '',
    required this.kind,
    required this.qrType,
    required this.decryptedQrPayload,
    required this.gpsCoordinates,
    required this.rawQrData,
    required this.webPluginType,
    required this.webPluginData,
    required this.createdAtIso,
    required this.source,
    this.retryCount = 0,
    this.lastError = '',
  });

  final int? id;
  final String userEmail;
  final OfflineKind kind;
  final String qrType;
  final String decryptedQrPayload;
  final String gpsCoordinates;
  final String rawQrData;
  final int webPluginType;
  final String webPluginData;
  final String createdAtIso;
  final AttendanceSource source;
  final int retryCount;
  final String lastError;

  Map<String, dynamic> toDbMap() => <String, dynamic>{
        if (id != null) 'id': id,
        'user_email': userEmail.trim().toLowerCase(),
        'kind': kind.name,
        'qr_type': qrType,
        'decrypted_qr': decryptedQrPayload,
        'gps_coords': gpsCoordinates,
        'raw_qr_data': rawQrData,
        'webplugin_type': webPluginType,
        'webplugin_data': webPluginData,
        'created_at': createdAtIso,
        'source': source.name,
        'retry_count': retryCount,
        'last_error': lastError,
      };

  factory OfflineAttendanceItem.fromDbMap(Map<String, dynamic> map) {
    final kindName = (map['kind'] as String?) ?? OfflineKind.scanHiveQr.name;
    final srcName = (map['source'] as String?) ?? AttendanceSource.camera.name;
    return OfflineAttendanceItem(
      id: (map['id'] as num?)?.toInt(),
      userEmail: (map['user_email'] as String?) ?? '',
      kind: OfflineKind.values.firstWhere(
        (e) => e.name == kindName,
        orElse: () => OfflineKind.scanHiveQr,
      ),
      qrType: (map['qr_type'] as String?) ?? '',
      decryptedQrPayload: (map['decrypted_qr'] as String?) ?? '',
      gpsCoordinates: (map['gps_coords'] as String?) ?? '0:*:0',
      rawQrData: (map['raw_qr_data'] as String?) ?? '',
      webPluginType: (map['webplugin_type'] as num?)?.toInt() ?? 0,
      webPluginData: (map['webplugin_data'] as String?) ?? '',
      createdAtIso: (map['created_at'] as String?) ?? '',
      source: AttendanceSource.values.firstWhere(
        (e) => e.name == srcName,
        orElse: () => AttendanceSource.camera,
      ),
      retryCount: (map['retry_count'] as num?)?.toInt() ?? 0,
      lastError: (map['last_error'] as String?) ?? '',
    );
  }
}
