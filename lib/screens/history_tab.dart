import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/attendance_record.dart';
import '../services/attendance_service.dart';
import '../services/auth_service.dart';
import '../services/qr_parser.dart';
import '../services/storage_service.dart';
import 'offline_queue_screen.dart';
import 'result_dialog.dart';

enum _HistoryFilter { all, success, offlineOnly }

class HistoryTab extends StatefulWidget {
  const HistoryTab({super.key, this.initialReceipts});

  /// Optional test hook to render history items without requiring SQLite initialization.
  final List<AttendanceReceipt>? initialReceipts;

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  List<AttendanceReceipt> _all = const [];
  int _legacyUnownedCount = 0;
  bool _legacyBannerDismissed = false;
  bool _importingLegacy = false;
  bool _loading = true;
  _HistoryFilter _filter = _HistoryFilter.all;
  bool _filterHtmlTags = true;
  String _search = '';

  @override
  void initState() {
    super.initState();
    AttendanceService.instance.addListener(_reload);
    if (widget.initialReceipts != null) {
      _all = widget.initialReceipts!;
      _loading = false;
    } else {
      _reload();
    }
  }

  @override
  void dispose() {
    AttendanceService.instance.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    if (widget.initialReceipts != null) return;
    final email = AuthService.instance.currentSession?.email.trim() ?? '';
    final rows = email.isEmpty
        ? const <AttendanceReceipt>[]
        : await StorageService.instance.getHistory(userEmail: email);
    final legacyCount = email.isEmpty
        ? 0
        : await StorageService.instance.countLegacyUnownedHistory();
    if (!mounted) return;
    setState(() {
      _all = rows;
      _legacyUnownedCount = legacyCount;
      _loading = false;
    });
  }

