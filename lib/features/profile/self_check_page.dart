import 'dart:io';

import 'package:nongda_core/nongda_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart' show humanize;
import 'package:nongda/core/log_redactor.dart';
import 'package:nongda/core/semester_picker.dart';
import 'package:nongda/theme/app_theme.dart';
import 'package:nongda/features/profile/funding_probe.dart';
import 'package:path_provider/path_provider.dart';

/// 接口自检：依次探四条链路，哪条红了一眼看见。
/// 排查「页面看着有数据其实是旧的」「某个功能突然坏了」时先跑这个。
class SelfCheckPage extends StatefulWidget {
  const SelfCheckPage({super.key});

  @override
  State<SelfCheckPage> createState() => _SelfCheckPageState();
}

class _Probe {
  const _Probe(this.name, this.detail, this.ok);

  final String name;
  final String detail;
  final bool ok;
}

class _SelfCheckPageState extends State<SelfCheckPage> {
  final List<_Probe> _probes = <_Probe>[];
  List<(String, String)> _portalApps = <(String, String)>[];
  bool _running = false;
  String _startedAt = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    if (_running) return;
    final controller = CampusScope.of(context);
    final api = controller.api;
    setState(() {
      _running = true;
      _probes.clear();
      _portalApps = <(String, String)>[];
      _startedAt = DateTime.now().toString().split('.').first;
    });

    Future<void> step(
      String name,
      Future<String> Function() fn, {
      int seconds = 12,
    }) async {
      try {
        final detail = await fn().timeout(Duration(seconds: seconds));
        if (!mounted) return;
        setState(() => _probes.add(_Probe(name, detail, true)));
      } catch (e) {
        if (!mounted) return;
        setState(() => _probes.add(_Probe(name, humanize(e), false)));
      }
    }

    await step('网络环境', _netProbe);
    await step('登录态', () async {
      await api.sessionManager.ensureAuthenticated();
      final name = api.sessionManager.identity?.realName ?? '';
      return name.isEmpty ? '会话有效' : '会话有效 · $name';
    });
    await step('教务（宿舍）', () async {
      final dorm = await api.dormitory.fetchDormitoryInfo();
      if (!dorm.isAssigned) return '通，但没有宿舍信息';
      final parts = [dorm.building, dorm.room]
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toList();
      return parts.isEmpty ? '通 · 宿舍已分配' : '通 · ${parts.join(' ')}';
    });
    await step('一卡通', () async {
      final info = await api.campusCard.fetchRechargeInfo(forceRefresh: true);
      final balance = info.balance;
      return balance.isEmpty ? '通，余额为空' : '通 · 余额 $balance';
    });
    await step('缴费', () async {
      final areas = await api.electricity.getAreas();
      return '通 · ${areas.length} 个片区';
    });
    await step('电表绑定', () async {
      final rooms = await api.electricity.getSavedRooms(maxSlots: 2);
      final bound = rooms.where((r) => r != null).length;
      return bound == 0 ? '尚未绑定任何电表' : '已绑定 $bound 个电表';
    });

    await step('成绩', () async {
      final picked = await pickScores(
        api.scores,
        currentLabel: controller.semesterLabel,
      );
      if (picked == null) return '通，但没有学期列表';
      final scores = picked.scores;
      final head = scores.isEmpty
          ? '学期 ${picked.semester.id} 下 0 门课'
          : '学期 ${picked.semester.id} 下 ${scores.length} 门课，'
              '首门 ${scores.first.courseName}';
      return '通 · ${picked.semesters.length} 个学期；$head';
    });
    await step('考试安排', () async {
      final list = await api.exams.fetchExams();
      return '通 · ${list.length} 场';
    });
    await step('作业', () async {
      final list = await api.homework.fetchHomeworkList(
        studentId: controller.username,
      );
      return '通 · ${list.length} 条';
    });
    await step('通知', () async {
      final r = await api.notices.fetchMessageList();
      return '通 · ${r.messages.length} 条';
    });
    await step('问卷', () async {
      final list = await api.questionnaire.fetchList();
      return '通 · ${list.length} 份';
    });
    await step('空教室', () async {
      final opts = await api.classrooms.fetchOptions();
      return '通 · ${opts.buildings.length} 个楼栋、'
          '${opts.nodes.length} 个节点、${opts.roomTypes.length} 种教室';
    });
    await step('图书馆座位', () async {
      final idx = await api.library.fetchIndexData();
      return '通 · 进行中 ${idx.curReserves.length} 条、'
          '近期待 ${idx.nearReserves.length} 条';
    });
    await step('报修', () async {
      final list = await api.repair.fetchOrders(ongoing: true);
      return '通 · ${list.length} 条进行中';
    });
    await step('账单', () async {
      final now = DateTime.now();
      String fmt(DateTime d) =>
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final list = await api.transactions.queryTransactions(
        beginDate: fmt(now.subtract(const Duration(days: 7))),
        endDate: fmt(now),
        tradeType: TransactionType.all.value,
      );
      return '通 · 近 7 天 ${list.length} 笔';
    });

