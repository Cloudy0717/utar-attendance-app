import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import '../models/location_preset.dart';

/// Result of resolving coordinates for attendance submission.
class ResolvedLocation {
  const ResolvedLocation({
    required this.latitude,
    required this.longitude,
    this.preset,
  });

  final double latitude;
  final double longitude;
  final BlockLocationPreset? preset;

  bool get isFixedPreset => preset != null;

  String get scanHiveGpsCoords =>
      '$latitude${HiHiveConstants.scanHiveSeparator}$longitude';

  String get webViewLocationPipe => '$latitude|$longitude';
}

/// Manages switching between real device GPS and fixed UTAR Block coordinates.
/// Selection and user-added custom presets persist across app restarts.
class LocationService extends ChangeNotifier {
  LocationService._();
  static final LocationService instance = LocationService._();

  static const String _selectedPresetIdKey = 'utar_selected_location_preset_id_v1';
  static const String _customPresetsKey = 'utar_custom_location_presets_v1';

  String? _selectedPresetId;
  final List<BlockLocationPreset> _customPresets = <BlockLocationPreset>[];
  bool _loaded = false;
  Future<void>? _loadFuture;

  List<BlockLocationPreset> get presets => List<BlockLocationPreset>.unmodifiable(
        <BlockLocationPreset>[
          ...BlockLocationPreset.defaultPresets,
          ..._customPresets,
        ],
      );

  String? get selectedPresetId => _selectedPresetId;

  BlockLocationPreset? get selectedPreset {
    final targetId = _selectedPresetId;
    if (targetId == null || targetId.isEmpty) return null;
    for (final preset in presets) {
      if (preset.id == targetId) return preset;
    }
    return null;
  }

  bool get isFixedMode => selectedPreset != null;

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadFromPrefs();
  }

  Future<void> _loadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final customRaw = prefs.getString(_customPresetsKey);
      if (customRaw != null && customRaw.trim().isNotEmpty) {
        final decoded = jsonDecode(customRaw);
        if (decoded is List) {
          _customPresets
            ..clear()
            ..addAll(
              decoded
                  .whereType<Map>()
                  .map((e) => BlockLocationPreset.fromJson(
                      Map<String, dynamic>.from(e)))
                  .where((p) => p.id.isNotEmpty && p.label.isNotEmpty),
            );
        }
      }

      final savedId = prefs.getString(_selectedPresetIdKey)?.trim();
      if (savedId != null && savedId.isNotEmpty) {
        final exists = presets.any((p) => p.id == savedId);
        _selectedPresetId = exists ? savedId : null;
      }
      _loaded = true;
    } catch (_) {
      // Allow graceful in-memory usage if SharedPreferences fails in tests/host VM
      _loaded = true;
    } finally {
      _loadFuture = null;
    }
  }

  Future<void> selectRealGps() async {
    await ensureLoaded();
    if (_selectedPresetId == null) return;
    _selectedPresetId = null;
    notifyListeners();
    await _persistSelectedId();
  }

  Future<void> selectPreset(String presetId) async {
    await ensureLoaded();
    final exists = presets.any((p) => p.id == presetId);
    if (!exists) {
      throw ArgumentError('Unknown location preset id: $presetId');
    }
    if (_selectedPresetId == presetId) return;
    _selectedPresetId = presetId;
    notifyListeners();
    await _persistSelectedId();
  }

  Future<BlockLocationPreset> addCustomPreset({
    required String name,
    required double latitude,
    required double longitude,
    bool selectImmediately = true,
  }) async {
    await ensureLoaded();
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('Block name cannot be empty.');
    }
    if (!isValidLatitude(latitude) || !isValidLongitude(longitude)) {
      throw ArgumentError('Invalid latitude/longitude coordinates.');
    }

    final preset = BlockLocationPreset(
      id: 'custom_${DateTime.now().microsecondsSinceEpoch}',
      label: cleanName,
      shortLabel: cleanName,
      latitude: latitude,
      longitude: longitude,
      isCustom: true,
    );
    _customPresets.add(preset);
    if (selectImmediately) {
      _selectedPresetId = preset.id;
    }
    notifyListeners();
    await _persistCustomPresets();
    if (selectImmediately) {
      await _persistSelectedId();
    }
    return preset;
  }

  Future<void> removeCustomPreset(String presetId) async {
    await ensureLoaded();
    final beforeLen = _customPresets.length;
    _customPresets.removeWhere((p) => p.id == presetId && p.isCustom);
    if (_customPresets.length == beforeLen) return;

    final selectionCleared = _selectedPresetId == presetId;
    if (selectionCleared) {
      _selectedPresetId = null;
    }
    notifyListeners();
    await _persistCustomPresets();
    if (selectionCleared) {
      await _persistSelectedId();
    }
  }

  /// Resolves either the currently selected fixed Block coordinate or delegates to
  /// [fetchDevicePosition] when Real GPS mode is active.
  Future<ResolvedLocation> resolveLocation({
    required Future<({double latitude, double longitude})> Function()
        fetchDevicePosition,
  }) async {
    await ensureLoaded();
    final preset = selectedPreset;
    if (preset != null) {
      return ResolvedLocation(
        latitude: preset.latitude,
        longitude: preset.longitude,
        preset: preset,
      );
    }

    final live = await fetchDevicePosition();
    return ResolvedLocation(
      latitude: live.latitude,
      longitude: live.longitude,
    );
  }

  /// Parses `"4.340726, 101.142593"` (comma or whitespace separated) into lat/lng.
  static ({double latitude, double longitude})? tryParseCoordinatePair(
    String raw,
  ) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    final tokens = cleaned
        .split(RegExp(r'[\s,，;]+'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.length != 2) return null;
    final lat = double.tryParse(tokens[0]);
    final lng = double.tryParse(tokens[1]);
    if (lat == null || lng == null) return null;
    if (!isValidLatitude(lat) || !isValidLongitude(lng)) return null;
    return (latitude: lat, longitude: lng);
  }

  static bool isValidLatitude(double lat) =>
      lat.isFinite && lat >= -90.0 && lat <= 90.0;

  static bool isValidLongitude(double lng) =>
      lng.isFinite && lng >= -180.0 && lng <= 180.0;

  Future<void> _persistSelectedId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = _selectedPresetId;
      if (id == null || id.isEmpty) {
        await prefs.remove(_selectedPresetIdKey);
      } else {
        await prefs.setString(_selectedPresetIdKey, id);
      }
    } catch (_) {
      // Ignore persistence failures on unsupported test VMs
    }
  }

  Future<void> _persistCustomPresets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_customPresets.isEmpty) {
        await prefs.remove(_customPresetsKey);
      } else {
        await prefs.setString(
          _customPresetsKey,
          jsonEncode(_customPresets.map((e) => e.toJson()).toList()),
        );
      }
    } catch (_) {
      // Ignore persistence failures on unsupported test VMs
    }
  }

  @visibleForTesting
  void resetForTest() {
    _selectedPresetId = null;
    _customPresets.clear();
    _loaded = false;
    _loadFuture = null;
  }
}
