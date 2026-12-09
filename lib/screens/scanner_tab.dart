import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/attendance_record.dart';
import '../services/attendance_service.dart';
import '../services/location_service.dart';
import '../services/qr_parser.dart';
import '../widgets/block_location_selector.dart';
import 'result_dialog.dart';

class ScannerTab extends StatefulWidget {
  const ScannerTab({
    super.key,
    this.returnRawQrOnly = false,
    this.isTabActive = true,
    this.initialCameraEnabled = true,
    this.cameraPermissionOverrideForTest,
    this.disablePlatformScannerForTest = false,
    this.onCameraStateChangedForTest,
    this.onZoomChangedForTest,
  });

  /// When `true` (used by WebPlugIn FIELDTYPE '6'/'12'), pops back with the raw QR string
  /// instead of directly calling HiHive `/QR`.
  final bool returnRawQrOnly;

  /// Controlled by [HomeShell] so the camera automatically stops when the user
  /// switches to another tab (e.g. Generator, History, Attendance) or pushes a route.
  final bool isTabActive;

  /// Initial state of the manual camera toggle.
  final bool initialCameraEnabled;

  @visibleForTesting
  final bool? cameraPermissionOverrideForTest;

  @visibleForTesting
  final bool disablePlatformScannerForTest;

  @visibleForTesting
  final ValueChanged<bool>? onCameraStateChangedForTest;

  @visibleForTesting
  final ValueChanged<double>? onZoomChangedForTest;

  @override
  State<ScannerTab> createState() => _ScannerTabState();
}

class _ScannerTabState extends State<ScannerTab> with WidgetsBindingObserver {
  late final MobileScannerController _scannerController;
  final ImagePicker _imagePicker = ImagePicker();

  bool _isProcessing = false;
  bool _torchOn = false;
  double _zoomScale = 0.0;
  double _zoomScaleAtStart = 0.0;
  late bool _cameraEnabled = widget.initialCameraEnabled;
  bool _isAppForeground = true;
  bool _cameraPermissionChecked = false;
  bool _hasCameraPermission = true;
  bool _lastShouldRun = false;
  Future<void> _cameraOpQueue = Future<void>.value();
  bool _refreshingGps = false;
  String _gpsStatusLabel = '使用设备当前真实定位 (Use current location)';
  String? _lastScannedRaw;
  DateTime? _lastScannedAt;

