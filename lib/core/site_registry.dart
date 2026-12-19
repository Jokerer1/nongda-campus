/// WebView 站点配置表。
///
/// 所有通过 [WebAppPage] 打开的站点集中登记在这里：标题、入口地址、
/// 登录态标志、注入 CSS / UA 等。业务页面只按 id 取配置，不再各自
/// 内联一份参数。
///
/// [SiteConfig.url] 为 `null` 表示入口在运行时才能确定（缴费换票得到的
/// 地址、校园卡带 openid 的地址），构造页面时必须传入 `url`。
class SiteConfig {
  const SiteConfig({
    required this.id,
    required this.title,
    this.url,
    this.chaoxing = false,
    this.casCookie = true,
    this.css = '',
    this.zoom,
    this.stayOnHosts = const <String>[],
    this.desktop = false,
    this.autoTapText,
    this.userAgent,
    this.seedFinServCookies = false,
  });

  /// 站点唯一标识，业务侧通过它从 [SiteRegistry] 取配置。
  final String id;

  /// 顶栏标题。
  final String title;

  /// 入口地址；`null` 表示运行时解析后由调用方传入。
  final String? url;

  /// 站点在超星域下（学工、体育馆预约）。CAS 登录态到位后
  /// fysso 会自己把超星登录态换回来，不需要额外处理。
  final bool chaoxing;

  /// 先把学校 CAS 的 cookie 写进 sso.hunau.edu.cn，免二次登录。
  final bool casCookie;

  /// 追加在基础样式后面的 CSS，用来隐藏站点自己的头部/底部。
  final String css;

  /// 站点是纯 PC 布局时传缩放比（如 0.38）：整页等比缩小塞进手机屏。
  final double? zoom;

  /// 允许留在容器内的域名后缀；空表示不限制。
  final List<String> stayOnHosts;

  /// 用桌面 UA。
  final bool desktop;

  /// 到站后自动点一次文字完全匹配的入口（如缴费大厅的「学生网费」）。
  final String? autoTapText;

  /// 站点显式要求的 UA（如校园卡 H5 要超星 App 的 UA）。为空用默认移动 UA。
  final String? userAgent;

  /// 把 cookie jar 里 fin-serv 域的 cookie（含 HttpOnly 的 JSESSIONID）
  /// 经系统 CookieManager 注入 WebView。
  final bool seedFinServCookies;

  /// 解析入口地址：优先用运行时传入的 [runtimeUrl]，否则用静态配置。
  /// 两者都没有时抛 [StateError]。
  String resolveUrl([String? runtimeUrl]) {
    final resolved = runtimeUrl ?? url;
    if (resolved == null || resolved.isEmpty) {
      throw StateError('站点 $id 的 URL 需在运行时提供');
    }
    return resolved;
  }
}

/// 站点注册表：按 id 取配置，或取全部站点列表。
class SiteRegistry {
  SiteRegistry._();

  static const List<SiteConfig> all = <SiteConfig>[
    SiteConfig(
      id: 'xuegong',
      title: '学工系统',
      // 智慧湘农走的就是这个超星容器入口（mappId=6336614），
      // 由它自己携带超星登录态跳 xgxt。
      url: 'https://v1.chaoxing.com/appInter/openPcApp?mappId=6336614',
      chaoxing: true,
    ),
    SiteConfig(
      id: 'jxpj',
      title: '教学评价',
      // 与智慧湘农一致：openPcApp mappId=8056745（内部会转 jxpj 麦可思平台）。
      url: 'https://v1.chaoxing.com/appInter/openPcApp?mappId=8056745',
      chaoxing: true,
      // jxpj 看到移动 UA 会把 /user/init?token=… 重定向到 wx 登录页，
      // 先用桌面 UA 走完带 token 的 PC 入口。
      desktop: true,
      css: _jxpjCss,
    ),
    SiteConfig(
      id: 'finpay',
      title: '校园网充值',
      // 缴费地址每次进页面由 FinPayPage 自动换票得到，运行时传入。
      casCookie: false,
      // 缴费大厅默认先给首页（家属区网费/学生网费/党费…），
      // 自动点进「学生网费」，不让用户先看一层学校门户首页。
      autoTapText: '学生网费',
    ),
    SiteConfig(
      id: 'sports',
      title: '体育馆预约',
      // 新版入口受跨域限制（CORS）暂不可用，固定使用旧入口。
      url: 'https://v1.chaoxing.com/appInter/openPcApp?mappId=18418170',
      chaoxing: true,
    ),
    SiteConfig(
      id: 'sam',
      title: '校园网充值',
      // 桌面版 /selfservice/ 是 frameset，移动版才是带数据的单页。
      url: 'https://sam.hunau.edu.cn/selfservice/module/selfmobileservice/web/'
          'index_self_mobile.jsf',
      zoom: 0.55,
    ),
    SiteConfig(
      id: 'campus_bus',
      title: '宝宝巴士',
      // 实际入口会在后面拼 lat/lng 参数，由调用方传入运行时 URL。
      url: 'https://bus.jingzhixx.com/h5/',
      casCookie: false,
    ),
    SiteConfig(
      id: 'campus_card',
      title: '校园卡',
      // 带 openid 的移动服务平台地址，运行时由 CampusCardWebPage 解析传入。
      // 页面会检查是不是超星 App 的 WebView。
      userAgent:
          'Mozilla/5.0 (Linux; Android 16; MEIZU 20 Build/BQ2A.251110.001-BP2A.250605.031.A3; wv) '
          'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/147.0.7727.55 '
          'Mobile Safari/537.36 (device:MEIZU 20) Language/zh_CN '
          'com.chaoxing.mobile.hunannongyedaxue/ChaoXingStudy_1000257_5.3_android_phone_53_234 (Kalimdor)',
      casCookie: true,
      seedFinServCookies: true,
    ),
  ];

  static final Map<String, SiteConfig> _byId = <String, SiteConfig>{
    for (final s in all) s.id: s,
  };

  /// 按 id 取站点配置；未登记时抛 [StateError]。
  static SiteConfig byId(String id) {
    final config = _byId[id];
    if (config == null) {
      throw StateError('未登记的站点 id: $id');
    }
    return config;
  }

  /// 按 id 取站点配置；未登记返回 null。
  static SiteConfig? maybeById(String id) => _byId[id];

  /// 是否已登记该 id。
  static bool contains(String id) => _byId.containsKey(id);
}

/// jxpj（麦可思教学评价）PC 版适配：去掉深蓝侧栏，放开 1360px 最小宽度，
/// 让主区域铺满手机屏；表格列多时在 antd 自己的滚动容器里横向滑动。
/// 全仓唯一一份：功能入口表通过 `WebAppPage.site('jxpj')` 取这里。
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
