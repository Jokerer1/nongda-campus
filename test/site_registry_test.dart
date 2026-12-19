import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/site_registry.dart';
import 'package:nongda/features/webapp/webapp_page.dart';

/// 迁移前各站点内联在业务页面里的 URL / 标志，用于逐项核对无回归。
const _jxpjCss = '''
html, body { min-width: 0 !important; overflow-x: hidden !important; }
#basic_layout_div { min-width: 0 !important; width: 100% !important; display: block !important; }
#basic_layout_div > aside,
#basic_layout_div aside.ant-layout-sider { display: none !important; }
#basic_layout_div > section { width: 100% !important; min-width: 0 !important; margin-left: 0 !important; }
#basic_layout_div .ant-layout { min-width: 0 !important; }
#basic_layout_div main.ant-layout-content,
#basic_layout_div .ant-layout-content {
  margin-left: 0 !important; width: 100% !important; min-width: 0 !important;
}
#basic_layout_div .ant-table { font-size: 13px !important; }
#basic_layout_div .ant-table-thead th,
#basic_layout_div .ant-table-tbody td { padding: 8px 6px !important; }
#root [class*="globalFooter"] { display: none !important; }
#root [class*="pageConsulting"] { display: none !important; }
''';

void main() {
  test('站点 id 唯一且非空，标题非空', () {
    final ids = <String>{};
    for (final site in SiteRegistry.all) {
      expect(site.id.trim(), isNotEmpty);
      expect(site.title.trim(), isNotEmpty, reason: '${site.id} 缺标题');
      expect(ids.add(site.id), isTrue, reason: '重复 id: ${site.id}');
      expect(site.id, matches(RegExp(r'^[a-z][a-z0-9_]*$')));
    }
    expect(SiteRegistry.all, isNotEmpty);
  });

  test('已登记站点的 URL 合法', () {
    for (final site in SiteRegistry.all) {
      final url = site.url;
      if (url == null) continue; // 运行时解析的站点在下面的用例里单独核对
      final uri = Uri.tryParse(url);
      expect(uri, isNotNull, reason: '${site.id} URL 无法解析: $url');
      expect(uri!.scheme, 'https', reason: '${site.id} 必须 https');
      expect(uri.host, isNotEmpty, reason: '${site.id} 缺 host');
      expect(url.contains(' '), isFalse, reason: '${site.id} URL 含空格');
    }
  });

  test('运行时解析 URL 的站点：默认无静态 URL，传入后可用', () {
    for (final id in ['finpay', 'campus_card']) {
      final site = SiteRegistry.byId(id);
      expect(site.url, isNull, reason: '$id 入口应由运行时提供');
      expect(site.resolveUrl, throwsStateError);
      expect(
        site.resolveUrl('https://fin-serv.hunau.edu.cn/mobile/'),
        'https://fin-serv.hunau.edu.cn/mobile/',
      );
    }
  });

  test('迁移的站点都能按 id 取到', () {
    for (final id in [
      'xuegong',
      'jxpj',
      'finpay',
      'sports',
      'sam',
      'campus_bus',
      'campus_card',
    ]) {
      expect(SiteRegistry.contains(id), isTrue, reason: '$id 未登记');
      expect(SiteRegistry.byId(id).id, id);
      expect(SiteRegistry.maybeById(id), isNotNull);
    }
    expect(SiteRegistry.maybeById('no_such_site'), isNull);
    expect(() => SiteRegistry.byId('no_such_site'), throwsStateError);
  });

  test('关键站点 url 与标志位与迁移前一致', () {
    // 学工系统（原 services_page 内联，未迁移调用点，但登记项须一致）
    final xuegong = SiteRegistry.byId('xuegong');
    expect(xuegong.title, '学工系统');
    expect(
      xuegong.url,
      'https://v1.chaoxing.com/appInter/openPcApp?mappId=6336614',
    );
    expect(xuegong.chaoxing, isTrue);
    expect(xuegong.casCookie, isTrue);
    expect(xuegong.desktop, isFalse);
    expect(xuegong.css, '');

    // 教学评价（原 services_page 内联）
    final jxpj = SiteRegistry.byId('jxpj');
    expect(jxpj.title, '教学评价');
    expect(
      jxpj.url,
      'https://v1.chaoxing.com/appInter/openPcApp?mappId=8056745',
    );
    expect(jxpj.chaoxing, isTrue);
    expect(jxpj.casCookie, isTrue);
    expect(jxpj.desktop, isTrue);
    expect(jxpj.css, _jxpjCss);

    // 缴费（原 finpay_page.dart）
    final finpay = SiteRegistry.byId('finpay');
    expect(finpay.title, '校园网充值');
    expect(finpay.casCookie, isFalse);
    expect(finpay.chaoxing, isFalse);
    expect(finpay.desktop, isFalse);
    expect(finpay.zoom, isNull);
    expect(finpay.autoTapText, '学生网费');
    expect(finpay.css, '');
    expect(finpay.userAgent, isNull);
    expect(finpay.seedFinServCookies, isFalse);

    // 体育馆预约（原 sports_page.dart）
    final sports = SiteRegistry.byId('sports');
    expect(sports.title, '体育馆预约');
    expect(
      sports.url,
      'https://v1.chaoxing.com/appInter/openPcApp?mappId=18418170',
    );
    expect(sports.chaoxing, isTrue);
    expect(sports.casCookie, isTrue);
    expect(sports.desktop, isFalse);
    expect(sports.zoom, isNull);
    expect(sports.css, '');

    // SAM 自助（原 sam_page.dart）
    final sam = SiteRegistry.byId('sam');
    expect(sam.title, '校园网充值');
    expect(
      sam.url,
      'https://sam.hunau.edu.cn/selfservice/module/selfmobileservice/web/'
      'index_self_mobile.jsf',
    );
    expect(sam.zoom, 0.55);
    expect(sam.casCookie, isTrue);
    expect(sam.chaoxing, isFalse);
    expect(sam.desktop, isFalse);
    expect(sam.css, '');

    // 宝宝巴士（原校园地图，campus_bus_h5_page.dart）
    final bus = SiteRegistry.byId('campus_bus');
    expect(bus.title, '宝宝巴士');
    expect(bus.url, 'https://bus.jingzhixx.com/h5/');
    expect(bus.casCookie, isFalse);
    expect(bus.chaoxing, isFalse);
    expect(bus.zoom, isNull);

    // 校园卡 H5（原 campus_card_web_page.dart）
    final card = SiteRegistry.byId('campus_card');
    expect(card.title, '校园卡');
    expect(card.casCookie, isTrue);
    expect(card.seedFinServCookies, isTrue);
    expect(card.chaoxing, isFalse);
    expect(card.desktop, isFalse);
    expect(card.zoom, isNull);
    expect(
      card.userAgent,
      'Mozilla/5.0 (Linux; Android 16; MEIZU 20 Build/BQ2A.251110.001-BP2A.250605.031.A3; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/147.0.7727.55 '
      'Mobile Safari/537.36 (device:MEIZU 20) Language/zh_CN '
      'com.chaoxing.mobile.hunannongyedaxue/ChaoXingStudy_1000257_5.3_android_phone_53_234 (Kalimdor)',
    );
  });

  test('WebAppPage.site 按配置构造且保留兼容旧构造函数', () {
    final sports = WebAppPage.site('sports');
    expect(sports.title, '体育馆预约');
    expect(
      sports.url,
      'https://v1.chaoxing.com/appInter/openPcApp?mappId=18418170',
    );
    expect(sports.chaoxing, isTrue);

    final sam = WebAppPage.site('sam');
    expect(sam.zoom, 0.55);
    expect(
      sam.url,
      'https://sam.hunau.edu.cn/selfservice/module/selfmobileservice/web/'
      'index_self_mobile.jsf',
    );

    final card = WebAppPage.site(
      'campus_card',
      url: 'https://fin-serv.hunau.edu.cn/mobile/#/openHomePage?openid=x',
    );
    expect(card.url, contains('openHomePage'));
    expect(card.seedFinServCookies, isTrue);
    expect(card.userAgent, startsWith('Mozilla/5.0 (Linux; Android 16; MEIZU 20'));

    final finpay = WebAppPage.site('finpay', url: 'https://cwcx.example/mobile');
    expect(finpay.title, '校园网充值');
    expect(finpay.autoTapText, '学生网费');
    expect(finpay.casCookie, isFalse);

    expect(() => WebAppPage.site('finpay'), throwsStateError);

    // 旧构造函数完全兼容
    const legacy = WebAppPage(
      title: '旧入口',
      url: 'https://example.hunau.edu.cn/',
      chaoxing: true,
    );
    expect(legacy.title, '旧入口');
    expect(legacy.url, 'https://example.hunau.edu.cn/');
    expect(legacy.chaoxing, isTrue);
    expect(legacy.casCookie, isTrue);
  });
}
