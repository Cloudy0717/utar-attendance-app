import 'dart:convert';

import '../core/constants.dart';

class UserSession {
  const UserSession({
    required this.sessionId,
    required this.email,
    required this.firstName,
    required this.mobileRegion,
    required this.mobileNumber,
    required this.communityId,
    required this.communityTitle,
    required this.themeColor,
    required this.isScanHiveBeta,
    required this.configList,
    required this.rawUserJson,
  });

  final String sessionId;
  final String email;
  final String firstName;
  final String mobileRegion;
  final String mobileNumber;
  final int communityId;
  final String communityTitle;
  final String themeColor;
  final bool isScanHiveBeta;
  final Map<String, String> configList;
  final Map<String, dynamic> rawUserJson;

  String get displayName => firstName.isNotEmpty ? firstName : email;
  String get fullMobile => '$mobileRegion$mobileNumber';
  bool get isUtarMember =>
      communityId == HiHiveConstants.utarCommunityId ||
      email.toLowerCase().endsWith('@1utar.my') ||
      email.toLowerCase().endsWith('.utar.edu.my');

  String? getConfigValue(String key) => configList[key];

  Map<String, dynamic> toStorageMap() => <String, dynamic>{
        'sessionId': sessionId,
        'email': email,
        'firstName': firstName,
        'mobileRegion': mobileRegion,
        'mobileNumber': mobileNumber,
        'communityId': communityId,
        'communityTitle': communityTitle,
        'themeColor': themeColor,
        'isScanHiveBeta': isScanHiveBeta,
        'configList': configList,
        'rawUserJson': rawUserJson,
      };

  String toJsonString() => jsonEncode(toStorageMap());

  factory UserSession.fromStorageJson(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final cfgRaw = map['configList'] as Map<String, dynamic>? ?? <String, dynamic>{};
    return UserSession(
      sessionId: (map['sessionId'] as String?) ?? '',
      email: (map['email'] as String?) ?? '',
      firstName: (map['firstName'] as String?) ?? '',
      mobileRegion: (map['mobileRegion'] as String?) ?? '',
      mobileNumber: (map['mobileNumber'] as String?) ?? '',
      communityId: (map['communityId'] as num?)?.toInt() ?? HiHiveConstants.utarCommunityId,
      communityTitle: (map['communityTitle'] as String?) ?? HiHiveConstants.utarDefaultName,
      themeColor: (map['themeColor'] as String?) ?? '#E6A100',
      isScanHiveBeta: (map['isScanHiveBeta'] as bool?) ?? false,
      configList: cfgRaw.map((k, v) => MapEntry(k, v?.toString() ?? '')),
      rawUserJson: (map['rawUserJson'] as Map<String, dynamic>?) ?? <String, dynamic>{},
    );
  }

  /// Parses HiHive `/getUserProfile` payload cleanly regardless of slight field nesting differences.
  factory UserSession.fromGetUserProfile({
    required String sessionId,
    required Map<String, dynamic> profileData,
    String fallbackEmail = '',
  }) {
    final bean = profileData['customerAddressBean'] as Map<String, dynamic>? ??
        profileData['customerAddress'] as Map<String, dynamic>? ??
        <String, dynamic>{};
    final myTheme = profileData['myTheme'] as Map<String, dynamic>? ?? <String, dynamic>{};
    final mobileBean = profileData['mobileNumberBean'] as Map<String, dynamic>? ??
        profileData['customerMobileBean'] as Map<String, dynamic>? ??
        <String, dynamic>{};

    final email = _firstNonEmpty([
      bean['email']?.toString(),
      profileData['email']?.toString(),
      profileData['userId']?.toString(),
      fallbackEmail,
    ]);

    final firstName = _firstNonEmpty([
      profileData['firstName']?.toString(),
      profileData['displayName']?.toString(),
      profileData['name']?.toString(),
      email.split('@').first,
    ]);

    final configMap = <String, String>{};
    final cfgList = profileData['configList'];
    if (cfgList is List) {
      for (final item in cfgList) {
        if (item is Map) {
          final name = item['name']?.toString() ?? '';
          final val = item['value']?.toString() ?? '';
          if (name.isNotEmpty) {
            configMap[name] = val;
          }
        }
      }
    }

    final betaRaw = profileData['isScanHiveBeta'];
    final isBeta = betaRaw == true ||
        betaRaw == 1 ||
        betaRaw?.toString().toLowerCase() == 'true' ||
        betaRaw?.toString() == '1';

    final cmntIdRaw = myTheme['cmntId'] ?? profileData['cmntId'];
    final cmntId = cmntIdRaw is num
        ? cmntIdRaw.toInt()
        : int.tryParse(cmntIdRaw?.toString() ?? '') ?? HiHiveConstants.utarCommunityId;

    return UserSession(
      sessionId: sessionId,
      email: email,
      firstName: firstName,
      mobileRegion: (mobileBean['region'] ?? profileData['region'] ?? '').toString(),
      mobileNumber: (mobileBean['mobileNumber'] ?? profileData['mobileNumber'] ?? '').toString(),
      communityId: cmntId,
      communityTitle: _firstNonEmpty([
        myTheme['cmntTitle']?.toString(),
        profileData['cmntTitle']?.toString(),
        HiHiveConstants.utarDefaultName,
      ]),
      themeColor: _firstNonEmpty([
        myTheme['color1']?.toString(),
        profileData['color1']?.toString(),
        '#E6A100',
      ]),
      isScanHiveBeta: isBeta,
      configList: configMap,
      rawUserJson: profileData,
    );
  }

  static String _firstNonEmpty(List<String?> candidates) {
    for (final c in candidates) {
      if (c != null && c.trim().isNotEmpty && c.trim() != 'null') {
        return c.trim();
      }
    }
    return '';
  }
}
