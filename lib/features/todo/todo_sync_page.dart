import 'package:flutter/material.dart';

import '../../app.dart';
import '../../theme/app_theme.dart';

/// 待办自动同步设置：选哪些来源、什么时候同步。
/// 选择存在密钥库里，下次打开还是上次选的。
class TodoSyncPage extends StatelessWidget {
  const TodoSyncPage({super.key});

  static const _sources = <String, ({String title, String desc})>{
    'homework': (title: '作业', desc: '把「待完成」的作业按截止时间生成待办'),
    'exam': (title: '考试安排', desc: '把考场与时间生成待办，提前一天提醒'),
  };

  @override
  Widget build(BuildContext context) {
    final controller = CampusScope.of(context);
    final selected = controller.todoSyncSources;

    return Scaffold(
      appBar: AppBar(title: const Text('待办同步')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: [
          Text(
            '来源',
            style: labelCaps(color: Pal.inkFaint, size: 11),
          ),
          const SizedBox(height: 8),
          for (final entry in _sources.entries)
            SwitchListTile(
              value: selected.contains(entry.key),
              onChanged: (v) {
                final next = Set<String>.from(selected);
                if (v) {
                  next.add(entry.key);
                } else {
                  next.remove(entry.key);
                }
                controller.setTodoSyncSources(next);
              },
              contentPadding: EdgeInsets.zero,
              title: Text(entry.value.title),
              subtitle: Text(
                entry.value.desc,
                style: const TextStyle(fontSize: 12, color: Pal.inkFaint),
              ),
              activeThumbColor: Pal.accent,
            ),
          const Divider(height: 32),
          Text(
            '同步时机',
            style: labelCaps(color: Pal.inkFaint, size: 11),
          ),
          const SizedBox(height: 10),
          const Text(
            '每次打开待办页会自动同步一次；作业与考试按「课程 + 编号」去重，'
            '不会重复生成。已手动勾选完成的条目不会被覆盖。',
            style: TextStyle(fontSize: 12.5, height: 1.65, color: Pal.inkSoft),
          ),
          const SizedBox(height: 22),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('回到待办页会自动同步一次')),
              );
            },
            icon: const Icon(Icons.sync, size: 18),
            label: const Text('知道了'),
          ),
        ],
      ),
    );
  }
}
