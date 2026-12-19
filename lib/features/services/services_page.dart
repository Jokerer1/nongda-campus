import 'package:flutter/material.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/feature_registry.dart';
import 'package:nongda/core/remote_config.dart';
import 'package:nongda/core/telemetry.dart';
import 'package:nongda/theme/app_theme.dart';

/// 服务入口：按「学习」和「生活」分组，入口表见 [FeatureRegistry]。
class ServicesPage extends StatefulWidget {
  const ServicesPage({super.key});

  @override
  State<ServicesPage> createState() => _ServicesPageState();
}

class _ServicesPageState extends State<ServicesPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      CampusScope.of(context).ensureNoticesLoaded();
    });
  }

  /// 服务入口点击：先看熔断，再打 page_open，最后跳转。
  void _openEntry(FeatureEntry e) {
    if (RemoteConfig.instance.isDisabledAny([e.key, ...e.aliases])) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该功能维护中，请稍后再试')),
      );
      return;
    }
    Telemetry.track('page_open', page: e.key);
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => e.builder()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unread = CampusScope.of(context).unreadNoticeCount;
    return Scaffold(
      appBar: AppBar(title: const Text('服务')),
      body: ListenableBuilder(
        listenable: RemoteConfig.instance,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 32),
            children: [
              _Section(
                title: '学习',
                entries: FeatureRegistry.study,
                badges: {'通知': unread},
                onTapEntry: _openEntry,
              ),
              const SizedBox(height: 26),
              _Section(
                title: '生活',
                entries: FeatureRegistry.life,
                onTapEntry: _openEntry,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.entries,
    required this.onTapEntry,
    this.badges = const {},
  });

  final String title;
  final List<FeatureEntry> entries;
  final Map<String, int> badges;
  final void Function(FeatureEntry) onTapEntry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.labelSmall),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.82,
          children: [
            for (final e in entries)
              _Tile(
                icon: e.icon,
                label: e.title,
                badge: badges[e.title] ?? 0,
                disabled:
                    RemoteConfig.instance.isDisabledAny([e.key, ...e.aliases]),
                onTap: () => onTapEntry(e),
              ),
          ],
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badge = 0,
    this.disabled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int badge;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Pal.paper,
                  border: Border.all(color: Pal.rule),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Icon(icon, size: 22, color: disabled ? Pal.inkFaint : Pal.ink),
              ),
              if (badge > 0)
                Positioned(
                  right: -5,
                  top: -5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    constraints: const BoxConstraints(minWidth: 17),
                    decoration: BoxDecoration(
                      color: Pal.accent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      badge > 99 ? '99+' : '$badge',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
          ),
          if (disabled)
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Text(
                '维护中',
                textAlign: TextAlign.center,
                maxLines: 1,
                style: TextStyle(fontSize: 10, height: 1.2, color: Pal.accent),
              ),
            ),
        ],
      ),
    );
  }
}
