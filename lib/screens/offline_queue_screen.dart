import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/attendance_record.dart';
import '../services/attendance_service.dart';
import '../services/auth_service.dart';
import '../services/storage_service.dart';

/// Full-screen wrapper opened from the AppBar offline-queue icon or History banner.
class OfflineQueueScreen extends StatelessWidget {
  const OfflineQueueScreen({super.key, this.userEmail});

  final String? userEmail;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Offline Resubmit Queue')),
      body: OfflineQueueView(userEmail: userEmail),
    );
  }
}

/// Per-user offline attendance queue viewer with manual sync and legacy claim.
class OfflineQueueView extends StatefulWidget {
  const OfflineQueueView({super.key, this.userEmail});

  final String? userEmail;

  @override
  State<OfflineQueueView> createState() => _OfflineQueueViewState();
}

class _OfflineQueueViewState extends State<OfflineQueueView> {
  List<OfflineAttendanceItem> _items = const [];
  int _legacyCount = 0;
  bool _loading = true;

  String get _effectiveEmail =>
      (widget.userEmail ?? AuthService.instance.currentSession?.email ?? '')
          .trim();

  @override
  void initState() {
    super.initState();
    AttendanceService.instance.addListener(_onServiceChanged);
    _load();
  }

  @override
  void dispose() {
    AttendanceService.instance.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) {
      _load();
    }
  }

  Future<void> _load() async {
    final email = _effectiveEmail;
    final rows = email.isEmpty
        ? const <OfflineAttendanceItem>[]
        : await StorageService.instance.getOfflineQueue(userEmail: email);
    final legacy = email.isEmpty
        ? 0
        : await StorageService.instance.countLegacyUnownedOfflineQueue();
    if (!mounted) return;
    setState(() {
      _items = rows;
      _legacyCount = legacy;
      _loading = false;
    });
  }

  Future<void> _claimLegacyQueue() async {
    final email = _effectiveEmail;
    if (email.isEmpty) return;
    final migrated = await StorageService.instance.claimLegacyOfflineQueue(email);
    await AttendanceService.instance.refreshPendingCount();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已导入 $migrated 条旧版待补交记录')));
  }

  Future<void> _syncNow() async {
    final summary = await AttendanceService.instance.syncOfflineQueue();
    if (!mounted) return;
    final msg = summary.attempted == 0
        ? 'No items synced (check internet connection).'
        : 'Synced ${summary.succeeded}/${summary.attempted} record(s)'
            '${summary.failed > 0 ? ', ${summary.failed} still waiting' : ''}.';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
    await _load();
  }

  Future<void> _deleteItem(OfflineAttendanceItem item) async {
    final id = item.id;
    if (id == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Offline Record?'),
        content: Text(
          'Discard pending ${item.qrType} attendance captured at ${_formatIso(item.createdAtIso)}? It will NOT be submitted to UTAR.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await StorageService.instance.removeOfflineItem(
      id,
      userEmail: _effectiveEmail,
    );
    await AttendanceService.instance.refreshPendingCount();
    await _load();
  }

  String _formatIso(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    return DateFormat('yyyy-MM-dd HH:mm:ss').format(dt);
  }

  @override
  Widget build(BuildContext context) {
    final syncing = AttendanceService.instance.isSyncing;
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Offline Resubmit Queue (${_items.length})',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '断网或弱网超时的打卡会暂存在本机，联网后自动带离线标记补交',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: (_items.isEmpty || syncing) ? null : _syncNow,
                icon: syncing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.sync_rounded, size: 18),
                label: Text(syncing ? 'Syncing' : 'Sync Now'),
              ),
            ],
          ),
        ),
        if (_legacyCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Row(
                children: [
                  Icon(Icons.history_toggle_off_rounded,
                      size: 18, color: Colors.amber.shade900),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '发现 $_legacyCount 条旧版待补交记录',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ),
                  FilledButton.tonal(
                    onPressed: _claimLegacyQueue,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('导入当前账号'),
                  ),
                ],
              ),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.cloud_done_outlined,
                                size: 52, color: scheme.outline),
                            const SizedBox(height: 10),
                            const Text(
                              'No Pending Offline Check-Ins',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Every scanned QR code has already been uploaded.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _syncNow,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, index) {
                          final item = _items[index];
                          final hasGps = item.gpsCoordinates != '0:*:0' &&
                              item.gpsCoordinates.isNotEmpty;
                          return Card(
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(color: Colors.amber.shade300),
                            ),
                            color: Colors.amber.shade50,
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              leading: CircleAvatar(
                                backgroundColor: Colors.amber.shade200,
                                child: Text(
                                  item.qrType,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              title: Text(
                                '${item.qrType} · ${_formatIso(item.createdAtIso)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 3),
                                  Text(
                                    'GPS: ${hasGps ? item.gpsCoordinates.replaceAll(':*:', ', ') : 'Not needed'}'
                                    ' · Retries: ${item.retryCount}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  if (item.lastError.isNotEmpty)
                                    Text(
                                      item.lastError,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.red.shade800,
                                      ),
                                    ),
                                ],
                              ),
                              trailing: IconButton(
                                onPressed: () => _deleteItem(item),
                                icon: const Icon(Icons.delete_outline_rounded),
                                tooltip: 'Remove',
                              ),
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
