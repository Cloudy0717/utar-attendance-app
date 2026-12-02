import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:utar_attendance_app/models/location_preset.dart';
import 'package:utar_attendance_app/services/attendance_service.dart';
import 'package:utar_attendance_app/services/location_service.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocationService.instance.resetForTest();
  });

  group('BlockLocationPreset & LocationService', () {
    test('includes exact default presets for H, D, L, N', () async {
      await LocationService.instance.ensureLoaded();
      final presets = LocationService.instance.presets;
      expect(presets.map((p) => p.id).toList(), ['h', 'ddk1', 'ldk', 'n']);
      expect(presets.map((p) => p.shortLabel).toList(), ['H', 'D', 'L', 'N']);

      final byId = {for (final p in presets) p.id: p};
      expect(byId['h']!.latitude, 4.340726);
      expect(byId['h']!.longitude, 101.142593);
      expect(byId['h']!.scanHiveGpsCoords, '4.340726:*:101.142593');
      expect(byId['h']!.webViewLocationPipe, '4.340726|101.142593');

      expect(byId['ddk1']!.latitude, 4.337806);
      expect(byId['ddk1']!.longitude, 101.143141);

      expect(byId['ldk']!.latitude, 4.341809);
      expect(byId['ldk']!.longitude, 101.14005);

      expect(byId['n']!.latitude, 4.338666);
      expect(byId['n']!.longitude, 101.136786);
    });

    test('switches presets, persists selection, and bypasses device GPS', () async {
      await LocationService.instance.ensureLoaded();
      expect(LocationService.instance.isFixedMode, isFalse);

      await LocationService.instance.selectPreset('ldk');
      expect(LocationService.instance.isFixedMode, isTrue);
      expect(LocationService.instance.selectedPreset?.id, 'ldk');

      var deviceGpsCalled = false;
      final resolved = await LocationService.instance.resolveLocation(
        fetchDevicePosition: () async {
          deviceGpsCalled = true;
          return (latitude: 1.0, longitude: 2.0);
        },
      );
      expect(deviceGpsCalled, isFalse);
      expect(resolved.isFixedPreset, isTrue);
      expect(resolved.latitude, 4.341809);
      expect(resolved.longitude, 101.14005);
      expect(resolved.scanHiveGpsCoords, '4.341809:*:101.14005');
      expect(resolved.webViewLocationPipe, '4.341809|101.14005');

      // AttendanceService also resolves the active fixed Block directly
      final viaAttendance =
          await AttendanceService.instance.resolveSubmissionLocation();
      expect(viaAttendance.latitude, 4.341809);
      expect(viaAttendance.longitude, 101.14005);

      // Simulating app restart keeps the selected Block
      LocationService.instance.resetForTest();
      await LocationService.instance.ensureLoaded();
      expect(LocationService.instance.selectedPreset?.id, 'ldk');

      // Switching back to real GPS delegates to fetchDevicePosition
      await LocationService.instance.selectRealGps();
      expect(LocationService.instance.isFixedMode, isFalse);
      final live = await LocationService.instance.resolveLocation(
        fetchDevicePosition: () async {
          deviceGpsCalled = true;
          return (latitude: 4.3399, longitude: 101.1411);
        },
      );
      expect(deviceGpsCalled, isTrue);
      expect(live.isFixedPreset, isFalse);
      expect(live.latitude, 4.3399);
      expect(live.longitude, 101.1411);
    });

    test('adds, persists, and removes custom Block coordinates', () async {
      await LocationService.instance.ensureLoaded();
      final custom = await LocationService.instance.addCustomPreset(
        name: 'F',
        latitude: 4.3395,
        longitude: 101.1391,
      );
      expect(custom.isCustom, isTrue);
      expect(LocationService.instance.selectedPreset?.id, custom.id);
      expect(LocationService.instance.presets.length, 5);

      LocationService.instance.resetForTest();
      await LocationService.instance.ensureLoaded();
      expect(LocationService.instance.presets.length, 5);
      expect(LocationService.instance.selectedPreset?.label, 'F');

      await LocationService.instance.removeCustomPreset(custom.id);
      expect(LocationService.instance.presets.length, 4);
      expect(LocationService.instance.isFixedMode, isFalse);
    });

    test('tryParseCoordinatePair parses comma/space pairs and rejects invalid input', () {
      final p1 = LocationService.tryParseCoordinatePair('4.340726, 101.142593');
      expect(p1?.latitude, 4.340726);
      expect(p1?.longitude, 101.142593);

      final p2 = LocationService.tryParseCoordinatePair('4.338666，101.136786');
      expect(p2?.latitude, 4.338666);
      expect(p2?.longitude, 101.136786);

      final p3 = LocationService.tryParseCoordinatePair('4.341809 101.14005');
      expect(p3?.latitude, 4.341809);
      expect(p3?.longitude, 101.14005);

      expect(LocationService.tryParseCoordinatePair(''), isNull);
      expect(LocationService.tryParseCoordinatePair('4.34'), isNull);
      expect(LocationService.tryParseCoordinatePair('95.0, 101.14'), isNull);
      expect(LocationService.tryParseCoordinatePair('4.34, 190.0'), isNull);
      expect(LocationService.tryParseCoordinatePair('abc, def'), isNull);
    });

    test('Built-in presets serialize cleanly', () {
      for (final preset in BlockLocationPreset.defaultPresets) {
        final decoded = BlockLocationPreset.fromJson(preset.toJson());
        expect(decoded.id, preset.id);
        expect(decoded.latitude, preset.latitude);
        expect(decoded.longitude, preset.longitude);
      }
    });
  });
}
