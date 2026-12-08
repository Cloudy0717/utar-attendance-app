import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import '../models/user_session.dart';
import 'api_client.dart';
import 'crypto_service.dart';
import 'device_service.dart';

class AuthException implements Exception {
  AuthException(this.message, {this.responseCode, this.isSessionExpired = false});

  final String message;
  final dynamic responseCode;
  final bool isSessionExpired;

  @override
  String toString() => message;
}

class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  static const String _sessionPrefsKey = 'utar_attendance_user_session_v1';

  UserSession? _currentSession;
  UserSession? get currentSession => _currentSession;

  @visibleForTesting
  void setSessionForTest(UserSession? session) {
    _currentSession = session;
  }

  Future<UserSession?> restoreSession() async {
    if (_currentSession != null) return _currentSession;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_sessionPrefsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final parsed = UserSession.fromStorageJson(raw);
      if (parsed.sessionId.isEmpty || parsed.email.isEmpty) return null;
      _currentSession = parsed;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveSession(UserSession session) async {
    _currentSession = session;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionPrefsKey, session.toJsonString());
  }

  Future<void> logout() async {
    _currentSession = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sessionPrefsKey);
    await ApiClient.instance.clearCookies();
  }

  /// Logs in via `POST /chat/api/preLogin/login` using PBEWithMD5AndDES password encryption,
  /// then fetches `POST /chat/api/postLogin/getUserProfile` to retrieve community/ScanHive config.
  Future<UserSession> login({
    required String email,
    required String password,
  }) async {
    final normalizedEmail = email.trim();
    if (normalizedEmail.isEmpty) {
      throw AuthException('Please enter your UTAR / HiHive email address.');
    }
    if (password.isEmpty) {
      throw AuthException('Please enter your HiHive password (or reset it first).');
    }

    final device = await DeviceService.instance.getDeviceInfo();
    final encryptedPassword = await CryptoService.pbeEncryptPassword(
      password,
      device.deviceId,
    );

    final loginResp = await ApiClient.instance.postPreLogin(
      'login',
      <String, dynamic>{
        'userId': '${HiHiveConstants.userIdPrefix}$normalizedEmail',
        'password': encryptedPassword,
        'os': 'Android',
        'token': '',
      },
    );

    final loginMap = _ensureMap(loginResp);
    _assertSuccess(loginMap, fallbackMsg: 'Login failed');

    final sessionId = (loginMap['sessionId'] ?? '').toString().trim();
    if (sessionId.isEmpty) {
      throw AuthException('Server did not return a valid sessionId.');
    }

    final loginData = loginMap['data'];
    final loginEmail = _extractEmail(loginData) ?? normalizedEmail;

    // Fetch full profile (contains configList, isScanHiveBeta, myTheme.cmntId, firstName)
    return fetchAndPersistUserProfile(
      sessionId: sessionId,
      fallbackEmail: loginEmail,
    );
  }

  Future<UserSession> fetchAndPersistUserProfile({
    required String sessionId,
    String fallbackEmail = '',
  }) async {
    final resp = await ApiClient.instance.postPostLogin(
      'getUserProfile',
      const <String, dynamic>{},
      sessionId: sessionId,
    );

    final map = _ensureMap(resp);
    _assertSuccess(map, fallbackMsg: 'Failed to load UTAR profile');

    final data = map['data'];
    final profileMap = data is Map<String, dynamic>
        ? data
        : (data is Map ? Map<String, dynamic>.from(data) : map);

    final session = UserSession.fromGetUserProfile(
      sessionId: sessionId,
      profileData: profileMap,
      fallbackEmail: fallbackEmail,
    );
    await _saveSession(session);
    return session;
  }

  /// Triggers HiHive password reset email (`POST /chat/api/preLogin/forgotPassword`)
  /// so students who only used SSO/Google before can set a password for their `@1utar.my` email.
  Future<String> requestForgotPassword(String email) async {
    final normalizedEmail = email.trim();
    if (normalizedEmail.isEmpty || !normalizedEmail.contains('@')) {
      throw AuthException('Please enter a valid email address.');
    }

    final resp = await ApiClient.instance.postPreLogin(
      'forgotPassword',
      <String, dynamic>{
        'userId': '${HiHiveConstants.userIdPrefix}$normalizedEmail',
      },
    );

    final map = _ensureMap(resp);
    _assertSuccess(map, fallbackMsg: 'Failed to send reset password request');
    return _extractMessage(map) ??
        'Reset instructions sent. Check your $normalizedEmail inbox.';
  }

  /// Sends or verifies UTAR community email onboarding (`CMNTID_UTAR = 78`)
  /// via `POST /chat/api/postLogin/onboardViaEmail`.
  Future<String> onboardUtarEmail({
    required String utarEmail,
    required bool verify,
  }) async {
    final session = _currentSession;
    if (session == null) {
      throw AuthException('Not logged in.', isSessionExpired: true);
    }

    final normalizedEmail = utarEmail.trim();
    if (normalizedEmail.isEmpty) {
      throw AuthException('Please enter your @1utar.my email.');
    }

    final resp = await ApiClient.instance.postPostLogin(
      'onboardViaEmail',
      <String, dynamic>{
        'cmntId': HiHiveConstants.utarCommunityId,
        'verify': verify,
        'email': normalizedEmail,
      },
      sessionId: session.sessionId,
    );

    final map = _ensureMap(resp);
    _assertSuccess(map, fallbackMsg: 'UTAR email onboarding failed');

    if (verify) {
      await fetchAndPersistUserProfile(
        sessionId: session.sessionId,
        fallbackEmail: session.email,
      );
    }

    return _extractMessage(map) ??
        (verify
            ? 'UTAR email verification completed.'
            : 'Verification email sent to $normalizedEmail.');
  }

  Map<String, dynamic> _ensureMap(Response<dynamic> resp) {
    final data = resp.data;
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.trim().startsWith('{')) {
      final decoded = jsonDecode(data);
      if (decoded is Map<String, dynamic>) return decoded;
    }
    throw AuthException(
      'Unexpected server response (${resp.statusCode ?? 'unknown'}).',
    );
  }

  void _assertSuccess(Map<String, dynamic> map, {required String fallbackMsg}) {
    final code = map['responseCode'];
    if (code == null) return;
    final ok = code == 1 ||
        code == '1' ||
        code == '00000' ||
        code == '00' ||
        code == 200 ||
        code == 9 ||
        code == 100 ||
        code == 101 ||
        code == 102 ||
        code == 103;
    if (!ok) {
      final msg = _extractMessage(map) ?? '$fallbackMsg (code: $code)';
      throw AuthException(
        msg,
        responseCode: code,
        isSessionExpired: code == 4 || code == '4',
      );
    }
  }

  String? _extractMessage(Map<String, dynamic> map) {
    for (final key in const ['responseMessage', 'errorMessage', 'message', 'msg', 'statusDesc']) {
      final val = map[key]?.toString().trim();
      if (val != null && val.isNotEmpty && val != 'null') return val;
    }
    return null;
  }

  String? _extractEmail(dynamic data) {
    if (data is Map) {
      for (final containerKey in const ['customerAddressBean', 'customerAddress']) {
        final sub = data[containerKey];
        if (sub is Map) {
          final email = sub['email']?.toString().trim();
          if (email != null && email.isNotEmpty && email != 'null') return email;
        }
      }
      final direct = data['email']?.toString().trim();
      if (direct != null && direct.isNotEmpty && direct != 'null') return direct;
    }
    return null;
  }
}
