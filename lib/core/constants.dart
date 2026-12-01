/// Official HiHive 2.1.3 endpoints and UTAR attendance protocol constants.
/// Extracted verbatim from hi-hive-2.1.3-source APK assets & Hermes bundle.
class HiHiveConstants {
  HiHiveConstants._();

  // API endpoints
  static const String preLoginBaseUrl =
      'https://www.hi-hive.com/chat/api/preLogin';
  static const String postLoginBaseUrl =
      'https://www.hi-hive.com/chat/api/postLogin';
  static const String scanHiveApiTemplate =
      'https://www.hi-hive.com/QR?type=#TYPE#&uid=#USERID#&token=#TOKEN#&data=#ENCRYPTED#';
  static const String webPlugInBaseUrl =
      'https://www.hi-hive.com/plugins/WebPlugIn';
  static const String hiveStoreFallbackUrl =
      'https://www.hi-hive.com/hi-hive/AppStore';

  // Community & App metadata
  static const int utarCommunityId = 78;
  static const String utarDefaultName = 'UTAR';
  static const String appName = 'hi-hive';
  static const String appVersion = '2.1.3';
  static const String deviceType = 'Android';
  static const String webPluginVersion = '38';
  static const String defaultLang = 'en';
  static const String userIdPrefix = '';
  static const int httpTimeoutMs = 30000;

  // ScanHive QR protocol constants
  static const String scanHiveAesKey = 'P10kn1jhagdge783';
  static const String scanHiveSeparator = ':*:';
  static const String scanHiveParamSeparator = ':-:';
  static const List<String> allowedQrTypes = ['E01', 'LQR', 'Q01'];

  // Network flags sent inside QR payload
  static const int networkOnline = 0;
  static const int networkOffline = 1;

  // WebPlugIn offline queue status codes
  static const int webPluginStatusPending = 1;
  static const int webPluginStatusOfflineRecord = 2;

  // WebView native bridge secrets
  static const String hhHashSecretPrefix = "2m[8{SGE2<[td[vH'3>}+/rZA/PB3+*>";
  static const String securityWebToken =
      'd7b127e09f224af5ba147309ca9aa7a54a0a00beb8364ca4b3882ed027429f29';

  // WebView native bridge FIELDTYPE_* codes (verified against WebAppInterface SLP table)
  static const String fieldDisplayName = '1';
  static const String fieldEmail = '2';
  static const String fieldMobileNo = '3';
  static const String fieldDeviceUniqueId = '4';
  static const String fieldSessionId = '5';
  static const String fieldScanQr = '6';
  static const String fieldRootCheck = '10';
  static const String fieldLocation = '11';
  static const String fieldScanSpecialQr = '12';
  static const String fieldOnlineStatus = '13';
  static const String fieldStoreAttendance = '14';
  static const String fieldClearAttendance = '15';
  static const String fieldPromptPopup = '16';
  static const String fieldEncrypt = '18';
  static const String fieldDecrypt = '19';
  static const String fieldVersionNumber = '20';
  static const String fieldWebPluginVersion = '21';
  static const String fieldCommunityId = '23';
  static const String fieldCommunityThemeColor = '24';
  static const String fieldWebGoBack = '25';
  static const String fieldWebTitle = '29';
  static const String fieldSetGeneralData = '30';
  static const String fieldGetGeneralData = '31';
  static const String fieldResetGeneralData = '32';
  static const String fieldShowBackButton = '38';
  static const String fieldHideBackButton = '40';
  static const String fieldHideTopBar = '51';
  static const String fieldShowTopBar = '52';
  static const String fieldCloseWebviewScreen = '53';
  static const String fieldLocaleLanguage = '69';
  static const String fieldHideMoreOptions = '70';
  static const String fieldShowMoreOptions = '71';
  static const String fieldCheckCameraPermission = '72';
  static const String fieldCheckMicrophonePermission = '73';
  static const String fieldCheckLocationPermission = '74';
  static const String fieldRequestCameraPermission = '75';
  static const String fieldRequestMicrophonePermission = '76';
  static const String fieldRequestLocationPermission = '77';
  static const String fieldCheckWriteStoragePermission = '82';
  static const String fieldRequestWriteStoragePermission = '83';
  static const String fieldGetAvatarFilename = '84';
  static const String fieldGetReferralCode = '85';
  static const String fieldGetPostCount = '86';
  static const String fieldGetCommunityCount = '87';
  static const String fieldGetUserInfo = '88';
  static const String fieldRequestHmacSha256 = '89';
  static const String fieldGetHashUtcDate = '90';
  static const String fieldCloseTransparentWebview = '91';
  static const String fieldCheckReadStoragePermission = '92';
  static const String fieldRequestReadStoragePermission = '93';
  static const String fieldNavigateToHomeTab = '94';
  static const String fieldGetToken = '95';
  static const String fieldShowForwardButton = '101';
  static const String fieldHideForwardButton = '102';
  static const String fieldWebAppToken = '103';
  static const String fieldAppName = '106';
  static const String fieldCommunityTitle = '107';
  static const String fieldHideWebCloseButton = '108';
  static const String fieldShowWebCloseButton = '109';
  static const String fieldWebToken = '110';
  static const String fieldEnableAndroidBack = '111';
  static const String fieldDisableAndroidBack = '112';
  static const String fieldAndroidBack = '999';
}
