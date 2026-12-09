import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/default_qr_logo.dart';
import '../models/attendance_record.dart';
import '../models/qr_vault_item.dart';
import '../services/attendance_service.dart';
import '../services/location_service.dart';
import '../services/qr_codec.dart';
import '../services/qr_parser.dart';
import '../services/qr_probe_service.dart';
import '../services/storage_service.dart';
import '../widgets/qr_vault_panel.dart';
import 'result_dialog.dart';

typedef ProbePlaintextCallback = Future<QrProbeResult> Function({
  required String plaintext,
  required int offset,
  required String lat,
  required String lon,
  required String status,
  required int timeoutMs,
});

enum _SequenceRule { plus1, direct }

enum _ProbeResultFilter { all, ok, closed, other }

class _GeneratedQrEntry {
  const _GeneratedQrEntry({
    required this.index,
    required this.offset,
    required this.serialId,
    required this.plaintext,
    required this.ciphertext,
    required this.qrType,
    required this.courseCode,
    required this.classType,
    required this.qrDatetime,
  });

  final int index;
  final int offset;
  final String serialId;
  final String plaintext;
  final String ciphertext;
  final String qrType;
  final String courseCode;
  final String classType;
  final String qrDatetime;
}

/// Scanner-matched Material 3 QR generator, per-user vault browser,
/// read-only `/QR` prober, and double-confirmed attendance handoff tab.
class GeneratorTab extends StatefulWidget {
  const GeneratorTab({
    super.key,
    required this.userEmail,
    this.initialVaultItems,
    this.onDeleteVaultItemForTest,
    this.probePlaintextForTest,
  });

  final String userEmail;

  /// Optional test hook to inject in-memory vault items without SQLite setup.
  final List<QrVaultItem>? initialVaultItems;

  /// Optional test hook invoked when deleting a vault item.
  final Future<void> Function(int id)? onDeleteVaultItemForTest;

  /// Optional test hook overriding [QrProbeService.instance.probePlaintext].
  final ProbePlaintextCallback? probePlaintextForTest;

  @override
  State<GeneratorTab> createState() => _GeneratorTabState();
}

class _GeneratorTabState extends State<GeneratorTab> {
  final TextEditingController _inputCtrl = TextEditingController();
  final TextEditingController _offsetCtrl = TextEditingController(text: '0');
  final TextEditingController _countCtrl = TextEditingController(text: '5');
  final TextEditingController _datetimeCtrl = TextEditingController();
  final TextEditingController _latCtrl = TextEditingController(text: '0');
  final TextEditingController _lonCtrl = TextEditingController(text: '0');
  final TextEditingController _statusCtrl = TextEditingController(text: 'ONLINE');
  final TextEditingController _timeoutCtrl = TextEditingController(text: '15000');
  final TextEditingController _uidLockedCtrl = TextEditingController(text: '');
  final TextEditingController _tokenLockedCtrl = TextEditingController(text: '');

  final GlobalKey _qrBoundaryKey = GlobalKey();
  final ImagePicker _imagePicker = ImagePicker();

  List<QrVaultItem>? _testItems;
  List<QrVaultItem> _vaultItems = const [];
  List<String> _vaultCourses = const [];
  String? _selectedCourse;
  bool _loadingVault = true;

  DecodedGeneratorInput? _base;
  String? _parseMessage;
  bool _parseIsError = false;
  int _lastInputLength = 0;
  _SequenceRule _rule = _SequenceRule.plus1;

  List<_GeneratedQrEntry> _generated = const [];
  int _currentIndex = 0;
  int _sequenceGen = 0;
  int _vaultLoadGen = 0;

  bool _embedLogo = false;
  Uint8List? _customLogoBytes;

  bool _galleryBusy = false;
  bool _logoBusy = false;
  bool _savingPng = false;
  bool _probingSingle = false;
  bool _batchProbing = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  bool _submittingAttendance = false;

  final List<QrProbeResult> _probeResults = <QrProbeResult>[];
  _ProbeResultFilter _probeFilter = _ProbeResultFilter.all;

  Uint8List get _activeLogoBytes => _customLogoBytes ?? defaultQrLogoBytes;

  @override
  void initState() {
    super.initState();
    AttendanceService.instance.addListener(_onExternalVaultUpdate);
    _initVault();
  }