    // 门户与 WebVPN 都是多跳链路（CAS → 业务域 → 接口），一次要走
    // 五六次请求，12 秒根本不够，会被统一超时误判成「不通」。
    await step('门户应用清单', () async {
      final apps = await _fetchPortalApps(api);
      if (apps.isEmpty) return '拿到了，但没有应用条目';
      _portalApps = [..._portalApps, ...apps];
      // 这一行以前报的是「几条线索」，下面却列着几十个应用，两个数看着像打架。
      // 直接抠出 /app/list 那行里的「N 项」，报应用数。
      final n = RegExp(r'(\d+) 项').firstMatch(apps.first.$1)?.group(1);
      if (n == null || n == '0') {
        // /app/list 回 401 时 body 里就是「未登录或登陆信息已过期」，
        // 那是 CAS 会话没了（农大 CAS 短时间反复重登会被节流），
        // 不是门户接口坏了，直接说清楚，别让人以为要重装。
        if (apps.any((e) => e.$2.contains('未登录'))) {
          return '门户说未登录（CAS 会话过期或被节流），过一会儿再跑';
        }
        return '见下方列表';
      }
      return '$n 个应用，见下方列表';
    }, seconds: 60);
    await step('门户全量应用', () async {
      final r = await probePortal(api);
      _portalApps = [..._portalApps, ...r];
      return r.isEmpty ? '没拿到内容' : '${r.length} 条线索，见下方列表';
    }, seconds: 60);
    await step('WebVPN（纯 HTTP 换票）', () async {
      final r = await probeWebvpn(api);
      _portalApps = [..._portalApps, ...r];
      if (r.isEmpty) throw StateError('没拿到结果');
      // 有票不算通、隧道通了才算通、SAM 有入口才是真能用——三级分开报，
      // 免得再出现「看着成功其实没通」或反过来。
      final body = r.map((e) => e.$2).join('\n');
      if (body.contains('✅ 网关接了')) return '✅ VPN 通 · SAM 有代理入口';
      if (body.contains('✅ 取到内网内容')) return '✅ 隧道通 · SAM 入口待定';
      // 2026-12-14 真机定论：网关把内网 CAS 一起代理进隧道，纯 HTTP 换票
      // 一定停在 /https/<webvpn自身hex>/cas/login。这不是故障，也不再报红，
      // 真正的登录在「校园网充值」里用 WebView 自动填表完成。
      if (body.contains('/https/') || body.contains('cas/login')) {
        return '网关要求登录（会话在隧道内建）；实际由「校园网充值」自动填表';
      }
      throw StateError('没拿到结果');
    }, seconds: 200);


