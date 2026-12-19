import 'package:flutter/material.dart';
import 'package:nongda/features/webapp/webapp_page.dart';

/// 体育馆预约：超星场馆预约 H5（智慧湘农 / openPcApp 容器入口）。
///
/// 新版入口（reserve.chaoxing.com 直链）受跨域限制（CORS）暂不可用，
/// 因此固定使用旧入口，底部仅保留不可用说明，不再提供切换。
class SportsPage extends StatefulWidget {
  const SportsPage({super.key});

  @override
  State<SportsPage> createState() => _SportsPageState();
}

class _SportsPageState extends State<SportsPage> {
  void _showUnavailableNotice() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新版入口暂不可用'),
        content: const Text(
          '新版入口受跨域限制（CORS）暂不可用，已继续使用智慧湘农入口。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: WebAppPage.site('sports'),
          ),
          SafeArea(
            top: false,
            child: Material(
              color: theme.colorScheme.surface,
              child: InkWell(
                onTap: _showUnavailableNotice,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: theme.dividerColor),
                    ),
                  ),
                  child: Text(
                    '新版入口（暂不可用）',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
