import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/attendance_record.dart';
import '../services/auth_service.dart';
import '../services/qr_parser.dart';
import 'webplugin_screen.dart';

class AttendanceResultSheet extends StatefulWidget {
  const AttendanceResultSheet({
    super.key,
    this.receipt,
    this.queuedOfflineItem,
    this.initialFilterHtml = true,
  });

  final AttendanceReceipt? receipt;
  final OfflineAttendanceItem? queuedOfflineItem;
  final bool initialFilterHtml;

  static Future<void> showReceipt(
    BuildContext context,
    AttendanceReceipt receipt, {
    bool initialFilterHtml = true,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => AttendanceResultSheet(
        receipt: receipt,
        initialFilterHtml: initialFilterHtml,
      ),
    );
  }

  static Future<void> showOfflineQueued(
    BuildContext context,
    OfflineAttendanceItem item,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => AttendanceResultSheet(queuedOfflineItem: item),
    );
  }

  @override
  State<AttendanceResultSheet> createState() => _AttendanceResultSheetState();
}

class _AttendanceResultSheetState extends State<AttendanceResultSheet> {
  late bool _filterHtml = widget.initialFilterHtml;

  @override
  Widget build(BuildContext context) {
    final offline = widget.queuedOfflineItem;
    if (offline != null) {
      return _buildOfflineSheet(context, offline);
    }
    return _buildReceiptSheet(context, widget.receipt!);
  }

  Widget _buildOfflineSheet(BuildContext context, OfflineAttendanceItem item) {
    final scheme = Theme.of(context).colorScheme;
    final formattedTime = _formatIso(item.createdAtIso);
    final hasGps = item.gpsCoordinates != '0:*:0' && item.gpsCoordinates.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _grabber(scheme),
          const SizedBox(height: 16),
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: Colors.amber.shade100,
                child: Icon(Icons.cloud_off_rounded, color: Colors.amber.shade900),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Saved for Offline Resubmit',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '已离线缓存，恢复网络后将自动补交打卡',
                      style: TextStyle(fontSize: 13, color: Colors.black54),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            color: Colors.amber.shade50,
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  _kvRow('QR Type', item.qrType),
                  _kvRow('Captured At', formattedTime),
                  _kvRow('Source', _sourceLabel(item.source)),
                  _kvRow('GPS Snapshot', hasGps ? item.gpsCoordinates.replaceAll(':*:', ', ') : 'Not required'),
                  if (item.lastError.isNotEmpty) _kvRow('Status', item.lastError),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Widget _buildReceiptSheet(BuildContext context, AttendanceReceipt r) {
    final scheme = Theme.of(context).colorScheme;
    final success = r.isSuccess;
    final accent = success ? Colors.green.shade700 : Colors.orange.shade800;
    final bgTint = success ? Colors.green.shade50 : Colors.orange.shade50;

    final displayTitle = _filterHtml ? QrParser.stripHtml(r.title) : r.title;
    final rawSource = r.rawResponse.isNotEmpty ? r.rawResponse : r.message;
    final displayMessage = _filterHtml
        ? QrParser.stripHtml(r.message.isNotEmpty ? r.message : r.rawResponse)
        : rawSource;
    final displayRawPayload = QrParser.formatReadablePayload(
      r.rawResponse,
      stripHtmlTags: _filterHtml,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _grabber(scheme),
          const SizedBox(height: 16),
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: bgTint,
                child: Icon(
                  success ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                  color: accent,
                  size: 28,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayTitle.isNotEmpty ? displayTitle : r.title,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${r.qrType} · ${_sourceLabel(r.source)}${r.wasOfflineSubmission ? ' (Offline Replayed)' : ''}',
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _filterHtml ? '返回结果（已过滤 HTML）' : '返回结果（原始 HTML）',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              FilterChip(
                label: Text(
                  _filterHtml ? '过滤 HTML' : '原始 HTML',
                  style: const TextStyle(fontSize: 11.5),
                ),
                selected: _filterHtml,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: (v) => setState(() => _filterHtml = v),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFFD54F)),
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (r.fields.isNotEmpty) ...[
                  ...r.fields.map(
                    (f) => _kvRow(
                      f.label,
                      _filterHtml ? QrParser.stripHtml(f.value) : f.value,
                    ),
                  ),
                  if (displayMessage.isNotEmpty &&
                      displayMessage !=
                          (_filterHtml
                              ? QrParser.stripHtml(r.fields.first.value)
                              : r.fields.first.value)) ...[
                    const Divider(height: 16),
                    Text(
                      displayMessage,
                      style: const TextStyle(fontSize: 14, height: 1.4),
                    ),
                  ],
                ] else
                  SelectableText(
                    displayMessage.isNotEmpty ? displayMessage : r.rawResponse,
                    style: TextStyle(
                      fontSize: _filterHtml ? 15 : 12.5,
                      fontFamily: _filterHtml ? null : 'monospace',
                      height: 1.4,
                    ),
                  ),
              ],
            ),
          ),
          if (r.redirectUrl.isNotEmpty &&
              AuthService.instance.currentSession != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                final session = AuthService.instance.currentSession!;
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => WebPlugInScreen(
                      session: session,
                      initialUrl: r.redirectUrl,
                      title: 'Server Confirmation',
                      autoOpenQrRecord: false,
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: const Text('打开服务端确认页 (Open Confirmation Page)'),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            elevation: 0,
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  _kvRow('Recorded Time', _formatIso(r.scannedAtIso)),
                  if (r.latitude != null && r.longitude != null)
                    _kvRow(
                      'GPS Verified',
                      '${r.latitude!.toStringAsFixed(5)}, ${r.longitude!.toStringAsFixed(5)}',
                    ),
                ],
              ),
            ),
          ),
          if (r.rawResponse.isNotEmpty) ...[
            const SizedBox(height: 6),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                _filterHtml
                    ? 'Server Response (HTML Tags Filtered)'
                    : 'Raw Server Payload',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(
                    displayRawPayload.isNotEmpty
                        ? displayRawPayload
                        : r.rawResponse,
                    style: TextStyle(
                      fontFamily: _filterHtml ? null : 'monospace',
                      fontSize: _filterHtml ? 13 : 11.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Widget _grabber(ColorScheme scheme) => Center(
        child: Container(
          width: 42,
          height: 4,
          decoration: BoxDecoration(
            color: scheme.outlineVariant,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      );

  Widget _kvRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 115,
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: Colors.black54,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  String _sourceLabel(AttendanceSource s) {
    switch (s) {
      case AttendanceSource.camera:
        return 'Live Camera';
      case AttendanceSource.gallery:
        return 'Gallery Screenshot';
      case AttendanceSource.offlineReplay:
        return 'Offline Sync';
      case AttendanceSource.webPlugin:
        return 'WebPlugIn Portal';
    }
  }

  String _formatIso(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    return DateFormat('yyyy-MM-dd HH:mm:ss').format(dt);
  }
}