  @override
  void didUpdateWidget(covariant GeneratorTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userEmail != widget.userEmail ||
        oldWidget.initialVaultItems != widget.initialVaultItems) {
      _selectedCourse = null;
      _initVault();
    }
  }

  @override
  void dispose() {
    AttendanceService.instance.removeListener(_onExternalVaultUpdate);
    _inputCtrl.dispose();
    _offsetCtrl.dispose();
    _countCtrl.dispose();
    _datetimeCtrl.dispose();
    _latCtrl.dispose();
    _lonCtrl.dispose();
    _statusCtrl.dispose();
    _timeoutCtrl.dispose();
    _uidLockedCtrl.dispose();
    _tokenLockedCtrl.dispose();
    super.dispose();
  }

  void _onExternalVaultUpdate() {
    if (_testItems == null) {
      _reloadVault();
    }
  }

  void _initVault() {
    if (widget.initialVaultItems != null) {
      _testItems = List<QrVaultItem>.from(widget.initialVaultItems!);
      _refreshInMemoryVault();
      return;
    }
    _testItems = null;
    _reloadVault();
  }

  void _refreshInMemoryVault() {
    final source = List<QrVaultItem>.from(_testItems ?? const <QrVaultItem>[])
      ..sort((a, b) {
        final tsCmp = b.lastUsedAtIso.compareTo(a.lastUsedAtIso);
        if (tsCmp != 0) return tsCmp;
        return (b.id ?? 0).compareTo(a.id ?? 0);
      });
    final courses = source
        .map((e) => e.courseCode.trim())
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    var selected = _selectedCourse;
    if (selected != null && !courses.contains(selected)) {
      selected = null;
    }
    final filtered = selected == null
        ? source
        : source.where((e) => e.courseCode.trim() == selected).toList();
    setState(() {
      _selectedCourse = selected;
      _vaultCourses = courses;
      _vaultItems = filtered;
      _loadingVault = false;
    });
  }

  Future<void> _reloadVault() async {
    final gen = ++_vaultLoadGen;
    if (_testItems != null) {
      _refreshInMemoryVault();
      return;
    }
    final email = widget.userEmail.trim();
    if (email.isEmpty) {
      if (!mounted || gen != _vaultLoadGen) return;
      setState(() {
        _vaultCourses = const [];
        _vaultItems = const [];
        _loadingVault = false;
      });
      return;
    }

    final courses = await StorageService.instance.getDistinctVaultCourses(email);
    if (!mounted || gen != _vaultLoadGen) return;
    var selected = _selectedCourse;
    if (selected != null && !courses.contains(selected)) {
      selected = null;
    }
    final items = await StorageService.instance.getQrVaultItems(
      userEmail: email,
      courseCode: selected,
    );
    if (!mounted || gen != _vaultLoadGen) return;
    setState(() {
      _selectedCourse = selected;
      _vaultCourses = courses;
      _vaultItems = items;
      _loadingVault = false;
    });
  }

  Future<void> _onCourseSelected(String? course) async {
    setState(() => _selectedCourse = course);
    await _reloadVault();
  }

  Future<void> _upsertVaultEntry(QrVaultItem item) async {
    if (_testItems != null) {
      final list = _testItems!;
      final idx = list.indexWhere(
        (e) =>
            StorageService.normalizeEmail(e.userEmail) ==
                StorageService.normalizeEmail(item.userEmail) &&
            e.qrKey == item.qrKey,
      );
      if (idx == -1) {
        final nextId =
            list.fold<int>(0, (maxId, e) => (e.id ?? 0) > maxId ? e.id! : maxId) +
                1;
        list.add(
          QrVaultItem(
            id: item.id ?? nextId,
            userEmail: StorageService.normalizeEmail(item.userEmail),
            qrKey: item.qrKey,
            rawQr: item.rawQr,
            decryptedPayload: item.decryptedPayload,
            qrType: item.qrType,
            serialId: item.serialId,
            courseCode: item.courseCode,
            classType: item.classType,
            qrDatetime: item.qrDatetime,
            createdAtIso: item.createdAtIso,
            lastUsedAtIso: item.lastUsedAtIso,
          ),
        );
      } else {
        final prev = list[idx];
        list[idx] = QrVaultItem(
          id: prev.id,
          userEmail: prev.userEmail,
          qrKey: prev.qrKey,
          rawQr: item.rawQr,
          decryptedPayload: item.decryptedPayload,
          qrType: prev.qrType,
          serialId: prev.serialId,
          courseCode:
              prev.courseCode.isEmpty ? item.courseCode : prev.courseCode,
          classType: prev.classType.isEmpty ? item.classType : prev.classType,
          qrDatetime:
              prev.qrDatetime.isEmpty ? item.qrDatetime : prev.qrDatetime,
          createdAtIso: prev.createdAtIso,
          lastUsedAtIso: item.lastUsedAtIso,
        );
      }
      _refreshInMemoryVault();
      return;
    }

    await StorageService.instance.upsertQrVaultItem(item);
    await _reloadVault();
  }

  Future<void> _deleteVaultItem(QrVaultItem item) async {
    final id = item.id;
    if (id != null && widget.onDeleteVaultItemForTest != null) {
      await widget.onDeleteVaultItemForTest!(id);
      if (_testItems != null) {
        _testItems!.removeWhere((e) => e.id == id);
        _refreshInMemoryVault();
      }
      return;
    }

    if (id != null && _testItems != null) {
      _testItems!.removeWhere((e) => e.id == id);
      _refreshInMemoryVault();
    } else if (id != null) {
      await StorageService.instance.deleteQrVaultItem(
        id: id,
        userEmail: widget.userEmail,
      );
      await _reloadVault();
    }
    if (mounted) {
      _showSnack('已从数据库删除');
    }
  }

  Future<void> _selectVaultItemAsBase(QrVaultItem item) async {
    var candidate = item.rawQr.trim();
    if (candidate.isNotEmpty) {
      try {
        QrCodec.decodeInput(candidate);
      } catch (_) {
        candidate = item.decryptedPayload.trim();
      }
    } else {
      candidate = item.decryptedPayload.trim();
    }
    _inputCtrl.text = candidate;
    _lastInputLength = candidate.length;
    await _parseAndApplyInput(candidate, saveToVault: false);
  }

  Future<void> _parseAndApplyInput(
    String raw, {
    required bool saveToVault,
  }) async {
    final trimmed = raw.trim();
    _lastInputLength = raw.length;
    if (trimmed.isEmpty) {
      setState(() {
        _base = null;
        _parseMessage = null;
        _parseIsError = false;
        _generated = const [];
        _currentIndex = 0;
        _sequenceGen++;
        _probeResults.clear();
        _probeFilter = _ProbeResultFilter.all;
      });
      return;
    }

    try {
      final decoded = QrCodec.decodeInput(trimmed);
      setState(() {
        _base = decoded;
        _datetimeCtrl.text = decoded.qrDatetime;
        _generated = const [];
        _currentIndex = 0;
        _sequenceGen++;
        _probeResults.clear();
        _probeFilter = _ProbeResultFilter.all;
        _parseIsError = false;
        _parseMessage =
            '✅ 已${decoded.mode == GeneratorInputMode.cipher ? '解密并解析' : '解析明文'}：'
            'ID ${decoded.serialId} · '
            '${decoded.courseCode.isNotEmpty ? decoded.courseCode : '未知课程'}';
      });
      if (saveToVault) {
        await _saveDecodedToVault(decoded, trimmed);
      }
    } catch (e) {
      setState(() {
        _base = null;
        _generated = const [];
        _currentIndex = 0;
        _sequenceGen++;
        _probeResults.clear();
        _probeFilter = _ProbeResultFilter.all;
        _parseIsError = true;
        _parseMessage = '✖ ${e.toString().replaceFirst('FormatException: ', '')}';
      });
    }
  }

  Future<void> _saveDecodedToVault(
    DecodedGeneratorInput decoded,
    String rawSource,
  ) async {
    final basePlain = QrCodec.stripEnv(decoded.plaintext);
    final rawQr = decoded.mode == GeneratorInputMode.cipher &&
            QrParser.isSupportedPrefix(rawSource)
        ? rawSource.trim()
        : QrCodec.formatCiphertext(
            basePlain,
            QrCodec.encryptPlaintext(basePlain),
          );
    final nowIso = DateTime.now().toIso8601String();
    await _upsertVaultEntry(
      QrVaultItem(
        userEmail: StorageService.normalizeEmail(widget.userEmail),
        qrKey: QrCodec.buildCanonicalQrKey(basePlain, rawQr),
        rawQr: rawQr,
        decryptedPayload: basePlain,
        qrType: decoded.qrType,
        serialId: decoded.serialId,
        courseCode: decoded.courseCode,
        classType: decoded.classType,
        qrDatetime: decoded.qrDatetime,
        createdAtIso: nowIso,
        lastUsedAtIso: nowIso,
      ),
    );
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (mounted) _showSnack('剪贴板里没有文本');
      return;
    }
    _inputCtrl.text = text;
    await _parseAndApplyInput(text, saveToVault: true);
  }

  Future<void> _scanFromGallery() async {
    if (_galleryBusy) return;
    setState(() => _galleryBusy = true);
    MobileScannerController? scannerController;
    try {
      final picked = await _imagePicker.pickImage(source: ImageSource.gallery);
      if (picked == null) return;

      scannerController = MobileScannerController(
        formats: const [BarcodeFormat.qrCode],
      );
      final capture = await scannerController.analyzeImage(
        picked.path,
        formats: const [BarcodeFormat.qrCode],
      );
      if (!mounted) return;

      final barcodes = capture?.barcodes ?? const <Barcode>[];
      final raw = barcodes
          .map((b) => b.rawValue ?? '')
          .firstWhere((v) => v.trim().isNotEmpty, orElse: () => '');
      if (raw.isEmpty) {
        _showSnack('图片里没有识别到二维码');
        return;
      }
      _inputCtrl.text = raw.trim();
      await _parseAndApplyInput(raw.trim(), saveToVault: true);
    } catch (e) {
      if (mounted) {
        _showSnack('识别图片失败: $e');
      }
    } finally {
      try {
        await scannerController?.dispose();
      } catch (_) {}
      if (mounted) setState(() => _galleryBusy = false);
    }
  }

  ({int offset, int count}) _readGenConfig() {
    var offset = int.tryParse(_offsetCtrl.text.trim()) ?? 0;
    var count = int.tryParse(_countCtrl.text.trim()) ?? 1;
    offset = offset.clamp(-1000000, 1000000);
    count = count.clamp(1, 100);
    return (offset: offset, count: count);
  }

  String _buildPreviewText() {
    final base = _base;
    if (base == null) return '';
    final cfg = _readGenConfig();
    final ids = <int>[];
    final previewCount = cfg.count < 6 ? cfg.count : 6;
    for (var i = 0; i < previewCount; i++) {
      final off = _rule == _SequenceRule.plus1 ? cfg.offset + 1 + i : cfg.offset + i;
      ids.add(base.serialNumber + off);
    }
    final more = cfg.count > 6 ? ' … 共 ${cfg.count} 个' : '';
    final dt = _datetimeCtrl.text.trim();
    return '流水号：${ids.join(' → ')}$more${dt.isNotEmpty ? ' · 时间：$dt' : ''}';
  }

  void _generateSequence() {
    if (_batchProbing) return;
    final base = _base;
    if (base == null) {
      _showSnack('请先导入基准二维码');
      return;
    }

    final cfg = _readGenConfig();
    _offsetCtrl.text = cfg.offset.toString();
    _countCtrl.text = cfg.count.toString();

    final dt = _datetimeCtrl.text.trim();
    if (dt.isNotEmpty &&
        !RegExp(r'^\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}(:\d{2})?$').hasMatch(dt)) {
      _showSnack('时间格式应为 YYYY-MM-DD HH:MM');
      return;
    }

    final planned = <({int offVal, int targetId})>[];
    for (var i = 0; i < cfg.count; i++) {
      final offVal =
          _rule == _SequenceRule.plus1 ? cfg.offset + 1 + i : cfg.offset + i;
      final targetId = base.serialNumber + offVal;
      if (targetId < 1000) {
        _showSnack('offset 过大：生成的流水号小于 4 位');
        return;
      }
      planned.add((offVal: offVal, targetId: targetId));
    }

    final strippedBase = QrCodec.stripEnv(base.plaintext);
    final baseWithTime =
        dt.isNotEmpty ? QrCodec.replaceDatetime(strippedBase, dt) : strippedBase;

    final list = <_GeneratedQrEntry>[];
    for (var i = 0; i < planned.length; i++) {
      final pItem = planned[i];
      final pt = QrCodec.replaceSerialId(
        baseWithTime,
        pItem.targetId,
        base.serialIndex,
      );
      final meta = QrCodec.parsePlaintext(pt);
      final b64 = QrCodec.encryptPlaintext(pt);
      final ct = QrCodec.formatCiphertext(pt, b64);
      list.add(
        _GeneratedQrEntry(
          index: i + 1,
          offset: pItem.offVal,
          serialId: meta.serialId.isNotEmpty
              ? meta.serialId
              : pItem.targetId.toString(),
          plaintext: pt,
          ciphertext: ct,
          qrType: meta.qrType,
          courseCode: meta.courseCode,
          classType: meta.classType,
          qrDatetime: meta.qrDatetime,
        ),
      );
    }

    setState(() {
      _generated = list;
      _currentIndex = 0;
      _sequenceGen++;
      _probeResults.clear();
      _probeFilter = _ProbeResultFilter.all;
    });
    _showSnack('已生成 ${list.length} 个二维码');
  }

  Future<void> _pickCustomLogo() async {
    if (_logoBusy) return;
    setState(() => _logoBusy = true);
    try {
      final picked = await _imagePicker.pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      final codec = await ui.instantiateImageCodec(bytes);
      codec.dispose();
      if (!mounted) return;
      setState(() {
        _customLogoBytes = bytes;
        _embedLogo = true;
      });
      _showSnack('已加载自定义中心图片');
    } catch (e) {
      if (mounted) _showSnack('读取中心图片失败: $e');
    } finally {
      if (mounted) setState(() => _logoBusy = false);
    }
  }

  Future<void> _saveCurrentQrPng(_GeneratedQrEntry entry) async {
    if (_savingPng) return;
    setState(() => _savingPng = true);
    try {
      final boundary = _qrBoundaryKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        _showSnack('二维码尚未渲染完成');
        return;
      }
      final image = await boundary.toImage(pixelRatio: 3.0);
      final ByteData? byteData;
      try {
        byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        image.dispose();
      }
      if (byteData == null) {
        _showSnack('导出 PNG 失败');
        return;
      }
      final bytes = byteData.buffer.asUint8List();

      Directory dir;
      try {
        dir = await getApplicationDocumentsDirectory();
      } catch (_) {
        dir = await getTemporaryDirectory();
      }
      final fileName = 'QR_ID_${entry.serialId}_Offset_${entry.offset}.png';
      final file = File(p.join(dir.path, fileName));
      await file.writeAsBytes(bytes, flush: true);
      if (mounted) _showSnack('已保存图片: ${file.path}');
    } catch (e) {
      if (mounted) _showSnack('保存图片失败: $e');
    } finally {
      if (mounted) setState(() => _savingPng = false);
    }
  }

  Future<void> _saveGeneratedEntryToVault(_GeneratedQrEntry entry) async {
    final nowIso = DateTime.now().toIso8601String();
    await _upsertVaultEntry(
      QrVaultItem(
        userEmail: StorageService.normalizeEmail(widget.userEmail),
        qrKey: QrCodec.buildCanonicalQrKey(entry.plaintext, entry.ciphertext),
        rawQr: entry.ciphertext,
        decryptedPayload: entry.plaintext,
        qrType: entry.qrType,
        serialId: entry.serialId,
        courseCode: entry.courseCode,
        classType: entry.classType,
        qrDatetime: entry.qrDatetime,
        createdAtIso: nowIso,
        lastUsedAtIso: nowIso,
      ),
    );
    if (mounted) _showSnack('已保存到 QR 数据库');
  }

  ({String lat, String lon, String status, int timeoutMs}) _readProbeParams() {
    final lat = _latCtrl.text.trim().isEmpty ? '0' : _latCtrl.text.trim();
    final lon = _lonCtrl.text.trim().isEmpty ? '0' : _lonCtrl.text.trim();
    final statusRaw = _statusCtrl.text.trim().toUpperCase();
    final status = statusRaw.isEmpty ? 'ONLINE' : statusRaw;
    final timeoutMs =
        (int.tryParse(_timeoutCtrl.text.trim()) ?? 15000).clamp(3000, 60000);
    return (lat: lat, lon: lon, status: status, timeoutMs: timeoutMs);
  }

  Future<QrProbeResult> _executeProbe(_GeneratedQrEntry entry) async {
    final params = _readProbeParams();
    final result = widget.probePlaintextForTest != null
        ? await widget.probePlaintextForTest!(
            plaintext: entry.plaintext,
            offset: entry.offset,
            lat: params.lat,
            lon: params.lon,
            status: params.status,
            timeoutMs: params.timeoutMs,
          )
        : await QrProbeService.instance.probePlaintext(
            plaintext: entry.plaintext,
            offset: entry.offset,
            lat: params.lat,
            lon: params.lon,
            status: params.status,
            timeoutMs: params.timeoutMs,
          );

    if (result.classification.shouldSaveToVault) {
      final meta = QrCodec.parsePlaintext(result.plaintext);
      final nowIso = DateTime.now().toIso8601String();
      await _upsertVaultEntry(
        QrVaultItem(
          userEmail: StorageService.normalizeEmail(widget.userEmail),
          qrKey: QrCodec.buildCanonicalQrKey(
            result.plaintext,
            result.ciphertext,
          ),
          rawQr: result.ciphertext,
          decryptedPayload: result.plaintext,
          qrType: meta.qrType,
          serialId:
              meta.serialId.isNotEmpty ? meta.serialId : result.serialId.toString(),
          courseCode:
              result.courseCode.isNotEmpty ? result.courseCode : meta.courseCode,
          classType:
              result.classType.isNotEmpty ? result.classType : meta.classType,
          qrDatetime:
              result.qrDatetime.isNotEmpty ? result.qrDatetime : meta.qrDatetime,
          createdAtIso: nowIso,
          lastUsedAtIso: nowIso,
        ),
      );
    }
    return result;
  }

  Future<void> _probeCurrent(_GeneratedQrEntry entry) async {
    if (_probingSingle || _batchProbing) return;
    final gen = _sequenceGen;
    setState(() => _probingSingle = true);
    try {
      final result = await _executeProbe(entry);
      if (!mounted || gen != _sequenceGen) return;
      setState(() => _probeResults.insert(0, result));
    } finally {
      if (mounted) setState(() => _probingSingle = false);
    }
  }

  Future<void> _probeBatch() async {
    if (_batchProbing || _probingSingle || _generated.isEmpty) return;
    final batch = List<_GeneratedQrEntry>.from(_generated);
    final gen = _sequenceGen;
    setState(() {
      _batchProbing = true;
      _batchDone = 0;
      _batchTotal = batch.length;
      _probeResults.clear();
      _probeFilter = _ProbeResultFilter.all;
    });

    var consecutiveNetErrors = 0;
    var stoppedEarly = false;
    var abortedByMutation = false;
    final throttle = widget.probePlaintextForTest != null
        ? Duration.zero
        : const Duration(milliseconds: 400);

    try {
      for (var i = 0; i < batch.length; i++) {
        if (!mounted || gen != _sequenceGen) {
          abortedByMutation = true;
          break;
        }
        final result = await _executeProbe(batch[i]);
        if (!mounted || gen != _sequenceGen) {
          abortedByMutation = true;
          break;
        }
        setState(() {
          _probeResults.add(result);
          _batchDone = i + 1;
        });
        consecutiveNetErrors =
            result.isNetworkError ? consecutiveNetErrors + 1 : 0;
        if (consecutiveNetErrors >= 2) {
          stoppedEarly = true;
          break;
        }
        if (i < batch.length - 1 && throttle > Duration.zero) {
          await Future<void>.delayed(throttle);
          if (!mounted || gen != _sequenceGen) {
            abortedByMutation = true;
            break;
          }
        }
      }
      if (mounted && !abortedByMutation && gen == _sequenceGen) {
        _showSnack(
          stoppedEarly
              ? '连续网络异常，已停止批量校验（完成 $_batchDone / $_batchTotal 条）'
              : '批量校验完成：共 $_batchDone 条',
        );
      }
    } finally {
      if (mounted) setState(() => _batchProbing = false);
    }
  }

  Future<void> _confirmAndCheckIn(_GeneratedQrEntry entry) async {
    if (_submittingAttendance) return;
    await LocationService.instance.ensureLoaded();
    if (!mounted) return;

    final preset = LocationService.instance.selectedPreset;
    final locationLabel = preset != null
        ? '${preset.label} (${preset.formattedCoordinates})'
        : '实时 GPS';
    final courseLabel = entry.courseCode.isNotEmpty
        ? entry.courseCode
        : (_base?.courseCode.isNotEmpty == true
            ? _base!.courseCode
            : entry.qrType);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认使用当前账号签到？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '该操作将向 UTAR HiHive 服务器提交真实考勤记录，请确认以下信息：',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            _dialogInfoRow('当前账号', widget.userEmail),
            _dialogInfoRow('课程代码', courseLabel),
            _dialogInfoRow('流水号 ID', entry.serialId),
            _dialogInfoRow('定位模式', locationLabel),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认签到'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _submittingAttendance = true);
    AttendanceSubmissionResult? result;
    try {
      result = await AttendanceService.instance.processQrCode(
        rawQr: entry.ciphertext,
        source: AttendanceSource.gallery,
      );
      if (!mounted) return;
      await _reloadVault();
    } catch (e) {
      if (mounted) _showSnack(e.toString());
    } finally {
      if (mounted) setState(() => _submittingAttendance = false);
    }
    if (result != null && mounted) {
      if (result.isOfflineQueued && result.queuedItem != null) {
        await AttendanceResultSheet.showOfflineQueued(context, result.queuedItem!);
      } else if (result.receipt != null) {
        await AttendanceResultSheet.showReceipt(context, result.receipt!);
      }
    }
  }

  Widget _dialogInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Colors.black54,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  String _formatOffset(int offset) => '${offset > 0 ? '+' : ''}$offset';

  InputDecoration _inputDecoration({
    required String label,
    String? hint,
    String? helper,
    Widget? prefixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      prefixIcon: prefixIcon,
      isDense: true,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    );
  }

  Widget _outlinedCard({required ColorScheme scheme, required Widget child}) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(padding: const EdgeInsets.all(14), child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildReadOnlySafetyNotice(),
          const SizedBox(height: 12),
          if (_loadingVault)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            QrVaultPanel(
              items: _vaultItems,
              courses: _vaultCourses,
              selectedCourse: _selectedCourse,
              onCourseSelected: _onCourseSelected,
              onSelectAsBase: _selectVaultItemAsBase,
              onDeleteItem: _deleteVaultItem,
            ),
          const SizedBox(height: 12),
          _buildImportCard(scheme),
          if (_base != null) ...[
            const SizedBox(height: 12),
            _buildBaseAndConfigCard(scheme),
          ],
          if (_generated.isNotEmpty) ...[
            const SizedBox(height: 12),
            _buildCarouselCard(scheme),
            const SizedBox(height: 12),
            _buildProbeResultsCard(scheme),
          ],
        ],
      ),
    );
  }

  Widget _buildReadOnlySafetyNotice() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFD54F)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, size: 18, color: Color(0xFF9E6B00)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '只读探测已隔离：uid 与 token 锁定留空（""），不携带登录 Cookie。'
              '仅在点击「用当前账号签到」并二次确认后，才会提交真实考勤。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: Color(0xFF5D4037),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImportCard(ColorScheme scheme) {
    return _outlinedCard(
      scheme: scheme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.qr_code_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '导入基准二维码',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                '密文 / 明文 / 截图',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _inputCtrl,
            minLines: 2,
            maxLines: 3,
            onChanged: (val) {
              final isBulkPaste = (val.length - _lastInputLength) > 10;
              _parseAndApplyInput(val, saveToVault: isBulkPaste);
            },
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            decoration: _inputDecoration(
              label: '基准二维码内容',
              hint: 'Q01:*:<Base64> / Q01<Base64> / :*: 明文',
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _pasteFromClipboard,
                icon: const Icon(Icons.content_paste_rounded, size: 17),
                label: const Text('粘贴文本'),
              ),
              FilledButton.tonalIcon(
                onPressed: _galleryBusy ? null : _scanFromGallery,
                icon: _galleryBusy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.photo_library_outlined, size: 17),
                label: const Text('相册识码'),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  _inputCtrl.clear();
                  _parseAndApplyInput('', saveToVault: false);
                },
                icon: const Icon(Icons.clear_rounded, size: 17),
                label: const Text('清空'),
              ),
            ],
          ),
          if (_parseMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _parseIsError
                    ? Colors.red.shade50
                    : Colors.green.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _parseIsError
                      ? Colors.red.shade200
                      : Colors.green.shade200,
                ),
              ),
              child: Text(
                _parseMessage!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _parseIsError
                      ? Colors.red.shade800
                      : Colors.green.shade800,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBaseAndConfigCard(ColorScheme scheme) {
    final base = _base!;
    final kindLabel = [
      if (base.classType.isNotEmpty) base.classType,
      if (base.sessionNo.isNotEmpty) '第${base.sessionNo}节',
    ].join(' · ');

    return _outlinedCard(
      scheme: scheme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.tune_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '基准解析与序列配置',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              Chip(
                label: Text(
                  base.mode == GeneratorInputMode.cipher ? '密文 → 明文' : '明文',
                  style: const TextStyle(fontSize: 11.5),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _metaTile(scheme, 'ID', base.serialId),
              _metaTile(
                scheme,
                'Course',
                base.courseCode.isNotEmpty ? base.courseCode : '—',
              ),
              _metaTile(
                scheme,
                'Kind',
                kindLabel.isNotEmpty ? kindLabel : '—',
              ),
              _metaTile(
                scheme,
                'When',
                base.qrDatetime.isNotEmpty ? base.qrDatetime : '—',
              ),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              '完整解密明文',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: SelectableText(
                  base.plaintext,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ],
          ),
          const Divider(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _offsetCtrl,
                  keyboardType: const TextInputType.numberWithOptions(signed: true),
                  onChanged: (_) => setState(() {}),
                  decoration: _inputDecoration(label: '起始偏移 Offset'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _countCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: _inputDecoration(label: '生成数量 Count'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('基准 + Offset + 1'),
                selected: _rule == _SequenceRule.plus1,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: (_) => setState(() => _rule = _SequenceRule.plus1),
              ),
              ChoiceChip(
                label: const Text('基准 + Offset'),
                selected: _rule == _SequenceRule.direct,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: (_) => setState(() => _rule = _SequenceRule.direct),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _datetimeCtrl,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: _inputDecoration(
              label: '考勤时间 (YYYY-MM-DD HH:MM)',
              hint: '2026-11-02 12:00',
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    _datetimeCtrl.text =
                        DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
                  });
                },
                icon: const Icon(Icons.schedule_rounded, size: 16),
                label: const Text('当前时间'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
              TextButton.icon(
                onPressed: () {
                  setState(() => _datetimeCtrl.text = base.qrDatetime);
                },
                icon: const Icon(Icons.restore_rounded, size: 16),
                label: const Text('还原 QR 时间'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _buildPreviewText(),
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _batchProbing ? null : _generateSequence,
            icon: const Icon(Icons.auto_awesome_rounded),
            label: const Text('生成二维码序列'),
          ),
        ],
      ),
    );
  }

  Widget _metaTile(ColorScheme scheme, String label, String value) {
    return Container(
      constraints: const BoxConstraints(minWidth: 120),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _buildCarouselCard(ColorScheme scheme) {
    final entry = _generated[_currentIndex];
    final canPrev = _currentIndex > 0;
    final canNext = _currentIndex < _generated.length - 1;

    return _outlinedCard(
      scheme: scheme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.qr_code_2_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '二维码序列',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              Chip(
                label: Text('${_currentIndex + 1} / ${_generated.length}'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Center(
            child: RepaintBoundary(
              key: _qrBoundaryKey,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    QrImageView(
                      data: entry.ciphertext,
                      version: QrVersions.auto,
                      errorCorrectionLevel: QrErrorCorrectLevel.H,
                      size: 210,
                      backgroundColor: Colors.white,
                      embeddedImage:
                          _embedLogo ? MemoryImage(_activeLogoBytes) : null,
                      embeddedImageStyle:
                          const QrEmbeddedImageStyle(size: Size(46, 46)),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'ID ${entry.serialId} · Offset ${_formatOffset(entry.offset)}',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _buildLogoControlsBar(scheme),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed:
                    canPrev ? () => setState(() => _currentIndex--) : null,
                icon: const Icon(Icons.chevron_left_rounded),
                label: const Text('上一个'),
              ),
              Expanded(
                child: Text(
                  '第 ${entry.index} 个',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: scheme.primary,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed:
                    canNext ? () => setState(() => _currentIndex++) : null,
                icon: const Icon(Icons.chevron_right_rounded),
                label: const Text('下一个'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: entry.ciphertext));
                  if (mounted) _showSnack('已复制当前密文');
                },
                icon: const Icon(Icons.copy_rounded, size: 17),
                label: const Text('复制密文'),
              ),
              OutlinedButton.icon(
                onPressed: _savingPng ? null : () => _saveCurrentQrPng(entry),
                icon: const Icon(Icons.download_rounded, size: 17),
                label: const Text('保存图片'),
              ),
              OutlinedButton.icon(
                onPressed: () => _saveGeneratedEntryToVault(entry),
                icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                label: const Text('保存到库'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: (_probingSingle || _batchProbing)
                      ? null
                      : () => _probeCurrent(entry),
                  icon: _probingSingle
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.manage_search_rounded, size: 18),
                  label: const Text('校验当前'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed:
                      (_batchProbing || _probingSingle) ? null : _probeBatch,
                  icon: _batchProbing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.bolt_rounded, size: 18),
                  label: const Text('一键校验本批'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _submittingAttendance
                ? null
                : () => _confirmAndCheckIn(entry),
            style: FilledButton.styleFrom(
              backgroundColor: scheme.secondary,
              foregroundColor: const Color(0xFF3E2723),
            ),
            icon: _submittingAttendance
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF3E2723),
                    ),
                  )
                : const Icon(Icons.how_to_reg_rounded, size: 18),
            label: const Text('用当前账号签到'),
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              '当前明文与密文',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: SelectableText(
                  '明文:\n${entry.plaintext}\n\n密文:\n${entry.ciphertext}',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                ),
              ),
            ],
          ),
          _buildAdvancedProbeParamsTile(scheme),
        ],
      ),
    );
  }

  Widget _buildLogoControlsBar(ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          FilterChip(
            label: const Text('嵌入中心 Logo'),
            selected: _embedLogo,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onSelected: (v) => setState(() => _embedLogo = v),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.memory(
              _activeLogoBytes,
              width: 26,
              height: 26,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Icon(
                Icons.broken_image_outlined,
                size: 20,
              ),
            ),
          ),
          TextButton.icon(
            onPressed: _logoBusy ? null : _pickCustomLogo,
            icon: const Icon(Icons.image_outlined, size: 16),
            label: const Text('自定义图片'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          ),
          if (_customLogoBytes != null)
            TextButton.icon(
              onPressed: () {
                setState(() => _customLogoBytes = null);
                _showSnack('已恢复默认图片');
              },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('恢复默认'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            ),
        ],
      ),
    );
  }

  Widget _buildAdvancedProbeParamsTile(ColorScheme scheme) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(
        '校验参数（只读隔离 · 默认 0 / 0 / ONLINE）',
        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
      ),
      children: [
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _uidLockedCtrl,
                readOnly: true,
                decoration: _inputDecoration(
                  label: 'uid (锁定留空)',
                  hint: '""',
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _tokenLockedCtrl,
                readOnly: true,
                decoration: _inputDecoration(
                  label: 'token (锁定留空)',
                  hint: '""',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _latCtrl,
                decoration: _inputDecoration(label: '纬度 lat'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _lonCtrl,
                decoration: _inputDecoration(label: '经度 lon'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _statusCtrl,
                decoration: _inputDecoration(label: '网络状态'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _timeoutCtrl,
                keyboardType: TextInputType.number,
                decoration: _inputDecoration(label: '超时 (ms)'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildProbeResultsCard(ColorScheme scheme) {
    final okCount = _probeResults
        .where((r) => r.classification.verdict == QrProbeVerdict.ok)
        .length;
    final closedCount = _probeResults
        .where((r) => r.classification.verdict == QrProbeVerdict.closed)
        .length;
    final otherCount = _probeResults.length - okCount - closedCount;

    final filtered = _probeResults.where((r) {
      final v = r.classification.verdict;
      switch (_probeFilter) {
        case _ProbeResultFilter.all:
          return true;
        case _ProbeResultFilter.ok:
          return v == QrProbeVerdict.ok;
        case _ProbeResultFilter.closed:
          return v == QrProbeVerdict.closed;
        case _ProbeResultFilter.other:
          return v != QrProbeVerdict.ok && v != QrProbeVerdict.closed;
      }
    }).toList();

    return _outlinedCard(
      scheme: scheme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.fact_check_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '只读校验结果 (${_probeResults.length} 条)',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (_probeResults.isNotEmpty)
                TextButton(
                  onPressed: _batchProbing
                      ? null
                      : () => setState(() {
                            _probeResults.clear();
                            _probeFilter = _ProbeResultFilter.all;
                          }),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('清空结果'),
                ),
            ],
          ),
          if (_batchProbing && _batchTotal > 0) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: _batchDone / _batchTotal),
            const SizedBox(height: 4),
            Text(
              '正在校验 $_batchDone / $_batchTotal …',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: Text('全部 (${_probeResults.length})'),
                  selected: _probeFilter == _ProbeResultFilter.all,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) =>
                      setState(() => _probeFilter = _ProbeResultFilter.all),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text('可签到 ($okCount)'),
                  selected: _probeFilter == _ProbeResultFilter.ok,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) =>
                      setState(() => _probeFilter = _ProbeResultFilter.ok),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text('不在窗口 ($closedCount)'),
                  selected: _probeFilter == _ProbeResultFilter.closed,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) =>
                      setState(() => _probeFilter = _ProbeResultFilter.closed),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text('其他 ($otherCount)'),
                  selected: _probeFilter == _ProbeResultFilter.other,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) =>
                      setState(() => _probeFilter = _ProbeResultFilter.other),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _probeResults.isEmpty
                    ? '点击「校验当前」或「一键校验本批」后，结果会显示在此。'
                    : '当前筛选下没有可显示的结果。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
            )
          else
            for (final r in filtered) ...[
              _buildProbeResultItem(r, scheme),
              const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }

  Widget _buildProbeResultItem(QrProbeResult r, ColorScheme scheme) {
    final style = _verdictStyle(r.classification.verdict);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: style.bg,
                child: Icon(style.icon, size: 17, color: style.fg),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ID ${r.serialId} · Offset ${_formatOffset(r.offset)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(
                      r.classification.label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: style.fg,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () {
                  final idx = _generated.indexWhere(
                    (g) =>
                        ((int.tryParse(g.serialId) == r.serialId) ||
                            g.serialId == r.serialId.toString()) &&
                        g.offset == r.offset,
                  );
                  if (idx >= 0) {
                    setState(() => _currentIndex = idx);
                  }
                },
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('定位'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            r.classification.note,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          if (r.httpStatus != null || r.durationMs > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${r.httpStatus != null ? 'HTTP ${r.httpStatus} · ' : ''}${r.durationMs} ms'
                '${r.courseCode.isNotEmpty ? ' · ${r.courseCode}' : ''}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          if (r.responseBody.isNotEmpty || r.errorMessage != null)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                '查看响应详情',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(
                    r.responseBody.isNotEmpty
                        ? QrParser.formatReadablePayload(r.responseBody)
                        : (r.errorMessage ?? ''),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  ({Color bg, Color fg, IconData icon}) _verdictStyle(QrProbeVerdict verdict) {
    switch (verdict) {
      case QrProbeVerdict.ok:
        return (
          bg: Colors.green.shade100,
          fg: Colors.green.shade800,
          icon: Icons.check_rounded,
        );
      case QrProbeVerdict.closed:
        return (
          bg: Colors.orange.shade100,
          fg: Colors.orange.shade800,
          icon: Icons.schedule_rounded,
        );
      case QrProbeVerdict.notfound:
        return (
          bg: Colors.grey.shade200,
          fg: Colors.grey.shade700,
          icon: Icons.search_off_rounded,
        );
      case QrProbeVerdict.unknown:
        return (
          bg: Colors.deepPurple.shade50,
          fg: Colors.deepPurple.shade700,
          icon: Icons.help_outline_rounded,
        );
      case QrProbeVerdict.error:
        return (
          bg: Colors.red.shade100,
          fg: Colors.red.shade800,
          icon: Icons.error_outline_rounded,
        );
    }
  }
}
