import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'changelog_page.dart' show kAppVersion;

/// 项目介绍整页：图标、名字、标语、正文、隐私说明、版权与条款、署名、版本号。
/// 结构照 DayMark 的 ProjectIntroScreen：从上到下按「这是什么」的顺序读，
/// 图标 104dp 居中，正文左对齐，署名与版本号收尾。
class ProjectIntroPage extends StatelessWidget {
  const ProjectIntroPage({super.key});

  static const List<String> _body = <String>[
    '湖南农业大学一个个人制作的校园助手，把课表、成绩、一卡通、校园网充值、'
        '教学评价、图书馆等常用服务收到一处。个人制作，非官方，与学校官方无关。',
    '登录走学校统一身份认证（芯盾 CIMS）：密码在本机做完 RSA 加密后'
        '直连 sso.hunau.edu.cn，不经过任何第三方服务器；会话 cookie 用'
        '系统密钥库加密后存本机，退出登录即销毁。',
    '课表、成绩、考试、作业、通知来自移动教务；校园卡与电费来自一卡通与缴费平台；'
        '图书馆座位来自图书馆预约系统；部分站点通过应用内网页打开学校官方页面。',
    '更新检查、反馈、崩溃与匿名事件统计走作者自建服务 fufubot.xyz/nongda，'
        '仅用于排障与版本统计，不包含学号、姓名、密码等登录凭据。',
  ];

  static const String _terms =
      '© 2026 农大校园项目作者（Jokerer1）。本项目以 MIT 许可开源；'
      '基于自在东湖（ChillEast，MIT，Copyright (c) 2026 SoilZhu）二次开发。'
      '第三方组件许可见项目根目录 NOTICE。';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('项目介绍')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
        children: <Widget>[
          Center(
            child: Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(
                color: Pal.ink,
                borderRadius: BorderRadius.circular(30),
              ),
              child: const Icon(
                Icons.school_outlined,
                size: 54,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Center(
            child: Text(
              '农大校园',
              style: TextStyle(
                fontSize: 24,
                height: 1.3,
                fontWeight: FontWeight.w700,
                color: Pal.ink,
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Center(
            child: Text(
              '一个为农大同学做的校园助手。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, height: 1.5, color: Pal.inkSoft),
            ),
          ),
          const SizedBox(height: 18),
          for (final p in _body)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text(
                p,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.75,
                  color: Pal.ink,
                ),
              ),
            ),
          const SizedBox(height: 6),
          const Text(
            '版权与使用条款',
            style: TextStyle(
              fontSize: 15,
              height: 1.5,
              fontWeight: FontWeight.w700,
              color: Pal.ink,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            _terms,
            style: TextStyle(fontSize: 13, height: 1.75, color: Pal.inkSoft),
          ),
          const SizedBox(height: 22),
          const Center(
            child: Text(
              '农大校园 · 个人制作',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Pal.inkSoft),
            ),
          ),
          const SizedBox(height: 14),
          Center(
            child: Text(
              '版本 $kAppVersion',
              style: const TextStyle(fontSize: 12, color: Pal.inkFaint),
            ),
          ),
        ],
      ),
    );
  }
}