    if (!mounted) return;
    setState(() => _running = false);
    _dumpReport();
  }

  /// 网络环境：先看连的是 wifi 还是流量，再让系统解析几个关键域名。
  ///
  /// 校内域名挂在两套 DNS 上：连校园网时解析到 10.x 内网地址、只有校内
  /// 可达；走流量时运营商给的是公网（可能只有 IPv6）。这一条能一眼分开
  /// 「链路不通」和「接口真的坏了」，省得把环境问题当成功能坏了。
  Future<String> _netProbe() async {
    final buf = <String>[];
    try {
      final ifs = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      final kinds = <String>{};
      for (final i in ifs) {
        final n = i.name.toLowerCase();
        if (n.contains('wlan') || n.contains('wifi')) {
          kinds.add('WiFi');
        } else if (n.contains('rmnet') ||
            n.contains('ccmni') ||
            n.contains('pdp') ||
            n.contains('radio')) {
          kinds.add('流量');
        }
      }
      buf.add(
        kinds.isEmpty
            ? '网卡 ${ifs.map((e) => e.name).join('/')}'
            : '当前网络 ${kinds.join('+')}',
      );
    } catch (e) {
      buf.add('网卡读取失败 ${e.runtimeType}');
    }
    for (final host in const [
      'sam.hunau.edu.cn',
      'sso.hunau.edu.cn',
      'portal.hunau.edu.cn',
      'fin-serv.hunau.edu.cn',
    ]) {
      try {
        final addrs =
            await InternetAddress.lookup(host).timeout(const Duration(seconds: 4));
        final v4 = addrs
            .where((a) => a.type == InternetAddressType.IPv4)
            .map((a) => a.address)
            .toList();
        final v6 = addrs
            .where((a) => a.type == InternetAddressType.IPv6)
            .map((a) => a.address)
            .toList();
        buf.add(
          '$host → ${v4.isEmpty ? '无 IPv4' : v4.join(',')}'
          '${v6.isEmpty ? '' : ' | ${v6.join(',')}'}',
        );
      } catch (e) {
        buf.add('$host → 解析失败 ${e.runtimeType}');
      }
    }
    return buf.join('\n');
  }

  /// 整份自检结果的纯文本：界面、剪贴板、落盘共用一份，避免三处漂移。
  String _reportText() {
    final buf = StringBuffer('农大校园 · 接口自检 $_startedAt\n');
    for (final p in _probes) {
      buf.writeln('${p.ok ? '[OK]  ' : '[FAIL]'} ${p.name}：${p.detail}');
    }
    // 还在跑的时候点复制，报告是半截的——上一次真机上就少了门户全量与
    // WebVPN 两步，看着像功能缺失，其实只是没跑完。这里明写出来。
    if (_running && _probes.isNotEmpty) {
      buf.writeln();
      buf.writeln('⚠ 自检仍在进行中，以上 ${_probes.length} 项是当前进度；'
          '进度条走完再复制才是完整 18 项。');
    }
    if (_portalApps.isNotEmpty) {
      buf.writeln();
      buf.writeln('===== 门户线索 ${_portalApps.length} 条 =====');
      for (final e in _portalApps) {
        buf.writeln('— ${e.$1}');
        buf.writeln(e.$2);
      }
    }
    return buf.toString();
  }

  /// 一键复制，直接粘进聊天就能看。
  Future<void> _copyAll() async {
    await Clipboard.setData(ClipboardData(text: _reportText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制 ${_probes.length} 条结果'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// 仅调试构建把脱敏后的自检结果落到应用私有目录。
  Future<void> _dumpReport() async {
    if (!kDebugMode) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      await File('${dir.path}/selfcheck.txt')
          .writeAsString(redactSensitiveText(_reportText()));
    } catch (_) {}
  }

  /// 读取门户「全部应用」的数据源，把每个应用的名称与链接摊平。
  ///
  /// 这里的价值不在界面：后面接教学评价、学工、缴费、体育馆时，
  /// 真实入口地址就藏在这个接口里，不用逐个去猜。
  Future<List<(String, String)>> _fetchPortalApps(CampusApi api) async {
    final out = <(String, String)>[];
    // 逐跳跟随 CAS，记录每一跳的状态码 / 域 / 是否下发 cookie。
    // 只有把这条链打出来，才能区分「CAS 不认会话」「service 被拒」「jar 没存」。
    final trace = <String>[];
    var cur = Uri.parse(
      'https://sso.hunau.edu.cn/cas/login'
      '?service=https%3A%2F%2Fportal.hunau.edu.cn%2Ffusion%2Fcas%2Flogin',
    );
    for (var i = 0; i < 8; i++) {
      late final Response<dynamic> r;
      try {
        r = await api.sessionDio.dio.getUri<dynamic>(
          cur,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (s) => s != null && s < 500,
          ),
        );
      } catch (e) {
        trace.add('$i 异常 ${cur.host} ${e.runtimeType}');
        break;
      }
      // set-cookie 可能是多值，Headers.value() 会抛异常，必须取列表长度。
      final cookies = r.headers['set-cookie'];
      final hasCookie = cookies != null && cookies.isNotEmpty;
      trace.add('$i ${r.statusCode} ${cur.host}${cur.path}${hasCookie ? ' +cookie${cookies.length}' : ''}');
      final loc = r.headers.value('location');
      if (loc == null || loc.isEmpty) break;
      final next = cur.resolve(loc);
      if (next == cur) break;
      // 门户签票成功后会被甩到超星的 passport（passport2-api.chaoxing.com），
      // 那一跳对拿 workspace 没用，反而会抛异常。只在 hunau 域内跟。
      if (!next.host.endsWith('hunau.edu.cn')) {
        trace.add('$i 跳出校外 ${next.host}，停止跟随');
        break;
      }
      cur = next;
    }
    // 先回一行链路摘要，方便一眼看出卡在第几跳。
    // 注意：这条放在最后加，否则它会让下面的 out.isEmpty 兜底失效，
    // workspace 的原始响应就永远打不出来了。

    final resp = await api.sessionDio.dio.get<dynamic>(
      'https://portal.hunau.edu.cn/fusion/workspace',
      options: Options(
        responseType: ResponseType.json,
        validateStatus: (s) => s != null && s < 500,
        headers: const {'Accept': 'application/json'},
      ),
    );
    final data = resp.data;
    if (data == null) return [('原始', '空响应 ${resp.statusCode}')];

    void walk(dynamic node) {
      if (node is Map) {
        final name = (node['name'] ?? node['appName'] ?? node['title'] ?? '')
            .toString()
            .trim();
        var url = (node['url'] ?? node['link'] ?? node['appUrl'] ?? '')
            .toString()
            .trim();
        if (url.isEmpty) {
          final id = node['id'] ?? node['appId'];
          if (id != null) url = 'id=$id';
        }
        if (name.isNotEmpty && url.isNotEmpty) out.add((name, url));
        for (final v in node.values) {
          walk(v);
        }
      } else if (node is List) {
        for (final v in node) {
          walk(v);
        }
      }
    }

    walk(data);
    if (out.isEmpty) {
      final body = data.toString();
      out.add((
        '原始响应（${resp.statusCode}）',
        body.length > 600 ? body.substring(0, 600) : body,
      ));
    }

    // 门户首页 HTML：SPA 的真实数据接口常常写在页面里的 JS 配置中。
    try {
      final home = await api.sessionDio.dio.get<dynamic>(
        'https://portal.hunau.edu.cn/',
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 500,
          headers: const {
            'Accept': 'text/html,*/*',
            'Referer': 'https://portal.hunau.edu.cn/',
          },
        ),
      );
      final html = home.data?.toString() ?? '';
      out.add((
        '门户首页（${home.statusCode}，${html.length} 字符）',
        html.isEmpty ? '空响应' : '已拿到 HTML，见下方候选路径',
      ));
      // 从 HTML / JS 里把所有 /fusion/ 开头的路径抠出来去重，
      // workspace 已经 404 了，真实接口八成就在这些路径里。
      final paths = RegExp(r'["\x27](/fusion/[A-Za-z0-9_\-/\.]+)["\x27]')
          .allMatches(html)
          .map((m) => m.group(1)!)
          .where((p) => !p.contains('/css/') && !p.contains('/js/'))
          .toSet()
          .toList()
        ..sort();
      out.add((
        '候选路径（${paths.length}）',
        paths.isEmpty ? '首页里没抠到 /fusion/ 路径' : paths.take(40).join('\n'),
      ));

      // 工作台页面：应用九宫格通常在这里，把它的链接和标题抠出来。
      // 用 insert 放到最前面，避免界面只渲染前几条时被挤掉看不见。
      await api.sessionDio.dio.get<dynamic>(
        'https://portal.hunau.edu.cn/fusion/page/toWorkDesk',
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 500,
          headers: const {'Accept': 'text/html,*/*'},
        ),
      );
      // 应用清单的真接口在 /fusion/js/app.js 里：
      //   get("/app/list", data) -> res.data[{appName, appIcon, pcUrl, appId}]
      // 门户九宫格就是拿这个渲染的，pcUrl 即各系统入口。
      final appList = await api.sessionDio.dio.get<dynamic>(
        'https://portal.hunau.edu.cn/fusion/app/list',
        options: Options(
          responseType: ResponseType.json,
          validateStatus: (s) => s != null && s < 500,
          headers: const {
            'Accept': 'application/json, text/plain, */*',
            'X-Requested-With': 'XMLHttpRequest',
            'Referer': 'https://portal.hunau.edu.cn/fusion/page/toWorkDesk',
          },
        ),
      );
      final alData = appList.data;
      final apps = <String>[];
      void walkApps(dynamic node) {
        if (node is Map) {
          final name = (node['appName'] ?? node['name'] ?? '').toString().trim();
          var url =
              (node['pcUrl'] ?? node['appUrl'] ?? node['url'] ?? '').toString().trim();
          // 大部分应用条目没有 pcUrl：门户九宫格点开走的是 appId。
          // 之前只认 pcUrl/appUrl/url，26302 字符的响应里只挑出 3 个，
          // 界面上就显示「共 3 个应用」，把真实的几十个全漏了。
          if (url.isEmpty) {
            final id = node['appId'] ?? node['id'];
            if (id != null) url = 'appId=$id';
          }
          if (name.isNotEmpty && url.isNotEmpty) apps.add('$name → $url');
          for (final v in node.values) {
            walkApps(v);
          }
        } else if (node is List) {
          for (final v in node) {
            walkApps(v);
          }
        }
      }

      walkApps(alData);
      final rawApp = alData?.toString() ?? '';
      // 只 take(30) 会把后 30 项砍掉，目标项可能正好在里面。改成
      // 关键词命中项排最前，后面再跟全量，这样不用滚屏也能一眼看到。
      final hits = apps
          .where((a) =>
              a.contains('教学评价') ||
              a.contains('评教') ||
              a.contains('学工') ||
              a.contains('缴费') ||
              a.contains('财务') ||
              a.contains('收费') ||
              a.contains('支付') ||
              a.contains('账单') ||
              a.contains('校园卡') ||
              a.contains('体育馆') ||
              a.contains('体育'))
          .toList();
      out.insert(
        0,
        (
          '应用清单 /app/list（${appList.statusCode}，${apps.length} 项，命中 ${hits.length}）',
          apps.isEmpty
              ? (rawApp.isEmpty
                  ? '空响应'
                  : rawApp.substring(0, rawApp.length > 500 ? 500 : rawApp.length))
              : [
                  if (hits.isNotEmpty) '— 目标命中 —',
                  ...hits,
                  '— 全部 ${apps.length} 项 —',
                  ...apps.where((a) => !hits.contains(a)),
                ].join('\n'),
        ),
      );
    } catch (e) {
      out.add(('门户首页异常', e.toString()));
    }

    if (trace.isNotEmpty) out.add(('CAS 链路', trace.join('\n')));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('接口自检'),
        actions: [
          IconButton(
            tooltip: '复制结果',
            onPressed: _probes.isEmpty ? null : _copyAll,
            icon: const Icon(Icons.copy_all_outlined),
          ),
          IconButton(
            tooltip: '重新自检',
            onPressed: _running ? null : _run,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
        children: [
          Text(
            '依次探测网络环境、登录态与九条业务链路（教务、一卡通、缴费、'
            '成绩、考试、作业、通知、问卷、空教室、座位、报修、账单），'
            '再探门户与 WebVPN。红色表示这条不通。右上角「复制」把全部结果'
            '一次性拷进剪贴板，可直接粘出去。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: Pal.inkSoft,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 18),
          for (final p in _probes) _ProbeRow(probe: p),
          if (_running)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_portalApps.isNotEmpty) ...[
            const SizedBox(height: 6),
            const Divider(height: 24),
            Text(
              '门户应用清单（${_portalApps.length}）',
              style: theme.textTheme.labelMedium?.copyWith(
                color: Pal.inkSoft,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 10),
            for (final entry in _portalApps)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.$1,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      entry.$2,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Pal.inkFaint,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _ProbeRow extends StatelessWidget {
  const _ProbeRow({required this.probe});

  final _Probe probe;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              probe.ok ? Icons.check_circle_outline : Icons.error_outline,
              size: 17,
              color: probe.ok ? Pal.inkSoft : Pal.accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  probe.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Pal.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  probe.detail,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    height: 1.5,
                    color: probe.ok ? Pal.inkFaint : Pal.accent,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