  bool get _shouldCameraRun =>
      _cameraEnabled &&
      widget.isTabActive &&
      _isAppForeground &&
      _cameraPermissionChecked &&
      _hasCameraPermission;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scannerController = MobileScannerController(
      autoStart: false,
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.normal,
      detectionTimeoutMs: 450,
    );
    _checkPermission();
    _initLocationMode();
  }

  @override
  void didUpdateWidget(covariant ScannerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isTabActive != widget.isTabActive) {
      _scheduleCameraSync();
    }
  }

  Future<void> _initLocationMode() async {
    await LocationService.instance.ensureLoaded();
    if (!mounted) return;
    if (!widget.returnRawQrOnly && !LocationService.instance.isFixedMode) {
      await _refreshGpsStatus(requestPerm: false);
    }
  }

  Future<void> _refreshGpsStatus({bool requestPerm = true}) async {
    if (_refreshingGps || !mounted) return;
    setState(() => _refreshingGps = true);
    final probe = await AttendanceService.instance.probeDeviceGps(
      requestPermissionIfDenied: requestPerm,
    );
    if (!mounted) return;
    setState(() {
      _refreshingGps = false;
      _gpsStatusLabel = probe.statusLabel;
    });
  }

  Future<void> _checkPermission() async {
    if (widget.cameraPermissionOverrideForTest != null) {
      if (!mounted) return;
      setState(() {
        _hasCameraPermission = widget.cameraPermissionOverrideForTest!;
        _cameraPermissionChecked = true;
      });
      _scheduleCameraSync();
      return;
    }
    var status = await Permission.camera.status;
    if (!status.isGranted) {
      status = await Permission.camera.request();
    }
    if (!mounted) return;
    setState(() {
      _hasCameraPermission = status.isGranted;
      _cameraPermissionChecked = true;
    });
    _scheduleCameraSync();
  }

  void _scheduleCameraSync() {
    final shouldRun = _shouldCameraRun;
    if (shouldRun != _lastShouldRun) {
      _lastShouldRun = shouldRun;
      widget.onCameraStateChangedForTest?.call(shouldRun);
    }
    if (!shouldRun && (_torchOn || _zoomScale != 0.0)) {
      final zoomReset = _zoomScale != 0.0;
      setState(() {
        _torchOn = false;
        _zoomScale = 0.0;
        _zoomScaleAtStart = 0.0;
      });
      if (zoomReset) {
        widget.onZoomChangedForTest?.call(0.0);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _enqueueCameraSync();
    });
  }

  void _enqueueCameraSync() {
    if (widget.disablePlatformScannerForTest) return;
    _cameraOpQueue = _cameraOpQueue.then((_) async {
      if (!mounted) return;
      final targetRun = _shouldCameraRun;
      try {
        if (targetRun) {
          if (!_scannerController.value.isRunning &&
              !_scannerController.value.isStarting) {
            await _scannerController.start();
            if (_zoomScale != 0.0) {
              await _scannerController.setZoomScale(_zoomScale);
            }
          }
        } else {
          if (_scannerController.value.isRunning) {
            await _scannerController.setZoomScale(0.0);
            await _scannerController.stop();
          }
        }
      } catch (_) {
        // Ignore platform exceptions in headless/test environments or transient lifecycle states.
      }
    });
  }

  Future<void> _applyZoomScale(double nextScale) async {
    final clamped = nextScale.clamp(0.0, 1.0).toDouble();
    if (clamped == _zoomScale) return;
    if (mounted) {
      setState(() => _zoomScale = clamped);
    }
    widget.onZoomChangedForTest?.call(clamped);
    if (!widget.disablePlatformScannerForTest &&
        _scannerController.value.isRunning) {
      try {
        await _scannerController.setZoomScale(clamped);
      } catch (_) {
        // Ignore transient camera zoom errors while camera is switching or stopping.
      }
    }
  }

  void _toggleManualCamera() {
    setState(() => _cameraEnabled = !_cameraEnabled);
    _scheduleCameraSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final foreground = state == AppLifecycleState.resumed;
    if (_isAppForeground != foreground) {
      _isAppForeground = foreground;
      _scheduleCameraSync();
    }
    if (foreground) {
      _checkPermission();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_scannerController.dispose());
    super.dispose();
  }

  Future<void> _handleRawQr(String rawValue, AttendanceSource source) async {
    final trimmed = rawValue.trim();
    if (trimmed.isEmpty || _isProcessing) return;

    // Prevent accidental rapid double-trigger of same frame within 3 seconds
    final now = DateTime.now();
    if (source == AttendanceSource.camera &&
        _lastScannedRaw == trimmed &&
        _lastScannedAt != null &&
        now.difference(_lastScannedAt!).inSeconds < 3) {
      return;
    }

    if (widget.returnRawQrOnly) {
      if (!QrParser.isSupportedPrefix(trimmed) && !trimmed.contains(':*:')) {
        _showSnack('Unrecognized attendance QR format');
        return;
      }
      Navigator.of(context).pop(trimmed);
      return;
    }

    setState(() {
      _isProcessing = true;
      _lastScannedRaw = trimmed;
      _lastScannedAt = now;
    });

    try {
      final result = await AttendanceService.instance.processQrCode(
        rawQr: trimmed,
        source: source,
      );
      if (!mounted) return;
      if (result.isOfflineQueued && result.queuedItem != null) {
        await AttendanceResultSheet.showOfflineQueued(
          context,
          result.queuedItem!,
        );
      } else if (result.receipt != null) {
        await AttendanceResultSheet.showReceipt(context, result.receipt!);
      }
    } catch (e) {
      if (!mounted) return;
      _showSnack(e.toString());
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _scanFromGallery() async {
    if (_isProcessing) return;
    try {
      final picked = await _imagePicker.pickImage(source: ImageSource.gallery);
      if (picked == null) return;

      setState(() => _isProcessing = true);
      final capture = await _scannerController.analyzeImage(
        picked.path,
        formats: const [BarcodeFormat.qrCode],
      );
      if (!mounted) return;

      final barcodes = capture?.barcodes ?? const <Barcode>[];
      final raw = barcodes
          .map((b) => b.rawValue ?? '')
          .firstWhere((v) => v.trim().isNotEmpty, orElse: () => '');

      setState(() => _isProcessing = false);

      if (raw.isEmpty) {
        _showSnack('No QR code found in the selected screenshot.');
        return;
      }

      await _handleRawQr(raw, AttendanceSource.gallery);
    } catch (e) {
      if (mounted) {
        setState(() => _isProcessing = false);
        _showSnack('Failed to read image: $e');
      }
    }
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Container(
                color: Colors.black,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (!_cameraPermissionChecked)
                      const Center(child: CircularProgressIndicator())
                    else if (!_hasCameraPermission)
                      _buildPermissionPlaceholder()
                    else ...[
                      LayoutBuilder(
                        builder: (context, constraints) {
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onScaleStart: (_) {
                              if (!_shouldCameraRun) return;
                              _zoomScaleAtStart = _zoomScale;
                            },
                            onScaleUpdate: (details) {
                              if (!_shouldCameraRun) return;
                              if (details.pointerCount < 2 &&
                                  (details.scale - 1.0).abs() < 0.01) {
                                return;
                              }
                              if (details.scale <= 0) return;
                              final delta =
                                  (math.log(details.scale) / math.ln2) * 0.35;
                              unawaited(
                                _applyZoomScale(_zoomScaleAtStart + delta),
                              );
                            },
                            onTapUp: (details) {
                              if (!_shouldCameraRun ||
                                  widget.disablePlatformScannerForTest ||
                                  !_scannerController.value.isRunning) {
                                return;
                              }
                              final size = constraints.biggest;
                              if (size.width <= 0 || size.height <= 0) return;
                              final normalized = Offset(
                                (details.localPosition.dx / size.width)
                                    .clamp(0.0, 1.0),
                                (details.localPosition.dy / size.height)
                                    .clamp(0.0, 1.0),
                              );
                              unawaited(
                                _scannerController
                                    .setFocusPoint(normalized)
                                    .catchError((_) {}),
                              );
                            },
                            child: widget.disablePlatformScannerForTest
                                ? const ColoredBox(color: Colors.black)
                                : MobileScanner(
                                    controller: _scannerController,
                                    onDetect: (capture) {
                                      if (!_shouldCameraRun) return;
                                      for (final barcode in capture.barcodes) {
                                        final raw = barcode.rawValue;
                                        if (raw != null &&
                                            raw.trim().isNotEmpty) {
                                          _handleRawQr(
                                            raw,
                                            AttendanceSource.camera,
                                          );
                                          break;
                                        }
                                      }
                                    },
                                  ),
                          );
                        },
                      ),
                      if (!_cameraEnabled)
                        _buildCameraOffPlaceholder()
                      else if (!widget.isTabActive || !_isAppForeground)
                        _buildCameraPausedPlaceholder(),
                    ],
                    if (_hasCameraPermission && _shouldCameraRun)
                      _buildViewfinderOverlay(),
                    if (_hasCameraPermission)
                      Positioned(
                        top: 12,
                        right: 12,
                        child: Row(
                          children: [
                            if (_shouldCameraRun) ...[
                              _circleCameraAction(
                                icon: _torchOn
                                    ? Icons.flash_on_rounded
                                    : Icons.flash_off_rounded,
                                tooltip: _torchOn ? '关闭闪光灯' : '开启闪光灯',
                                onPressed: () async {
                                  await _scannerController.toggleTorch();
                                  if (mounted) {
                                    setState(() => _torchOn = !_torchOn);
                                  }
                                },
                              ),
                              const SizedBox(width: 8),
                              _circleCameraAction(
                                icon: Icons.cameraswitch_rounded,
                                tooltip: '切换前后摄像头',
                                onPressed: () async {
                                  await _scannerController.switchCamera();
                                  await _applyZoomScale(0.0);
                                },
                              ),
                              const SizedBox(width: 8),
                            ],
                            _circleCameraAction(
                              icon: _cameraEnabled
                                  ? Icons.videocam_rounded
                                  : Icons.videocam_off_rounded,
                              tooltip: _cameraEnabled ? '关闭摄像头' : '开启摄像头',
                              backgroundColor: _cameraEnabled
                                  ? Colors.black54
                                  : Colors.red.shade700,
                              onPressed: _toggleManualCamera,
                            ),
                          ],
                        ),
                      ),
                    if (_hasCameraPermission && _shouldCameraRun)
                      Positioned(
                        bottom: 10,
                        left: 12,
                        right: 12,
                        child: _buildZoomControls(),
                      ),
                    if (_isProcessing)
                      Container(
                        color: Colors.black54,
                        child: const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(color: Colors.amber),
                              SizedBox(height: 14),
                              Text(
                                'Submitting UTAR Attendance...',
                                style: TextStyle(color: Colors.white, fontSize: 15),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          BlockLocationSelector(
            gpsStatusLabel: _gpsStatusLabel,
            refreshingGps: _refreshingGps,
            onRefreshGps: _refreshingGps ? null : () => _refreshGpsStatus(),
            onSwitchToRealGps: () => _refreshGpsStatus(requestPerm: false),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _isProcessing ? null : _scanFromGallery,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('从相册选图扫码 (Scan From Gallery)'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.returnRawQrOnly
                ? 'Point at your lecturer\'s QR code or pick a screenshot.'
                : 'Supports UTAR Q01 (Class), E01 (Event), LQR · Auto-queues when offline.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionPlaceholder() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam_off_rounded, color: Colors.white70, size: 44),
            const SizedBox(height: 10),
            const Text(
              'Camera permission is needed to scan QR codes directly.\nYou can still use "Scan From Gallery" below.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13.5),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () async {
                final status = await Permission.camera.request();
                if (!status.isGranted) {
                  await openAppSettings();
                }
                await _checkPermission();
              },
              child: const Text('Grant Camera Permission'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraOffPlaceholder() {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.videocam_off_rounded,
                color: Colors.white70,
                size: 44,
              ),
              const SizedBox(height: 10),
              const Text(
                '摄像头已关闭',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                '已停止相机取景与耗电；下方仍可「从相册选图扫码」。',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: _toggleManualCamera,
                icon: const Icon(Icons.videocam_rounded),
                label: const Text('开启摄像头'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraPausedPlaceholder() {
    return const ColoredBox(
      color: Colors.black,
      child: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.pause_circle_outline_rounded,
                  color: Colors.white54, size: 44),
              SizedBox(height: 8),
              Text(
                '切离扫码页，摄像头已自动暂停',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildViewfinderOverlay() {
    return IgnorePointer(
      child: Center(
        child: Container(
          width: 230,
          height: 230,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFFFD54F), width: 2.5),
            borderRadius: BorderRadius.circular(18),
          ),
        ),
      ),
    );
  }

  Widget _buildZoomControls() {
    final zoomPercent = '${(_zoomScale * 100).round()}%';
    return Material(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            IconButton(
              tooltip: '缩小',
              color: Colors.white,
              disabledColor: Colors.white38,
              onPressed: _zoomScale <= 0.0
                  ? null
                  : () => _applyZoomScale(_zoomScale - 0.1),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: const Icon(Icons.zoom_out_rounded, size: 19),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 13,
                  ),
                  activeTrackColor: const Color(0xFFFFD54F),
                  inactiveTrackColor: Colors.white30,
                  thumbColor: const Color(0xFFFFD54F),
                ),
                child: Slider(
                  value: _zoomScale,
                  min: 0.0,
                  max: 1.0,
                  onChanged: (v) => _applyZoomScale(v),
                ),
              ),
            ),
            IconButton(
              tooltip: '放大',
              color: Colors.white,
              disabledColor: Colors.white38,
              onPressed: _zoomScale >= 1.0
                  ? null
                  : () => _applyZoomScale(_zoomScale + 0.1),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: const Icon(Icons.zoom_in_rounded, size: 19),
            ),
            Tooltip(
              message: '重置缩放',
              child: InkWell(
                onTap: _zoomScale == 0.0 ? null : () => _applyZoomScale(0.0),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    zoomPercent,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _circleCameraAction({
    required IconData icon,
    required VoidCallback onPressed,
    String? tooltip,
    Color backgroundColor = Colors.black54,
  }) {
    return Material(
      color: backgroundColor,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }
}
