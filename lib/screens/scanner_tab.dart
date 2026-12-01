import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/attendance_record.dart';
import '../services/attendance_service.dart';
import '../services/qr_parser.dart';
import 'result_dialog.dart';

class ScannerTab extends StatefulWidget {
  const ScannerTab({
    super.key,
    this.returnRawQrOnly = false,
  });

  /// When `true` (used by WebPlugIn FIELDTYPE '6'/'12'), pops back with the raw QR string
  /// instead of directly calling HiHive `/QR`.
  final bool returnRawQrOnly;

  @override
  State<ScannerTab> createState() => _ScannerTabState();
}

class _ScannerTabState extends State<ScannerTab> with WidgetsBindingObserver {
  late final MobileScannerController _scannerController;
  final ImagePicker _imagePicker = ImagePicker();

  bool _isProcessing = false;
  bool _torchOn = false;
  bool _cameraPermissionChecked = false;
  bool _hasCameraPermission = true;
  bool _refreshingGps = false;
  String _gpsStatusLabel = '使用设备当前真实定位 (Use current location)';
  String? _lastScannedRaw;
  DateTime? _lastScannedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scannerController = MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.normal,
      detectionTimeoutMs: 450,
    );
    _checkPermission();
    if (!widget.returnRawQrOnly) {
      _refreshGpsStatus(requestPerm: false);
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
    var status = await Permission.camera.status;
    if (!status.isGranted) {
      status = await Permission.camera.request();
    }
    if (!mounted) return;
    setState(() {
      _hasCameraPermission = status.isGranted;
      _cameraPermissionChecked = true;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      _checkPermission();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scannerController.dispose();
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
      if (result.isOfflineQueued) {
        await AttendanceResultSheet.showOfflineQueued(context, result.queuedItem!);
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
                    else
                      MobileScanner(
                        controller: _scannerController,
                        onDetect: (capture) {
                          for (final barcode in capture.barcodes) {
                            final raw = barcode.rawValue;
                            if (raw != null && raw.trim().isNotEmpty) {
                              _handleRawQr(raw, AttendanceSource.camera);
                              break;
                            }
                          }
                        },
                      ),
                    if (_hasCameraPermission) _buildViewfinderOverlay(),
                    if (_hasCameraPermission)
                      Positioned(
                        top: 12,
                        right: 12,
                        child: Row(
                          children: [
                            _circleCameraAction(
                              icon: _torchOn
                                  ? Icons.flash_on_rounded
                                  : Icons.flash_off_rounded,
                              onPressed: () async {
                                await _scannerController.toggleTorch();
                                if (mounted) setState(() => _torchOn = !_torchOn);
                              },
                            ),
                            const SizedBox(width: 8),
                            _circleCameraAction(
                              icon: Icons.cameraswitch_rounded,
                              onPressed: () => _scannerController.switchCamera(),
                            ),
                          ],
                        ),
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
          if (!widget.returnRawQrOnly) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.my_location_rounded,
                      size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _gpsStatusLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed:
                        _refreshingGps ? null : () => _refreshGpsStatus(),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: _refreshingGps
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('刷新定位'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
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
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam_off_rounded, color: Colors.white70, size: 48),
            const SizedBox(height: 12),
            const Text(
              'Camera permission is needed to scan QR codes directly.\nYou can still use "Scan From Gallery" below.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13.5),
            ),
            const SizedBox(height: 14),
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

  Widget _circleCameraAction({
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }
}
