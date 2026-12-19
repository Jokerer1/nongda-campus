import '../models/classroom_models.dart';

/// Pure-Dart parser for YDJWXT empty classroom JSON payloads.
class ClassroomParser {
  ClassroomParser._();

  static bool isSuccess(Map<String, dynamic> json) {
    return json['code']?.toString() == '1';
  }

  static bool isAuthError(Map<String, dynamic> json) {
    final code = json['code']?.toString() ?? '';
    final msg = (json['Msg'] ?? json['msg'])?.toString().toLowerCase() ?? '';
    if (code == '401' || code == '403') return true;
    return msg.contains('token') ||
        msg.contains('登录') ||
        msg.contains('过期') ||
        msg.contains('失效') ||
        msg.contains('未授权');
  }

  static String? extractMessage(Map<String, dynamic> json) {
    final msg = (json['Msg'] ?? json['msg'])?.toString().trim();
    if (msg == null || msg.isEmpty) return null;
    return msg;
  }

  static ClassroomDateRange? parseDateRange(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! List || data.isEmpty) return null;
    final first = data.first;
    if (first is! Map) return null;
    try {
      return ClassroomDateRange.fromJson(first.cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  static List<ClassroomCampus> parseCampuses(Map<String, dynamic> json) {
    final data = json['data'] as List<dynamic>? ?? const [];
    return data
        .whereType<Map>()
        .map((raw) => ClassroomCampus.fromJson(raw.cast<String, dynamic>()))
        .where((c) => c.campusName.isNotEmpty)
        .toList();
  }

  static List<ClassroomBuilding> parseBuildings(Map<String, dynamic> json) {
    final data = json['data'] as List<dynamic>? ?? const [];
    return data
        .whereType<Map>()
        .map((raw) => ClassroomBuilding.fromJson(raw.cast<String, dynamic>()))
        .where((b) => b.buildingName.isNotEmpty)
        .toList();
  }

  static List<ClassroomNode> parseNodes(Map<String, dynamic> json) {
    final data = json['data'] as List<dynamic>? ?? const [];
    return data
        .whereType<Map>()
        .map((raw) => ClassroomNode.fromJson(raw.cast<String, dynamic>()))
        .where((n) => n.nodeId.isNotEmpty)
        .toList();
  }

  static List<ClassroomTypeOption> parseRoomTypes(Map<String, dynamic> json) {
    final data = json['data'] as List<dynamic>? ?? const [];
    return data
        .whereType<Map>()
        .map((raw) => ClassroomTypeOption.fromJson(raw.cast<String, dynamic>()))
        .where((t) => t.name.isNotEmpty)
        .toList();
  }

  /// Parses `/njwhd/student/getIdleClassroom` JSON response into [ClassroomModel] list.
  static List<ClassroomModel> parseClassroomsJson(Map<String, dynamic> json) {
    final data = json['data'] as List<dynamic>? ?? const [];
    final results = <ClassroomModel>[];
    for (final group in data) {
      if (group is! Map) continue;
      final groupMap = group.cast<String, dynamic>();
      final buildingName =
          groupMap['teachingBuildingName']?.toString() ?? '';
      final roomList = groupMap['classroomList'];
      if (roomList is List) {
        for (final rawRoom in roomList) {
          if (rawRoom is! Map) continue;
          results.add(
            ClassroomModel.fromJson(
              rawRoom.cast<String, dynamic>(),
              buildingName: buildingName,
            ),
          );
        }
      } else if (groupMap.containsKey('classroomname') ||
          groupMap.containsKey('JSMC')) {
        // Fallback for flat item payloads.
        results.add(ClassroomModel.fromJson(groupMap));
      }
    }
    return results;
  }

  /// Parses `/njwhd/jiaoshijieyong/queryJsjyKz` JSON response.
  static ClassroomBorrowConfig parseBorrowConfig(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is Map) {
      return ClassroomBorrowConfig.fromJson(data.cast<String, dynamic>());
    }
    return const ClassroomBorrowConfig();
  }

  /// Parses `/njwhd/selectReviewer` JSON response.
  static List<ClassroomReviewer> parseBorrowReviewers(
    Map<String, dynamic> json,
  ) {
    final data = json['data'] as List<dynamic>? ?? const [];
    return data
        .whereType<Map>()
        .map((raw) => ClassroomReviewer.fromJson(raw.cast<String, dynamic>()))
        .where((r) => r.userId.isNotEmpty)
        .toList();
  }

  /// Parses `/njwhd/teacher/myBorrowingClassrooms` JSON response.
  static List<ClassroomBorrowRecord> parseBorrowRecords(
    Map<String, dynamic> json,
  ) {
    final data = json['data'] as List<dynamic>? ?? const [];
    return data
        .whereType<Map>()
        .map(
          (raw) => ClassroomBorrowRecord.fromJson(raw.cast<String, dynamic>()),
        )
        .toList();
  }
}
