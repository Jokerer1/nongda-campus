import 'package:flutter/material.dart';
import 'package:nongda/app.dart';

import '../webapp/webapp_page.dart';

/// 校园卡「移动服务平台」H5。
///
/// 与上游一致：用校园卡 openid 直接进 fin-serv 的移动服务平台
/// （openHomePage?openid=…&usertype=2），WebView 用超星 App 的 UA。
/// 付款码、充值、挂失常驻页面仍走原生 [CardPage]。
class CampusCardWebPage extends StatefulWidget {
  const CampusCardWebPage({super.key});

  @override
  State<CampusCardWebPage> createState() => _CampusCardWebPageState();
}

class _CampusCardWebPageState extends State<CampusCardWebPage> {
  String? _url;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_url != null) return;
    _resolve();
  }

  Future<void> _resolve() async {
    final controller = CampusScope.read(context);
    final card = controller.api.campusCard;
    try {
      if (card.openid == null || card.openid!.isEmpty) {
        await controller.loadCardInfo();
      }
    } catch (_) {
      // 拿不到 openid 时退到 OAuth 入口地址，页面里再走一次登录。
    }
    if (!mounted) return;
    final url = card.getCampusCardHomeUrl();
    setState(() => _url = url);
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    if (url == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    // 标题、超星 App UA、casCookie、fin-serv cookie 注入均来自 SiteRegistry('campus_card')。
    return WebAppPage.site('campus_card', url: url);
  }
}
