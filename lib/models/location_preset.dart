import '../core/constants.dart';

/// Represents a fixed campus Block GPS coordinate preset for UTAR attendance.
class BlockLocationPreset {
  const BlockLocationPreset({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.latitude,
    required this.longitude,
    this.isCustom = false,
  });

  final String id;
  final String label;
  final String shortLabel;
  final double latitude;
  final double longitude;
  final bool isCustom;

  /// Coordinates formatted for ScanHive `/QR` payload (`"$lat:*:$lng"`).
  String get scanHiveGpsCoords =>
      '$latitude${HiHiveConstants.scanHiveSeparator}$longitude';

  /// Coordinates formatted for WebPlugIn `FIELDTYPE '11'` (`"$lat|$lng"`).
  String get webViewLocationPipe => '$latitude|$longitude';

  /// Human-readable `"lat, lng"` string.
  String get formattedCoordinates => '$latitude, $longitude';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'label': label,
        'shortLabel': shortLabel,
        'latitude': latitude,
        'longitude': longitude,
        'isCustom': isCustom,
      };

  factory BlockLocationPreset.fromJson(Map<String, dynamic> json) {
    final label = (json['label'] ?? '').toString().trim();
    final shortLabel = (json['shortLabel'] ?? label).toString().trim();
    return BlockLocationPreset(
      id: (json['id'] ?? '').toString().trim(),
      label: label,
      shortLabel: shortLabel.isNotEmpty ? shortLabel : label,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      isCustom: (json['isCustom'] as bool?) ?? true,
    );
  }

  /// Built-in UTAR Kampar Block coordinates (extensible for future blocks).
  static const List<BlockLocationPreset> defaultPresets = <BlockLocationPreset>[
    BlockLocationPreset(
      id: 'h',
      label: 'Block H',
      shortLabel: 'H',
      latitude: 4.340726,
      longitude: 101.142593,
    ),
    BlockLocationPreset(
      id: 'ddk1',
      label: 'Block D',
      shortLabel: 'D',
      latitude: 4.337806,
      longitude: 101.143141,
    ),
    BlockLocationPreset(
      id: 'ldk',
      label: 'Block L',
      shortLabel: 'L',
      latitude: 4.341809,
      longitude: 101.14005,
    ),
    BlockLocationPreset(
      id: 'n',
      label: 'Block N',
      shortLabel: 'N',
      latitude: 4.338666,
      longitude: 101.136786,
    ),
  ];
}
