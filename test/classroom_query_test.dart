import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda_core/nongda_core.dart';

/// 记录最后一次请求的假适配器，用来断言空教室查询的 query 参数。
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.responseBody);

  final String responseBody;
  RequestOptions? lastOptions;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    return ResponseBody.fromString(
      responseBody,
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StaticTokenDelegate implements YdjwxtTokenDelegate {
  @override
  Future<String> getToken({bool forceRefresh = false}) async => 'test-token';
}

const String _idleResponse = '''
{
  "code": "1",
  "Msg": "",
  "data": [
    {
      "teachingBuildingName": "十一教",
      "classroomList": [
        {
          "classroomId": "1053",
          "classroomname": "1053",
          "classroomnumber": "1053",
          "seatnumber": "40",
          "xqmc": "校本部",
          "idletime": "01小节",
          "time": "2026-12-15"
        }
      ]
    }
  ]
}
''';

void main() {
  group('ClassroomNode.periodNodeId', () {
    test('单个节次 01 拼成起止 0101', () {
      const node = ClassroomNode(nodeId: '01', nodeName: '01');
      expect(node.periodCode, '01');
      expect(node.periodNodeId(), '0101');
    });

    test('nodeName 优先于 nodeId', () {
      const node = ClassroomNode(nodeId: 'node-1', nodeName: '01');
      expect(node.periodCode, '01');
      expect(node.periodNodeId(), '0101');
    });

    test('nodeName 缺失时回退 nodeId', () {
      const node = ClassroomNode(nodeId: '02', nodeName: '');
      expect(node.periodCode, '02');
      expect(node.periodNodeId(), '0202');
    });

    test('支持指定结束节次', () {
      const node = ClassroomNode(nodeId: '01', nodeName: '01');
      expect(node.periodNodeId(endCode: '02'), '0102');
    });
  });

  test('queryClassrooms 按官方前端契约发 date/nodeId/buildingId/campusId/jslx',
      () async {
    final adapter = _RecordingAdapter(_idleResponse);
    final dio = Dio(
      BaseOptions(
        responseType: ResponseType.json,
        validateStatus: (_) => true,
      ),
    )..httpClientAdapter = adapter;
    final gateway = ClassroomGatewayImpl(
      dio: dio,
      tokenDelegate: _StaticTokenDelegate(),
      baseUrl: 'https://example.invalid/njwhd',
    );

    const node = ClassroomNode(nodeId: '01', nodeName: '01');
    final rooms = await gateway.queryClassrooms(
      date: '2026-12-15',
      nodeId: node.periodNodeId(),
      buildingId: 'B1',
      campusId: 'C1',
      roomTypeCode: '01',
    );

    final options = adapter.lastOptions!;
    expect(options.method, 'POST');
    expect(options.uri.path, '/njwhd/student/getIdleClassroom');
    expect(options.queryParameters, {
      'date': '2026-12-15',
      'nodeId': '0101',
      'buildingId': 'B1',
      'campusId': 'C1',
      'jslx': '01',
    });
    expect(options.queryParameters.containsKey('fjxsjdm'), isFalse);

    expect(rooms, hasLength(1));
    expect(rooms.single.buildingName, '十一教');
    expect(rooms.single.classroomNumber, '1053');
    expect(rooms.single.campusName, '校本部');
    expect(rooms.single.idleTime, '01小节');
  });

  test('全部筛选为空时参数仍带空串，与官方前端一致', () async {
    final adapter = _RecordingAdapter(_idleResponse);
    final dio = Dio(
      BaseOptions(
        responseType: ResponseType.json,
        validateStatus: (_) => true,
      ),
    )..httpClientAdapter = adapter;
    final gateway = ClassroomGatewayImpl(
      dio: dio,
      tokenDelegate: _StaticTokenDelegate(),
      baseUrl: 'https://example.invalid/njwhd',
    );

    await gateway.queryClassrooms(
      date: '2026-12-15',
      nodeId: '0202',
    );
    expect(adapter.lastOptions!.queryParameters, {
      'date': '2026-12-15',
      'nodeId': '0202',
      'buildingId': '',
      'campusId': '',
      'jslx': '',
    });
  });
}
