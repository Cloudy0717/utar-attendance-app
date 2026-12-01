import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Holds Android device identifiers matching HiHive's react-native-device-info payload.
class DeviceInfoData {
  const DeviceInfoData({
    required this.deviceId,
    required this.osVersion,
    required this.deviceModel,
  });

  final String deviceId;
  final String osVersion;
  final String deviceModel;
}

class DeviceService {
  DeviceService._();
  static final DeviceService instance = DeviceService._();

  static const MethodChannel _channel = MethodChannel('com.utar.attendance/native');
  static const String _fallbackDeviceIdKey = 'utar_fallback_device_id';

  DeviceInfoData? _cached;

  Future<DeviceInfoData> getDeviceInfo() async {
    if (_cached != null) return _cached!;

    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('getDeviceInfo');
      if (result != null) {
        final rawId = (result['deviceId'] as String?)?.trim() ?? '';
        final deviceId = rawId.isNotEmpty ? rawId : await _getOrCreateFallbackId();
        _cached = DeviceInfoData(
          deviceId: deviceId,
          osVersion: ((result['osVersion'] as String?) ?? '').trim().isNotEmpty
              ? (result['osVersion'] as String).trim()
              : Platform.operatingSystemVersion,
          deviceModel: ((result['deviceModel'] as String?) ?? '').trim().isNotEmpty
              ? (result['deviceModel'] as String).trim()
              : 'Android',
        );
        return _cached!;
      }
    } on MissingPluginException {
      // Running in unit test / non-Android host VM
    } catch (_) {
      // Fallback below
    }

    final fallbackId = await _getOrCreateFallbackId();
    _cached = DeviceInfoData(
      deviceId: fallbackId,
      osVersion: Platform.operatingSystemVersion,
      deviceModel: 'Android',
    );
    return _cached!;
  }

  Future<String> _getOrCreateFallbackId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_fallbackDeviceIdKey);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final generated = DateTime.now().microsecondsSinceEpoch.toRadixString(16).padLeft(16, '0');
    await prefs.setString(_fallbackDeviceIdKey, generated);
    return generated;
  }
}
