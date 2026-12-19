import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 作业详情。SDK 只提供列表接口，详情在本机用已有字段拼出来：
/// 标题、课程、状态、截止时间、剩余时间、备注、作业 id（可复制）。
Future<void> showHomeworkDetail(BuildContext context, HomeworkModel item) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final end = item.endTime;
      final pending = item.status == HomeworkStatus.pending;
      final left = end?.difference(DateTime.now());

      String remain;
      if (end == null) {
        remain = '没有截止时间';
      } else if (left == null || left.isNegative) {
        remain = '已截止 ${end.month}月${end.day}日 '
            '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
      } else if (left.inDays >= 1) {
        remain = '还剩 ${left.inDays} 天 ${left.inHours % 24} 小时';
      } else {
        remain = '还剩 ${left.inHours} 小时 ${left.inMinutes % 60} 分';
      }

      return Padding(
        padding: EdgeInsets.fromLTRB(
          22,
          0,
          22,
          24 + MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.title,
              style: const TextStyle(
                fontSize: 19,
                height: 1.35,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _Tag(
                  text: pending ? '待完成' : '已完成',
                  color: pending ? theme.colorScheme.primary : theme.colorScheme.outline,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.courseName,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            const Divider(height: 1),
            const SizedBox(height: 14),
            _Row(label: '截止', value: end == null
                ? '无'
                : '${end.month}月${end.day}日 '
                    '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}'),
            _Row(label: '剩余', value: remain),
            if (item.remarks.isNotEmpty) _Row(label: '说明', value: item.remarks),
            if (item.isManual) const _Row(label: '来源', value: '手动添加'),
            _Row(label: '编号', value: item.id, copyable: true),
            const SizedBox(height: 18),
            Text(
              '作业内容与提交都在学习通里，这个页面只做提醒和归档。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: item.id));
                  Navigator.of(sheetContext).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('作业编号已复制')),
                  );
                },
                icon: const Icon(Icons.copy_all_outlined, size: 18),
                label: const Text('复制作业编号'),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.copyable = false});

  final String label;
  final String value;
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 44,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.5,
                fontFamily: copyable ? 'monospace' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
