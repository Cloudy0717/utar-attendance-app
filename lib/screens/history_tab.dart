import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/attendance_record.dart';
import '../services/attendance_service.dart';
import '../services/storage_service.dart';
import 'result_dialog.dart';

enum _HistoryFilter { all, success, offlineOnly }

class HistoryTab extends StatefulWidget {
  const HistoryTab({super.key});

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  List<AttendanceReceipt> _all = const [];
  bool _loading = true;
  _HistoryFilter _filter = _HistoryFilter.all;
  String _search = '';

  @override
  void initState() {
    super.initState();
    AttendanceService.instance.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    AttendanceService.instance.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final rows = await StorageService.instance.getHistory();
    if (!mounted) return;
    setState(() {
      _all = rows;
      _loading = false;
    });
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
        r.qrType,
        ...r.fields.map((f) => '${f.label} ${f.value}'),
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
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

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            children: [
              TextField(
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
                          final subtitlePrimary = r.fields.isNotEmpty
                              ? r.fields
                                  .take(3)
                                  .map((f) => '${f.label}: ${f.value}')
                                  .join(' · ')
                              : r.message;
                          return Card(
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(color: scheme.outlineVariant),
                            ),
                            child: ListTile(
                              onTap: () => AttendanceResultSheet.showReceipt(context, r),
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
                                      r.fields.isNotEmpty
                                          ? r.fields.first.value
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
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12.5),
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
