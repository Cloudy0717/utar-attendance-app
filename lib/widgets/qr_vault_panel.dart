import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/qr_vault_item.dart';

/// Displays the signed-in user's QR vault with dynamic course filtering,
/// a highlighted "上一个 QR" card, base selection, and single-item deletion.
class QrVaultPanel extends StatefulWidget {
  const QrVaultPanel({
    super.key,
    required this.items,
    required this.courses,
    required this.selectedCourse,
    required this.onCourseSelected,
    required this.onSelectAsBase,
    required this.onDeleteItem,
  });

  final List<QrVaultItem> items;
  final List<String> courses;
  final String? selectedCourse;
  final ValueChanged<String?> onCourseSelected;
  final ValueChanged<QrVaultItem> onSelectAsBase;
  final Future<void> Function(QrVaultItem item) onDeleteItem;

  @override
  State<QrVaultPanel> createState() => _QrVaultPanelState();
}

class _QrVaultPanelState extends State<QrVaultPanel> {
  bool _expanded = false;

  String _fmtIso(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    return dt == null ? iso : DateFormat('MM-dd HH:mm').format(dt);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final latest = widget.items.isNotEmpty ? widget.items.first : null;
    final rest =
        widget.items.length > 1 ? widget.items.sublist(1) : const <QrVaultItem>[];

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.inventory_2_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'QR 数据库 · 查找上一个 QR',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                if (rest.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(
                      _expanded
                          ? '收起 (${widget.items.length})'
                          : '展开全部 (${widget.items.length})',
                    ),
                  ),
              ],
            ),
            if (widget.courses.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    FilterChip(
                      label: const Text('全部'),
                      selected: widget.selectedCourse == null,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => widget.onCourseSelected(null),
                    ),
                    for (final c in widget.courses) ...[
                      const SizedBox(width: 6),
                      FilterChip(
                        label: Text(c),
                        selected: widget.selectedCourse == c,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) => widget.onCourseSelected(c),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (latest == null)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '暂无记录。去 Scan 扫一次课码，或在下方导入/校验命中后会自动记住。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              _buildLatestHighlightCard(latest, scheme),
            if (_expanded && rest.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final item in rest) ...[
                const Divider(height: 1),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${item.courseCode.isNotEmpty ? item.courseCode : item.qrType} · ID ${item.serialId}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                  subtitle: Text(
                    '${item.classType.isNotEmpty ? '${item.classType} · ' : ''}${item.qrDatetime.isNotEmpty ? item.qrDatetime : _fmtIso(item.lastUsedAtIso)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: () => widget.onSelectAsBase(item),
                        child: const Text('设为基准'),
                      ),
                      IconButton(
                        tooltip: '删除此 QR',
                        icon: const Icon(Icons.delete_outline_rounded, size: 20),
                        onPressed: () => widget.onDeleteItem(item),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLatestHighlightCard(QrVaultItem item, ColorScheme scheme) {
    final subtitleParts = <String>[
      if (item.courseCode.isNotEmpty) item.courseCode,
      if (item.classType.isNotEmpty) item.classType,
      if (item.qrDatetime.isNotEmpty) item.qrDatetime,
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFFD54F)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '上一个 QR · ID ${item.serialId.isNotEmpty ? item.serialId : item.qrType}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Color(0xFF5D4037),
                  ),
                ),
              ),
              IconButton(
                tooltip: '删除此 QR',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: Color(0xFF5D4037),
                ),
                onPressed: () => widget.onDeleteItem(item),
              ),
            ],
          ),
          if (subtitleParts.isNotEmpty)
            Text(
              subtitleParts.join(' · '),
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF5D4037)),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '最近更新 ${_fmtIso(item.lastUsedAtIso)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: () => widget.onSelectAsBase(item),
                icon: const Icon(Icons.input_rounded, size: 16),
                label: const Text('设为基准'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