  Future<void> _importLegacyHistory() async {
    if (_importingLegacy) return;
    final email = AuthService.instance.currentSession?.email.trim() ?? '';
    if (email.isEmpty) return;
    setState(() => _importingLegacy = true);
    try {
      final count = await StorageService.instance.claimLegacyHistory(email);
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('已导入 $count 条旧版升级前打卡记录')),
        );
    } finally {
      if (mounted) setState(() => _importingLegacy = false);
    }
  }

  List<AttendanceReceipt> get _filtered {
    final q = _search.trim().toLowerCase();
    return _all.where((r) {
      if (_filter == _HistoryFilter.success && !r.isSuccess) return false;
      if (_filter == _HistoryFilter.offlineOnly && !r.wasOfflineSubmission) {
        return false;
      }
      if (q.isEmpty) return true;
      final hay = [
        r.title,
        r.message,
        r.rawResponse,
        QrParser.stripHtml(r.rawResponse),
        r.qrType,
        ...r.fields.map((f) => '${f.label} ${f.value}'),
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  String _cleanText(String raw) =>
      _filterHtmlTags ? QrParser.stripHtml(raw) : raw;

  String _buildSubtitle(AttendanceReceipt r) {
    if (!_filterHtmlTags) {
      return r.rawResponse.isNotEmpty ? r.rawResponse : r.message;
    }
    if (r.fields.isNotEmpty) {
      final fieldsSummary = r.fields
          .take(3)
          .map((f) => '${f.label}: ${QrParser.stripHtml(f.value)}')
          .join(' · ');
      final msgClean = QrParser.stripHtml(r.message);
      final firstClean = QrParser.stripHtml(r.fields.first.value);
      if (msgClean.isNotEmpty && msgClean != firstClean) {
        return '$fieldsSummary\n$msgClean';
      }
      return fieldsSummary;
    }
    final cleanedMsg = QrParser.stripHtml(r.message);
    if (cleanedMsg.isNotEmpty) return cleanedMsg;
    return QrParser.formatReadablePayload(r.rawResponse, stripHtmlTags: true);
  }

  String _formatIso(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    return DateFormat('yyyy-MM-dd HH:mm').format(dt);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = _filtered;
    final pendingOffline = widget.initialReceipts == null
        ? AttendanceService.instance.pendingCount
        : 0;
    final showLegacyBanner = widget.initialReceipts == null &&
        _legacyUnownedCount > 0 &&
        !_legacyBannerDismissed;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: 'Search course code, event, message...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (val) => setState(() => _search = val),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: _filterHtmlTags
                        ? '当前已过滤 HTML 标签，点击查看原始返回'
                        : '当前显示原始返回，点击过滤 HTML 标签',
                    child: _filterHtmlTags
                        ? FilledButton.tonalIcon(
                            onPressed: () =>
                                setState(() => _filterHtmlTags = false),
                            icon: const Icon(
                              Icons.cleaning_services_rounded,
                              size: 16,
                            ),
                            label: const Text('过滤 HTML'),
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                            ),
                          )
                        : OutlinedButton.icon(
                            onPressed: () =>
                                setState(() => _filterHtmlTags = true),
                            icon: const Icon(Icons.code_rounded, size: 16),
                            label: const Text('原始 HTML'),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    FilterChip(
                      label: Text('All (${_all.length})'),
                      selected: _filter == _HistoryFilter.all,
                      onSelected: (_) =>
                          setState(() => _filter = _HistoryFilter.all),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Recorded Success'),
                      selected: _filter == _HistoryFilter.success,
                      onSelected: (_) =>
                          setState(() => _filter = _HistoryFilter.success),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Offline Replayed'),
                      selected: _filter == _HistoryFilter.offlineOnly,
                      onSelected: (_) =>
                          setState(() => _filter = _HistoryFilter.offlineOnly),
                    ),
                  ],
                ),
              ),
              if (pendingOffline > 0) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.cloud_upload_outlined,
                          size: 18, color: Colors.amber.shade900),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '有 $pendingOffline 条离线打卡等待联网补交',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const OfflineQueueScreen(),
                            ),
                          );
                        },
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('查看队列'),
                      ),
                    ],
                  ),
                ),
              ],
              if (showLegacyBanner) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.restore_rounded, size: 18, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '发现 $_legacyUnownedCount 条旧版升级前的打卡记录',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _importingLegacy
                            ? null
                            : () => setState(() => _legacyBannerDismissed = true),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('忽略'),
                      ),
                      FilledButton.tonal(
                        onPressed: _importingLegacy ? null : _importLegacyHistory,
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(_importingLegacy ? '导入中...' : '导入当前账号'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.receipt_long_outlined,
                                size: 52, color: scheme.outline),
                            const SizedBox(height: 10),
                            const Text(
                              'No Attendance Receipts Yet',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Scanned & submitted attendance confirmations are stored here permanently.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _reload,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final r = items[idx];
                          final subtitlePrimary = _buildSubtitle(r);
                          final displayTitle = r.fields.isNotEmpty
                              ? _cleanText(r.fields.first.value)
                              : _cleanText(r.title);
                          return Card(
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(color: scheme.outlineVariant),
                            ),
                            child: ListTile(
                              onTap: () => AttendanceResultSheet.showReceipt(
                                context,
                                r,
                                initialFilterHtml: _filterHtmlTags,
                              ),
                              leading: CircleAvatar(
                                backgroundColor: r.isSuccess
                                    ? Colors.green.shade100
                                    : Colors.orange.shade100,
                                child: Icon(
                                  r.isSuccess
                                      ? Icons.check_rounded
                                      : Icons.priority_high_rounded,
                                  color: r.isSuccess
                                      ? Colors.green.shade800
                                      : Colors.orange.shade800,
                                ),
                              ),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      displayTitle.isNotEmpty
                                          ? displayTitle
                                          : r.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600, fontSize: 14.5),
                                    ),
                                  ),
                                  if (r.wasOfflineSubmission)
                                    Container(
                                      margin: const EdgeInsets.only(left: 6),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.blue.shade50,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'Synced',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: Colors.blue.shade800,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (subtitlePrimary.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        subtitlePrimary,
                                        maxLines: _filterHtmlTags ? 4 : 5,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: _filterHtmlTags ? 12.5 : 11.5,
                                          fontFamily: _filterHtmlTags ? null : 'monospace',
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${r.qrType} · ${_formatIso(r.scannedAtIso)}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}
