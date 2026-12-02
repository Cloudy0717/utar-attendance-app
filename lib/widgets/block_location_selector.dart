import 'package:flutter/material.dart';

import '../models/location_preset.dart';
import '../services/attendance_service.dart';
import '../services/location_service.dart';

typedef FetchCurrentCoordsCallback =
    Future<({double latitude, double longitude, String? error})> Function();

/// Compact card allowing instant switching between Real Device GPS
/// and fixed UTAR campus Block coordinates.
class BlockLocationSelector extends StatelessWidget {
  const BlockLocationSelector({
    super.key,
    required this.gpsStatusLabel,
    required this.refreshingGps,
    this.onRefreshGps,
    this.onSwitchToRealGps,
    this.onFetchCurrentCoords,
  });

  final String gpsStatusLabel;
  final bool refreshingGps;
  final VoidCallback? onRefreshGps;
  final VoidCallback? onSwitchToRealGps;
  final FetchCurrentCoordsCallback? onFetchCurrentCoords;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: LocationService.instance,
      builder: (context, _) {
        final service = LocationService.instance;
        final activePreset = service.selectedPreset;
        final isFixed = activePreset != null;

        final bgColor = isFixed
            ? const Color(0xFFFFF8E1)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.55);
        final borderColor = isFixed
            ? const Color(0xFFFFD54F)
            : scheme.outlineVariant.withValues(alpha: 0.5);
        final iconColor = isFixed ? const Color(0xFF9E6B00) : scheme.primary;
        final statusText = isFixed
            ? '固定坐标 · ${activePreset.label} (${activePreset.formattedCoordinates})'
            : gpsStatusLabel;

        return Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    isFixed
                        ? Icons.location_on_rounded
                        : Icons.my_location_rounded,
                    size: 18,
                    color: iconColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      statusText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isFixed ? FontWeight.w600 : FontWeight.w500,
                        color: isFixed
                            ? const Color(0xFF5D4037)
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (!isFixed)
                    TextButton(
                      onPressed: refreshingGps ? null : onRefreshGps,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: refreshingGps
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('刷新定位'),
                    )
                  else
                    TextButton(
                      onPressed: () async {
                        await service.selectRealGps();
                        onSwitchToRealGps?.call();
                      },
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text('切回实时'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('实时定位'),
                      selected: !isFixed,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (selected) async {
                        if (!selected || !isFixed) return;
                        await service.selectRealGps();
                        onSwitchToRealGps?.call();
                      },
                    ),
                    const SizedBox(width: 6),
                    for (final preset in service.presets) ...[
                      if (preset.isCustom)
                        InputChip(
                          label: Text(preset.shortLabel),
                          selected: activePreset?.id == preset.id,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onSelected: (_) => service.selectPreset(preset.id),
                          onDeleted: () =>
                              _confirmDeleteCustomPreset(context, preset),
                          deleteButtonTooltipMessage: '删除自定义坐标',
                        )
                      else
                        ChoiceChip(
                          label: Text(preset.shortLabel),
                          selected: activePreset?.id == preset.id,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onSelected: (selected) {
                            if (selected) {
                              service.selectPreset(preset.id);
                            } else {
                              service.selectRealGps();
                              onSwitchToRealGps?.call();
                            }
                          },
                        ),
                      const SizedBox(width: 6),
                    ],
                    ActionChip(
                      avatar: const Icon(
                        Icons.add_location_alt_outlined,
                        size: 16,
                      ),
                      label: const Text('添加'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onPressed: () => _showAddCustomDialog(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showAddCustomDialog(BuildContext context) async {
    final addedLabel = await showDialog<String>(
      context: context,
      builder: (_) => _AddCustomBlockDialog(
        onFetchCurrentCoords: onFetchCurrentCoords ?? _defaultFetchCurrentCoords,
      ),
    );
    if (addedLabel != null && addedLabel.isNotEmpty && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('已切换到 $addedLabel')),
        );
    }
  }

  Future<({double latitude, double longitude, String? error})>
      _defaultFetchCurrentCoords() async {
    final probe = await AttendanceService.instance.probeDeviceGps(
      requestPermissionIfDenied: true,
    );
    final pos = probe.position;
    if (pos == null) {
      return (latitude: 0.0, longitude: 0.0, error: probe.statusLabel);
    }
    return (latitude: pos.latitude, longitude: pos.longitude, error: null);
  }

  Future<void> _confirmDeleteCustomPreset(
    BuildContext context,
    BlockLocationPreset preset,
  ) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除自定义坐标？'),
        content: Text(
          '移除 ${preset.label} (${preset.formattedCoordinates})？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (yes == true) {
      final wasActive = LocationService.instance.selectedPresetId == preset.id;
      await LocationService.instance.removeCustomPreset(preset.id);
      if (wasActive) {
        onSwitchToRealGps?.call();
      }
    }
  }
}

class _AddCustomBlockDialog extends StatefulWidget {
  const _AddCustomBlockDialog({required this.onFetchCurrentCoords});

  final FetchCurrentCoordsCallback onFetchCurrentCoords;

  @override
  State<_AddCustomBlockDialog> createState() => _AddCustomBlockDialogState();
}

class _AddCustomBlockDialogState extends State<_AddCustomBlockDialog> {
  final _nameCtrl = TextEditingController();
  final _coordsCtrl = TextEditingController();
  String? _errorMsg;
  bool _saving = false;
  bool _fetchingGps = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _coordsCtrl.dispose();
    super.dispose();
  }

  Future<void> _fillCurrentCoords() async {
    if (_fetchingGps || _saving) return;
    setState(() {
      _fetchingGps = true;
      _errorMsg = null;
    });
    try {
      final result = await widget.onFetchCurrentCoords();
      if (!mounted) return;
      if (result.error != null) {
        setState(() => _errorMsg = result.error);
        return;
      }
      _coordsCtrl.text =
          '${result.latitude.toStringAsFixed(6)}, ${result.longitude.toStringAsFixed(6)}';
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = '获取当前坐标失败: $e');
    } finally {
      if (mounted) {
        setState(() => _fetchingGps = false);
      }
    }
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    final parsed = LocationService.tryParseCoordinatePair(_coordsCtrl.text);
    if (name.isEmpty) {
      setState(() => _errorMsg = '请输入 Block 名称');
      return;
    }
    if (parsed == null) {
      setState(() => _errorMsg = '请输入有效坐标，格式如: 4.340726, 101.142593');
      return;
    }
    setState(() {
      _saving = true;
      _errorMsg = null;
    });
    final created = await LocationService.instance.addCustomPreset(
      name: name,
      latitude: parsed.latitude,
      longitude: parsed.longitude,
    );
    if (mounted) {
      Navigator.of(context).pop(created.label);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('添加固定 Block 坐标'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _nameCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Block 名称',
              hintText: '例如: F / Block F',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: TextField(
                  controller: _coordsCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '坐标 (纬度, 经度)',
                    hintText: '例如: 4.340726, 101.142593',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: '填写当前坐标',
                child: FilledButton.tonal(
                  onPressed: (_fetchingGps || _saving)
                      ? null
                      : _fillCurrentCoords,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(56, 56),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _fetchingGps
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.my_location_rounded, size: 18),
                            SizedBox(height: 2),
                            Text(
                              '当前',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
          if (_errorMsg != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorMsg!,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: const Text('保存并切换'),
        ),
      ],
    );
  }
}
