import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda_core/nongda_core.dart';

class _NullElectricityDelegate implements ElectricitySessionDelegate {
  @override
  String? get openid => null;

  @override
  String? get idserial => null;

  @override
  Future<String?> ensureAuthenticated({bool force = false}) async => null;
}

void main() {
  group('CampusCardParser', () {
    test('extractOpenId 依次从 finalUri/body openHomePage/32位十六进制提取', () {
      expect(
        CampusCardParser.extractOpenId(
          '<html></html>',
          Uri.parse('https://fin-serv.hunau.edu.cn/AC/sso/home?openid=abc123XYZ'),
        ),
        'abc123XYZ',
      );
      expect(
        CampusCardParser.extractOpenId(
          '<a href="https://fin-serv.hunau.edu.cn/openHomePage?openid=bodyOpenId99">go</a>',
          Uri.parse('https://example.invalid/'),
        ),
        'bodyOpenId99',
      );
      expect(
        CampusCardParser.extractOpenId(
          '''<script>var openid="0123456789ABCDEF0123456789abcdef";</script>''',
          Uri.parse('https://example.invalid/'),
        ),
        '0123456789ABCDEF0123456789abcdef',
      );
      expect(
        CampusCardParser.extractOpenId(
          '<html></html>',
          Uri.parse('https://example.invalid/'),
        ),
        isNull,
      );
      expect(
        CampusCardParser.extractOpenId(
          '<html></html>',
          Uri.parse('https://example.invalid/?openid='),
        ),
        isNull,
      );
    });

    test('isErrorOrExpiredHtml 识别错误页/资源受限/CAS 与 requiredMarker 豁免', () {
      expect(
        CampusCardParser.isErrorOrExpiredHtml(
          'ok',
          realUri: Uri.parse('https://fin-serv.hunau.edu.cn/errorPage'),
        ),
        isTrue,
      );
      expect(CampusCardParser.isErrorOrExpiredHtml('资源受限'), isTrue);
      expect(CampusCardParser.isErrorOrExpiredHtml('页面丢失'), isTrue);
      expect(CampusCardParser.isErrorOrExpiredHtml('跳转到 cas/login'), isTrue);
      expect(CampusCardParser.isErrorOrExpiredHtml('统一身份认证'), isTrue);
      expect(
        CampusCardParser.isErrorOrExpiredHtml(
          '统一身份认证 付款码',
          requiredMarker: '付款码',
        ),
        isFalse,
      );
      expect(
        CampusCardParser.isErrorOrExpiredHtml(
          '付款码',
          realUri: Uri.parse('https://fin-serv.hunau.edu.cn/AC/card'),
          requiredMarker: '付款码',
        ),
        isFalse,
      );
    });

    test('parsePaymentCodeHtml 提取二维码 base64（去换行）、paycode 与 infoText', () {
      const html = '''
<img id="qrcode" class="qr" src="data:image/png;base64,AAAB
BBB" />
<input id="code" value="888888" />
<p class="bdb">张三：20240001 余额：128.50</p>
''';
      final parsed = CampusCardParser.parsePaymentCodeHtml(html);
      expect(parsed.qrBase64, 'AAABBBB');
      expect(parsed.paycode, '888888');
      expect(parsed.infoText, '张三：20240001 余额：128.50');

      final empty = CampusCardParser.parsePaymentCodeHtml('<html></html>');
      expect(empty.qrBase64, isNull);
      expect(empty.paycode, isNull);
      expect(empty.infoText, isNull);
    });

    test('parseInfoText 解析姓名/学号/余额并保留 openid，不匹配返回 null', () {
      final info = CampusCardParser.parseInfoText(
        '张三：20240001 余额：128.50',
        openid: 'openid-1',
      )!;
      expect(info.name, '张三');
      expect(info.idserial, '20240001');
      expect(info.balance, '128.50');
      expect(info.openid, 'openid-1');

      expect(CampusCardParser.parseInfoText('格式不对'), isNull);
      expect(CampusCardParser.parseInfoText('张三：20240001 没有余额字段'), isNull);
    });

    test('deepScanInfo 从 input 与余额标签兜底解析，缺姓名或学号返回 null', () {
      const html = '''
<input id="username" value="李四" />
<input name="idserial" value="20240002" />
<span>余额</span><span>66.80</span>
''';
      final info = CampusCardParser.deepScanInfo(html, openid: 'oid')!;
      expect(info.name, '李四');
      expect(info.idserial, '20240002');
      expect(info.balance, '66.80');
      expect(info.openid, 'oid');

      final fallback = CampusCardParser.deepScanInfo(
        '<input id="username" value="王五" /><input name="idserial" value="20240003" />',
        fallbackBalance: '9.90',
      )!;
      expect(fallback.balance, '9.90');
      expect(
        CampusCardParser.deepScanInfo(
          '<input id="username" value="王五" />12.34元',
        ),
        isNull,
      );
    });

    test('formatAmount 整数去小数、小数保留两位', () {
      expect(CampusCardParser.formatAmount(10), '10');
      expect(CampusCardParser.formatAmount(0), '0');
      expect(CampusCardParser.formatAmount(10.5), '10.50');
      expect(CampusCardParser.formatAmount(12.3), '12.30');
      expect(CampusCardParser.formatAmount(-5), '-5');
    });

    test('parseAlipayFormResponse 成功返回表单 HTML，失败/异常抛出消息', () {
      expect(
        CampusCardParser.parseAlipayFormResponse({
          'success': true,
          'resultData': {'htmlpost': '<form>pay</form>'},
        }),
        '<form>pay</form>',
      );
      expect(
        CampusCardParser.parseAlipayFormResponse({
          'success': 'true',
          'resultData': {'htmlpost': '<form>str</form>'},
        }),
        '<form>str</form>',
      );
      expect(
        () => CampusCardParser.parseAlipayFormResponse({
          'success': false,
          'message': '下单失败',
        }),
        throwsA(
          isA<CampusException>().having((e) => e.message, 'message', '下单失败'),
        ),
      );
      expect(
        () => CampusCardParser.parseAlipayFormResponse('bad'),
        throwsA(
          isA<CampusException>().having(
            (e) => e.message,
            'message',
            '获取支付宝支付表单失败：响应格式异常',
          ),
        ),
      );
    });

    test('parseWeChatOrderResponse 解码 returnurl 并把 http 升级为 https', () {
      final order = CampusCardParser.parseWeChatOrderResponse({
        'success': true,
        'resultData': {
          'partnerjourno': 'PJ-1',
          'mweb_url': 'https://wx.example.invalid/pay?x=1',
          'returnurl': 'http%3A%2F%2Ffin-serv.hunau.edu.cn%2Fcard%2Freturn',
          'redirect_url': 'https://fin-serv.hunau.edu.cn/redirect',
          'prepay_id': 'prepay-1',
        },
      });
      expect(order.partnerjourno, 'PJ-1');
      expect(order.mwebUrl, 'https://wx.example.invalid/pay?x=1');
      expect(order.returnurl, 'https://fin-serv.hunau.edu.cn/card/return');
      expect(order.redirectUrl, 'https://fin-serv.hunau.edu.cn/redirect');
      expect(order.prepayId, 'prepay-1');

      expect(
        () => CampusCardParser.parseWeChatOrderResponse({
          'success': false,
          'msg': '创建失败',
        }),
        throwsA(
          isA<CampusException>().having((e) => e.message, 'message', '创建失败'),
        ),
      );
      expect(
        () => CampusCardParser.parseWeChatOrderResponse(42),
        throwsA(
          isA<CampusException>().having(
            (e) => e.message,
            'message',
            '创建微信充值订单失败：响应格式异常',
          ),
        ),
      );
    });

    test('extractWeChatDeepLink 提取并反转义 &amp;', () {
      const html = r'''
<a href="weixin://wap/pay?prepay_id=abc&amp;package=1&amp;nonce=xyz">支付</a>
''';
      expect(
        CampusCardParser.extractWeChatDeepLink(html),
        'weixin://wap/pay?prepay_id=abc&package=1&nonce=xyz',
      );
      expect(CampusCardParser.extractWeChatDeepLink('没有链接'), isNull);
    });

    test('parseWeChatPayStatus 判定成功/等待/失败原因', () {
      final successByLocation = CampusCardParser.parseWeChatPayStatus(
        location: 'https://fin-serv.hunau.edu.cn/paySuccess',
        realPath: '/paySuccess',
        body: '',
      );
      expect(successByLocation.isSuccess, isTrue);
      expect(successByLocation.isPending, isFalse);

      final pending = CampusCardParser.parseWeChatPayStatus(
        location: '',
        realPath: '/query',
        body: '<img src="icon-wait.png">微信支付订单查询中',
      );
      expect(pending.isSuccess, isFalse);
      expect(pending.isPending, isTrue);

      final successByBody = CampusCardParser.parseWeChatPayStatus(
        location: '',
        realPath: '/query',
        body: '<p>充值成功</p>',
      );
      expect(successByBody.isSuccess, isTrue);
      expect(successByBody.isPending, isFalse);

      final failed = CampusCardParser.parseWeChatPayStatus(
        location: '',
        realPath: '/query',
        body: '<p id="message" class="msg">余额不足</p>',
      );
      expect(failed.isSuccess, isFalse);
      expect(failed.isPending, isFalse);
      expect(failed.message, '余额不足');

      final uncertain = CampusCardParser.parseWeChatPayStatus(
        location: '',
        realPath: '/query',
        body: '<div>状态未知</div>',
      );
      expect(uncertain.isSuccess, isFalse);
      expect(uncertain.isPending, isTrue);
    });
  });

  group('LibraryParser', () {
    test('parseResponseMap 兼容 Map/JSON 字符串并区分空值/HTML/失败响应', () {
      expect(
        LibraryParser.parseResponseMap({'success': true, 'data': 1}),
        {'success': true, 'data': 1},
      );
      expect(
        LibraryParser.parseResponseMap(' {"success":true,"data":2} '),
        {'success': true, 'data': 2},
      );
      expect(
        LibraryParser.parseResponseMap(<dynamic, dynamic>{'success': true}),
        {'success': true},
      );
      expect(
        () => LibraryParser.parseResponseMap(null),
        throwsA(isA<CampusException>().having((e) => e.message, 'message', '获取数据失败')),
      );
      expect(
        () => LibraryParser.parseResponseMap('<html>login</html>'),
        throwsA(
          isA<CampusException>().having(
            (e) => e.message,
            'message',
            '登录会话已过期，请尝试重新登录',
          ),
        ),
      );
      expect(
        () => LibraryParser.parseResponseMap('plain text'),
        throwsA(
          isA<CampusException>().having(
            (e) => e.message,
            'message',
            '获取数据失败: plain text',
          ),
        ),
      );
      expect(
        () => LibraryParser.parseResponseMap({'success': false, 'msg': '座位已被占'}),
        throwsA(
          isA<CampusException>().having((e) => e.message, 'message', '座位已被占'),
        ),
      );
      expect(
        () => LibraryParser.parseResponseMap({'success': false}),
        throwsA(
          isA<CampusException>().having((e) => e.message, 'message', '获取数据失败'),
        ),
      );
      expect(() => LibraryParser.parseResponseMap(123), throwsA(isA<CampusException>()));
    });

    test('extractSubmitEncFromHtml 支持属性两种顺序，缺失返回 null', () {
      expect(
        LibraryParser.extractSubmitEncFromHtml(
          '<input type="hidden" id="submit_enc" name="x" value="enc-123" />',
        ),
        'enc-123',
      );
      expect(
        LibraryParser.extractSubmitEncFromHtml(
          '<input value="enc-456" type="hidden" id="submit_enc" />',
        ),
        'enc-456',
      );
      expect(
        LibraryParser.extractSubmitEncFromHtml('<input id="submit_enc" value="" />'),
        isNull,
      );
      expect(LibraryParser.extractSubmitEncFromHtml('<html></html>'), isNull);
    });

    test('buildReserveSignatureRaw 按 key 排序拼接并把 null 当空串', () {
      expect(
        LibraryParser.buildReserveSignatureRaw(
          {'b': '2', 'a': '1', 'c': null},
          'ENC',
        ),
        '[a=1][b=2][c=][ENC]',
      );
      expect(LibraryParser.buildReserveSignatureRaw({}, 'ENC'), '[ENC]');
    });

    test('parseUsedSeats 兼容字符串与 seatNum Map，并忽略非法项', () {
      expect(
        LibraryParser.parseUsedSeats({
          'seatReserves': [
            '1',
            '2',
            {'seatNum': 3},
            {'seatNum': '4'},
            {'other': 'x'},
            null,
          ],
        }),
        {'1', '2', '3', '4'},
      );
      expect(LibraryParser.parseUsedSeats({}), isEmpty);
      expect(LibraryParser.parseUsedSeats({'seatReserves': 'bad'}), isEmpty);
    });

    test('parseLevelNames 按 type 取对应层级、去空去重保序', () {
      final resData = {
        'levels': [
          {'firstLevelName': ' 校本部 ', 'secondLevelName': '二楼', 'thirdLevelName': 'A室'},
          {'firstLevelName': '校本部', 'secondLevelName': '  ', 'thirdLevelName': 'B室'},
          {'firstLevelName': '东校区', 'secondLevelName': '三楼', 'thirdLevelName': 'A室'},
          'skip',
          {'firstLevelName': null},
        ],
      };
      expect(LibraryParser.parseLevelNames(resData, 0), ['校本部', '东校区']);
      expect(LibraryParser.parseLevelNames(resData, 1), ['二楼', '三楼']);
      expect(LibraryParser.parseLevelNames(resData, 2), ['A室', 'B室']);
      expect(LibraryParser.parseLevelNames({}, 0), isEmpty);
      // levels 类型异常时不应抛 TypeError，按空列表处理。
      expect(LibraryParser.parseLevelNames({'levels': 'bad'}, 0), isEmpty);
    });

    test('normalizeSeatNum 去前导零且保留非数字', () {
      expect(LibraryParser.normalizeSeatNum('007'), '7');
      expect(LibraryParser.normalizeSeatNum(' 12 '), '12');
      expect(LibraryParser.normalizeSeatNum('A01'), 'A01');
      expect(LibraryParser.normalizeSeatNum(''), '');
    });

    test('buildSeatCodePageUrl 生成规范化座位参数', () {
      final url = LibraryParser.buildSeatCodePageUrl(
        officeBase: 'https://example.invalid',
        roomId: 12,
        seatNum: '007',
        reserveId: 99,
      );
      final uri = Uri.parse(url);
      expect(uri.path, '/front/apps/seat/code');
      expect(uri.queryParameters, {
        'id': '12',
        'seatNum': '7',
        'num': '007',
        'reserveId': '99',
        'room': '12',
        'signType': '1',
      });

      final noRoom = Uri.parse(
        LibraryParser.buildSeatCodePageUrl(
          officeBase: 'https://example.invalid',
          roomId: 0,
          seatNum: '',
          reserveId: 5,
        ),
      );
      expect(noRoom.queryParameters, {'reserveId': '5', 'signType': '1'});
    });

    test('ReserveStatus 状态映射、文案与可签退规则', () {
      expect(ReserveStatus.fromInt(0), ReserveStatus.reserved);
      expect(ReserveStatus.fromInt(1), ReserveStatus.inUse);
      expect(ReserveStatus.fromInt(3), ReserveStatus.temporarilyAway);
      expect(ReserveStatus.fromInt(5), ReserveStatus.flexibleSign);
      expect(ReserveStatus.fromInt(7), ReserveStatus.completed);
      expect(ReserveStatus.fromInt(null), ReserveStatus.unknown);
      expect(ReserveStatus.fromInt(99), ReserveStatus.unknown);

      expect(ReserveStatus.reserved.label, '待签到');
      expect(ReserveStatus.inUse.label, '使用中');
      expect(ReserveStatus.temporarilyAway.label, '暂离中');
      expect(ReserveStatus.flexibleSign.label, '可签到');
      expect(ReserveStatus.completed.label, '已结束');
      expect(ReserveStatus.unknown.label, '未知');

      expect(ReserveStatus.inUse.canSignBack, isTrue);
      expect(ReserveStatus.temporarilyAway.canSignBack, isTrue);
      expect(ReserveStatus.flexibleSign.canSignBack, isTrue);
      expect(ReserveStatus.reserved.canSignBack, isFalse);
      expect(ReserveStatus.completed.canSignBack, isFalse);
      expect(ReserveStatus.cancelled.canSignBack, isFalse);
      expect(ReserveStatus.unknown.canSignBack, isFalse);
    });

    test('LibraryReserveModel.fromJson 解析 epoch 毫秒与展示字段', () {
      final model = LibraryReserveModel.fromJson({
        'id': '101',
        'roomId': 5,
        'deptId': '7',
        'seatNum': 23,
        'startTime': 1700000000000,
        'endTime': 1700003600000,
        'status': '1',
        'firstLevelName': '校本部',
        'secondLevelName': '二楼',
        'thirdLevelName': '',
        'today': '2026-12-18',
        'learnDuration': '1800000',
        'uid': '42',
      });
      expect(model.id, 101);
      expect(model.roomId, 5);
      expect(model.deptId, 7);
      expect(model.seatNum, '23');
      expect(model.startTime, DateTime.fromMillisecondsSinceEpoch(1700000000000));
      expect(model.endTime, DateTime.fromMillisecondsSinceEpoch(1700003600000));
      expect(model.reserveStatus, ReserveStatus.inUse);
      expect(model.fullRoomName, '校本部 · 二楼');
      expect(model.learnDuration, const Duration(minutes: 30));
      expect(model.learnHours, 0.5);
      expect(model.hasLearned, isTrue);
      expect(model.type, -1);
      expect(model.uid, 42);
      expect(model.expireTime, isNull);

      final roundTrip = LibraryReserveModel.fromJson(model.toJson());
      expect(roundTrip.id, model.id);
      expect(roundTrip.startTime, model.startTime);
      expect(roundTrip.status, model.status);
      expect(roundTrip.learnDurationMs, model.learnDurationMs);
      expect(roundTrip.uid, model.uid);

      final noSignIn = LibraryReserveModel.fromJson({'id': 1, 'status': 0});
      expect(noSignIn.hasLearned, isFalse);
      expect(noSignIn.fullRoomName, '');
      expect(noSignIn.today, '');
    });

    test('LibraryReserveHistoryPage.collectAll 去重、since 截断与翻页游标', () async {
      LibraryReserveModel rec(int id, DateTime start) => LibraryReserveModel(
            id: id,
            roomId: 1,
            deptId: 1,
            seatNum: '$id',
            startTime: start,
            endTime: start.add(const Duration(hours: 1)),
            status: 0,
            firstLevelName: '',
            secondLevelName: '',
            thirdLevelName: '',
            today: '',
          );
      final page1 = LibraryReserveHistoryPage(
        records: [
          rec(3, DateTime(2026, 12, 18)),
          rec(2, DateTime(2026, 12, 17)),
        ],
        hasNextPage: true,
      );
      final page2 = LibraryReserveHistoryPage(
        records: [
          rec(2, DateTime(2026, 12, 17)),
          rec(1, DateTime(2026, 12, 10)),
          rec(4, DateTime(2026, 12, 11)),
        ],
        hasNextPage: true,
      );
      final requested = <int>[];
      final result = await LibraryReserveHistoryPage.collectAll(
        fetchPage: (indexId) async {
          requested.add(indexId);
          return indexId == 0 ? page1 : page2;
        },
        since: DateTime(2026, 12, 12),
      );
      expect(requested, [0, 2]);
      expect(result.map((e) => e.id).toList(), [3, 2]);
      expect(page1.nextIndexId, 2);
      expect(
        const LibraryReserveHistoryPage(records: [], hasNextPage: true).nextIndexId,
        isNull,
      );
    });

    test('LibrarySeatGridData.fromJson 构建座位与障碍物坐标索引', () {
      final grid = LibrarySeatGridData.fromJson({
        'otherDatas': {
          'roomId': '9',
          'x': 4,
          'y': 3,
          'config': jsonEncode([
            {'x': 1, 'y': 1, 'type': 2, 'label': '柱子'},
            'skip',
          ]),
        },
        'seatDatas': [
          {'id': 1, 'roomId': 9, 'seatNum': '01', 'x': 2, 'y': 3, 'reserveStatus': 0},
          {'id': '2', 'roomId': '9', 'seatNum': 2, 'x': '4', 'y': '1', 'reserveStatus': '1'},
        ],
      });
      expect(grid.roomId, 9);
      expect(grid.cols, 4);
      expect(grid.rows, 3);
      expect(grid.seats, hasLength(2));
      expect(grid.obstacles, hasLength(1));
      expect(grid.seatMapByNum['01']!.id, 1);
      expect(grid.seatMapByCoord['4,1']!.seatNum, '2');
      expect(grid.obstacleMapByCoord['1,1']!.label, '柱子');

      final badConfig = LibrarySeatGridData.fromJson({
        'otherDatas': {'roomId': 1, 'config': 'not-json'},
        'seatDatas': [],
      });
      expect(badConfig.obstacles, isEmpty);
      expect(badConfig.seats, isEmpty);
    });
  });

  group('LibraryBookParser', () {
    test('parseBooksFromHtml 解析 信息 行里的作者/出版社/年份/索书号/ISBN', () {
      const html = r'''
<div class="list"><ul>
  <li>
    <input name="detailParam" value="dp-1" />
    <input name="mainKey" value="mk-1" />
    <input name="title" value="输入框标题" />
    <span class="title"><span>测试图书</span></span>
    <div class="detail">
      <p>信息：A B 作者甲 高等教育出版社 2020 O13/1 7-04-000001-2</p>
    </div>
  </li>
  <li>
    <input name="detailParam" value="" />
    <span class="title"><span>没有 detailParam 应跳过</span></span>
  </li>
</ul></div>
''';
      final books = LibraryBookParser.parseBooksFromHtml(html);
      expect(books, hasLength(1));
      final book = books.single;
      expect(book.detailParam, 'dp-1');
      expect(book.mainKey, 'mk-1');
      expect(book.title, '测试图书');
      expect(book.author, '作者甲');
      expect(book.publisher, '高等教育出版社');
      expect(book.publishYear, '2020');
      expect(book.callNumber, 'O13/1');
      expect(book.isbn, '7-04-000001-2');
      expect(book.rawInfo, 'A B 作者甲 高等教育出版社 2020 O13/1 7-04-000001-2');

      expect(LibraryBookParser.parseBooksFromHtml('<div class="list"></div>'), isEmpty);
    });

    test('parseBooksFromHtml 无 信息 行时从 作者/出版社 等 p 与 input 解析', () {
      const html = r'''
<div class="list"><ul>
  <li>
    <input name="detailParam" value="dp-2" />
    <input name="title" value="备用标题" />
    <input name="author" value="作者乙" />
    <input name="publisher" value="某大学出版社" />
    <div class="detail">
      <p>作者：作者乙</p>
      <p>出版社：某大学出版社</p>
      <p>ISBN：978-7-04-000002-9</p>
      <p>出版时间：2021</p>
      <p>索书号：TP312/99</p>
    </div>
  </li>
</ul></div>
''';
      final books = LibraryBookParser.parseBooksFromHtml(html);
      expect(books, hasLength(1));
      final book = books.single;
      expect(book.title, '备用标题');
      expect(book.author, '作者乙');
      expect(book.publisher, '某大学出版社');
      expect(book.isbn, '978-7-04-000002-9');
      expect(book.publishYear, '2021');
      expect(book.callNumber, 'TP312/99');
    });

    test('parseBookDetailFromHtml 解析书目字段与馆藏可借数', () {
      const html = r'''
<header class="tit"><h1>测试图书 / 作者甲</h1></header>
<div class="catalog">
  <p>题名/责任者: 测试图书 / 作者甲</p>
  <p>主题词/索书号: 计算机 / TP312/1</p>
  <p>ISBN号/定价: 978-7-04-000001-2 / 59.00元</p>
  <p>出版项: 北京 : 高等教育出版社, 2020</p>
  <p>载体形态: 300页</p>
  <p>丛编项: 测试丛书</p>
  <p>文摘题要: 一本测试用书</p>
</div>
<div class="tableLib"><div class="tableCon">
  <table>
    <tr><th>条码号</th><td>馆藏单位</td></tr>
    <tr><th>条码号</th><td>BC001</td></tr>
    <tr><th>卷册号</th><td>1</td></tr>
    <tr><th>登录号</th><td>ACC001</td></tr>
    <tr><th>单册类型</th><td>普通</td></tr>
    <tr><th>状态</th><td>在库</td></tr>
    <tr><th>单价</th><td>59.00</td></tr>
    <tr><th>馆藏单位</th><td>中心馆</td></tr>
    <tr><th>典藏地</th><td>三楼书库</td></tr>
  </table>
  <table>
    <tr><th>条码号</th><td>BC002</td></tr>
    <tr><th>状态</th><td>借出</td></tr>
    <tr><th>典藏地</th><td>三楼书库</td></tr>
  </table>
</div></div>
''';
      final detail = LibraryBookParser.parseBookDetailFromHtml(html);
      expect(detail.title, '测试图书');
      expect(detail.author, '作者甲');
      expect(detail.callNumber, 'TP312/1');
      expect(detail.subject, '计算机');
      expect(detail.isbn, '978-7-04-000001-2');
      expect(detail.price, '59.00元');
      expect(detail.publishInfo, '北京 : 高等教育出版社, 2020');
      expect(detail.physicalDesc, '300页');
      expect(detail.series, '测试丛书');
      expect(detail.summary, '一本测试用书');
      expect(detail.holdings, hasLength(2));
      final first = detail.holdings[0];
      expect(first.barcode, 'BC001');
      expect(first.volume, '1');
      expect(first.accessionNo, 'ACC001');
      expect(first.copyType, '普通');
      expect(first.status, '在库');
      expect(first.price, '59.00');
      expect(first.holdingUnit, '中心馆');
      expect(first.location, '三楼书库');
      expect(first.isAvailable, isTrue);
      expect(detail.availableCount, 1);
      expect(detail.totalCount, 2);
      expect(detail.catalogItems, hasLength(7));
      expect(detail.authorAndResponsibility, '作者甲');
      expect(detail.isbnAndPrice, '978-7-04-000001-2 / 59.00元');
      expect(detail.subjectAndCallNumber, '计算机 / TP312/1');

      const empty = LibraryBookDetail(title: '');
      expect(empty.effectiveCatalogItems, isEmpty);
      expect(empty.availableCount, 0);
      expect(
        LibraryBookDetail(title: '书', author: '人', isbn: 'ISBN', price: '10元')
            .effectiveCatalogItems
            .map((e) => '${e.key}=${e.value}')
            .toList(),
        ['题名/责任者=书 / 人', 'ISBN号/定价=ISBN / 10元'],
      );
    });

    test('parseBorrowStatusFromHtml 解析在借记录、可续借标识与总数', () {
      const html = r'''
<div class="num"><h1>共 2 本</h1></div>
<input id="sn" value="sn-123" />
<input name="token" value="opac-token" />
<div class="tableLib">
  <div class="titBox">测试在借图书</div>
  <div class="renewParam">param-abc</div>
  <div class="dueDate">2027-01-10</div>
  <div class="renewCount">1</div>
  <div class="tableCon"><table>
    <tr><th>作者：</th><td>作者甲</td></tr>
    <tr><th>条码号：</th><td>BC001</td></tr>
    <tr><th>索书号：</th><td>TP312/1</td></tr>
    <tr><th>馆藏地：</th><td>三楼书库</td></tr>
    <tr><th>借阅日期：</th><td>2026-12-10</td></tr>
    <tr><th>应还日期：</th><td>2027-01-10</td></tr>
  </table></div>
</div>
<div class="tableLib">
  <div class="titBox">不可续借图书</div>
  <div class="renewParam"></div>
  <div class="tableCon"><table>
    <tr><th>条码号：</th><td>BC002</td></tr>
  </table></div>
</div>
''';
      final status = LibraryBookParser.parseBorrowStatusFromHtml(html);
      expect(status.totalCount, 2);
      expect(status.statusTitle, '共 2 本');
      expect(status.sn, 'sn-123');
      expect(status.token, 'opac-token');
      expect(status.records, hasLength(2));

      final first = status.records[0];
      expect(first.title, '测试在借图书');
      expect(first.author, '作者甲');
      expect(first.barcode, 'BC001');
      expect(first.callNumber, 'TP312/1');
      expect(first.location, '三楼书库');
      expect(first.borrowDate, '2026-12-10');
      expect(first.dueDate, '2027-01-10');
      expect(first.renewCount, '1');
      expect(first.renewParam, 'param-abc');
      expect(first.canRenew, isTrue);
      expect(first.copyWith(dueDate: '2027-02-01').dueDate, '2027-02-01');

      final second = status.records[1];
      expect(second.title, '不可续借图书');
      expect(second.barcode, 'BC002');
      expect(second.canRenew, isFalse);

      final empty = LibraryBookParser.parseBorrowStatusFromHtml('<html></html>');
      expect(empty.totalCount, 0);
      expect(empty.records, isEmpty);
    });

    test('parseRenewResultFromJson 处理错误消息/成功/空结果/字符串输入', () {
      final error = LibraryBookParser.parseRenewResultFromJson({
        'errorMsg': ' 续借次数已用完 ',
      });
      expect(error.success, isFalse);
      expect(error.message, '续借次数已用完');

      final success = LibraryBookParser.parseRenewResultFromJson({
        'renewResult': jsonEncode({
          'renewMsg': '续借成功',
          'dueDate': '2027-02-01',
          'renewDate': '2027-01-20',
          'renewTimes': '2',
          'renewState': '1',
        }),
      });
      expect(success.success, isTrue);
      expect(success.message, '续借成功');
      expect(success.dueDate, '2027-02-01');
      expect(success.renewDate, '2027-01-20');
      expect(success.renewTimes, '2');

      final stateOnly = LibraryBookParser.parseRenewResultFromJson(
        jsonEncode({
          'renewResult': jsonEncode({'renewState': 'true'}),
        }),
      );
      expect(stateOnly.success, isTrue);
      expect(stateOnly.message, '续借成功！');
      expect(stateOnly.dueDate, isNull);

      final empty = LibraryBookParser.parseRenewResultFromJson({});
      expect(empty.success, isFalse);
      expect(empty.message, '未知结果，请联系管理员。');

      final nullStr = LibraryBookParser.parseRenewResultFromJson({
        'renewResult': 'null',
      });
      expect(nullStr.success, isFalse);
    });
  });

  group('DormitoryParser', () {
    test('parseHtml 解析学年/学期/床位，并忽略注释中的 createRow', () {
      const html = r'''
<html><body>
<script>
// view.createRow("ssl", "宿舍楼", "注释里的楼");
/* view.createRow("fj", "房间", "999"); */
SFSchCalendar.curXn = "2025-2026";
SFSchCalendar.curXq = "1";
SFSchCalendar.curXqMc = "第一学期";
var ch = "4";
view.createRow("ssl", "宿舍楼", "金岸1栋");
view.createRow("dy", "单元", "2单元");
view.createRow("lc", "楼层", "6楼");
view.createRow("fj", "房间", "629");
</script>
</body></html>
''';
      final info = DormitoryParser.parseHtml(html);
      expect(info.isAssigned, isTrue);
      expect(info.building, '金岸1栋');
      expect(info.unit, '2单元');
      expect(info.floor, '6楼');
      expect(info.room, '629');
      expect(info.bed, '4');
      expect(info.academicYear, '2025-2026');
      expect(info.termCode, '1');
      expect(info.termName, '第一学期');
      expect(info.fields, hasLength(4));
      expect(info.formattedRoom, '金岸1栋 2单元 629室');
      expect(info.formattedBed, '4号床');
      expect(info.fullAddress, '金岸1栋 2单元 629室 4号床');

      final json = info.toJson();
      final restored = DormitoryInfo.fromJson(json);
      expect(restored.building, '金岸1栋');
      expect(restored.room, '629');
      expect(restored.fields, hasLength(4));
    });

    test('未安排床位时 isAssigned=false 且地址统一显示 未安排床位', () {
      const html = r'''
<script>
SFSchCalendar.curXn = "2025-2026";
var ch = "未安排床位";
view.createRow("ssl", "宿舍楼", "未安排床位");
view.createRow("fj", "房间", "");
</script>
''';
      final info = DormitoryParser.parseHtml(html);
      expect(info.isAssigned, isFalse);
      expect(info.building, '未安排床位');
      expect(info.room, isNull);
      expect(info.formattedRoom, '未安排床位');
      expect(info.fullAddress, '未安排床位');
      expect(info.unit, isNull);
    });

    test('isBedHtmlValid 检查状态码与页面标记', () {
      expect(DormitoryParser.isBedHtmlValid(200, '<div>我的床位</div>'), isTrue);
      expect(DormitoryParser.isBedHtmlValid(200, 'view.createRow(...)'), isTrue);
      expect(DormitoryParser.isBedHtmlValid(200, 'SFSchCalendar'), isTrue);
      expect(DormitoryParser.isBedHtmlValid(200, 'wyDorm'), isTrue);
      expect(DormitoryParser.isBedHtmlValid(500, '我的床位'), isFalse);
      expect(DormitoryParser.isBedHtmlValid(200, '<html>登录页</html>'), isFalse);
    });
  });

  group('NoticeParser', () {
    test('parseNoticeListJson 解析消息、附件标题优先与分页游标', () {
      final result = NoticeParser.parseNoticeListJson({
        'notices': {
          'lastGetId': 'last-1',
          'list': [
            {
              'idCode': 'n1',
              'content': '第一行标题\n第二行正文',
              'insertTime': 1700000000000,
              'isread': 0,
              'count_all': '3',
              'count_read': 1,
              'uuid': 'u1',
            },
            {
              'idCode': 'n2',
              'content': '正文标题',
              'attachment': '{"title":"附件里的标题"}',
              'isread': 1,
              'count_all': 0,
              'count_read': 0,
            },
          ],
        },
      });
      expect(result.messages, hasLength(2));
      expect(result.nextLastValue, 'last-1');
      expect(result.hasMore, isTrue);

      final first = result.messages[0];
      expect(first.idCode, 'n1');
      expect(first.title, '第一行标题');
      expect(first.content, '第一行标题\n第二行正文');
      expect(first.isRead, isFalse);
      expect(first.hasRedDot, isTrue);
      expect(first.countAll, 3);
      expect(first.countRead, 1);
      expect(first.uuid, 'u1');
      expect(first.sendTime, hasLength(16));

      final second = result.messages[1];
      expect(second.title, '附件里的标题');
      expect(second.isRead, isTrue);
      expect(second.hasRedDot, isFalse);
    });

    test('parseNoticeListJson 空列表/缺失 notices/errorMsg 的错误语义', () {
      final empty = NoticeParser.parseNoticeListJson({'notices': {'list': []}});
      expect(empty.messages, isEmpty);
      expect(empty.hasMore, isFalse);
      expect(empty.nextLastValue, isNull);

      final missing = NoticeParser.parseNoticeListJson({});
      expect(missing.messages, isEmpty);
      expect(missing.hasMore, isFalse);

      expect(
        () => NoticeParser.parseNoticeListJson({'errorMsg': '未登录'}),
        throwsA(
          isA<NetworkFailureException>().having(
            (e) => e.message,
            'message',
            'API 返回错误: 未登录',
          ),
        ),
      );
    });

    test('parseNoticeDetailJson 校验 status 与 msg 结构', () {
      expect(
        NoticeParser.parseNoticeDetailJson({
          'status': true,
          'msg': {'title': '详情', 'content': '正文'},
        }),
        {'title': '详情', 'content': '正文'},
      );
      expect(
        () => NoticeParser.parseNoticeDetailJson({'status': false}),
        throwsA(
          isA<NetworkFailureException>().having(
            (e) => e.message,
            'message',
            'API 返回详情加载失败',
          ),
        ),
      );
      expect(
        () => NoticeParser.parseNoticeDetailJson({'status': true, 'msg': 'bad'}),
        throwsA(isA<UpstreamChangedException>()),
      );
    });
  });

  group('Electricity models and slot store', () {
    test('ElectricityArea/Building/Room fromJson 字段回退与 JSON 往返', () {
      final area = ElectricityArea.fromJson({'xiaoqu': '校本部', 'id': 'A1'});
      expect(area.id, 'A1');
      expect(area.name, '校本部');
      expect(ElectricityArea.fromJson({'schoolname': '东校区'}).name, '东校区');
      expect(ElectricityArea.fromJson({'id': 'only-id'}).name, 'only-id');
      expect(ElectricityArea.fromJson({}).name, '');
      expect(ElectricityArea.fromJson(area.toJson()), area);

      final building = ElectricityBuilding.fromJson({
        'buildingname': '金岸1栋',
        'buildingid': 'B1',
      });
      expect(building.id, 'B1');
      expect(building.name, '金岸1栋');
      expect(ElectricityBuilding.fromJson({'buildid': 'B2'}).id, 'B2');
      expect(ElectricityBuilding.fromJson(building.toJson()), building);

      final room = ElectricityRoom.fromJson({
        'roomname': '629',
        'roomid': 'R1',
        'mertype': 'rt',
      });
      expect(room.id, 'R1');
      expect(room.name, '629');
      expect(room.mertype, 'rt');
      expect(ElectricityRoom.fromJson({'roomid': 'R2'}).mertype, 'yk');
      expect(ElectricityRoom.fromJson(room.toJson()), room);

      final floor = ElectricityFloor.fromJson({'floorname': '六楼', 'floorid': 6});
      expect(floor.name, '六楼');
      expect(floor.id, '6');
      expect(ElectricityFloor.fromJson(floor.toJson()), floor);
    });

    test('ElectricityBalance.fromJson 兼容字段别名、elestatus 解析与往返', () {
      final balance = ElectricityBalance.fromJson({
        'eledetail': '128.50',
        'accname': '629',
        'eleaccdetail': '金岸1栋 629',
        'elestatus': '1',
      });
      expect(balance.balance, '128.50');
      expect(balance.accname, '629');
      expect(balance.detail, '金岸1栋 629');
      expect(balance.elestatus, 1);

      final alias = ElectricityBalance.fromJson({
        'syje': 66.8,
        'roomname': '630',
        'elestatus': 0,
      });
      expect(alias.balance, '66.8');
      expect(alias.accname, '630');
      expect(alias.detail, '630');
      expect(alias.elestatus, 0);

      final empty = ElectricityBalance.fromJson({});
      expect(empty.balance, '0.00');
      expect(empty.accname, isNull);
      expect(empty.detail, isNull);
      expect(empty.elestatus, isNull);
      expect(ElectricityBalance.fromJson(balance.toJson()), balance);
      expect(ElectricityBalance.fromJson(alias.toJson()), alias);
    });

    test('ElectricityRoomQuery / SavedElectricityRoom 转换与 copyWith', () {
      final query = ElectricityRoomQuery.fromJson({
        'schoolid': 'A1',
        'buildingid': 'B1',
        'roomid': 'R1',
        'roomname': '629',
        'mertype': 'rt',
        'slot': '1',
      });
      expect(query.areaName, 'A1');
      expect(query.buildingName, 'B1');
      expect(query.roomId, 'R1');
      expect(query.roomName, '629');
      expect(query.mertype, 'rt');
      expect(query.slot, 1);
      expect(query.copyWith(roomId: 'R2').roomId, 'R2');
      expect(query.copyWith(roomId: 'R2').areaName, 'A1');
      expect(query.toJson(), {
        'areaName': 'A1',
        'buildingName': 'B1',
        'roomId': 'R1',
        'roomName': '629',
        'mertype': 'rt',
        'slot': 1,
      });

      final defaults = ElectricityRoomQuery.fromJson({});
      expect(defaults.mertype, 'yk');
      expect(defaults.slot, isNull);
      expect(defaults.areaName, '');
      expect(defaults.toJson().containsKey('roomName'), isFalse);
      expect(defaults.toJson().containsKey('slot'), isFalse);

      final saved = SavedElectricityRoom.fromJson({
        'areaName': 'A1',
        'buildingName': 'B1',
        'roomId': 'R1',
        'mertype': 'rt',
      });
      expect(saved.roomName, 'R1');
      expect(saved.toQuery(slot: 2).slot, 2);
      expect(saved.toQuery(slot: 2).roomName, 'R1');
      expect(SavedElectricityRoom.fromJson(saved.toJson()), saved);
      // 只有 roomName 缺失/null 时才回退 roomId，空串保持空串。
      expect(
        SavedElectricityRoom.fromJson({
          'areaName': 'A1',
          'buildingName': 'B1',
          'roomId': 'R1',
          'roomName': '',
        }).roomName,
        '',
      );
    });

    test('slot 存储键名与 ElectricityGatewayImpl 持久化隔离/清理', () async {
      expect(ElectricityGatewayImpl.roomKeyForSlot(0), 'saved_electricity_room');
      expect(ElectricityGatewayImpl.roomKeyForSlot(1), 'saved_electricity_room_2');
      expect(ElectricityGatewayImpl.balanceKeyForSlot(0), 'saved_electricity_balance_info');
      expect(ElectricityGatewayImpl.balanceKeyForSlot(1), 'saved_electricity_balance_info_2');

      final store = InMemoryKeyValueStore();
      var changed = 0;
      final gateway = ElectricityGatewayImpl(
        dio: Dio(),
        sessionDelegate: _NullElectricityDelegate(),
        keyValueStore: store,
        onPersistedStateChanged: () => changed++,
      );

      const room0 = SavedElectricityRoom(
        areaName: 'A1',
        buildingName: 'B1',
        roomId: 'R1',
        roomName: '629',
        mertype: 'yk',
      );
      const room1 = SavedElectricityRoom(
        areaName: 'A2',
        buildingName: 'B2',
        roomId: 'R2',
        roomName: '630',
        mertype: 'rt',
      );
      await gateway.saveSavedRoom(room0);
      await gateway.saveSavedRoom(room1, slot: 1);
      expect(changed, 2);
      expect(await gateway.getSavedRoom(), room0);
      expect(await gateway.getSavedRoom(slot: 1), room1);
      expect(await gateway.getSavedRooms(), [room0, room1]);
      expect(store.snapshot['saved_electricity_room'], isNotNull);
      expect(store.snapshot['saved_electricity_room_2'], isNotNull);

      const balance0 = ElectricityBalance(
        balance: '12.30',
        detail: '629',
        accname: '629',
        elestatus: 1,
      );
      await gateway.saveSavedBalance(balance0, slot: 1);
      expect(await gateway.getSavedBalance(slot: 1), balance0);
      expect(await gateway.getSavedBalance(), isNull);
      expect(await gateway.getSavedBalances(), [null, balance0]);

      await gateway.clearSavedRoom();
      expect(await gateway.getSavedRoom(), isNull);
      expect(await gateway.getSavedRoom(slot: 1), room1);
      expect(changed, 3);
      await gateway.clearSavedBalance(slot: 1);
      expect(await gateway.getSavedBalance(slot: 1), isNull);

      await gateway.clearAllSavedRooms();
      expect(await gateway.getSavedRooms(), [null, null]);

      await store.setString('saved_electricity_room', 'not-json');
      expect(await gateway.getSavedRoom(), isNull);
    });
  });
}
