/// Empty classroom query result item from YDJWXT.
class ClassroomModel {
  const ClassroomModel({
    required this.jsmc,
    required this.zws,
    this.classroomId = '',
    this.classroomNumber = '',
    this.campusName = '',
    this.buildingName = '',
    this.idleTime = '',
    this.date = '',
    this.sfzy = '',
  });

  /// Classroom display name (`classroomname` or legacy `JSMC`).
  final String jsmc;

  /// Seat count (`seatnumber` or legacy `ZWS`).
  final String zws;

  final String classroomId;
  final String classroomNumber;
  final String campusName;
  final String buildingName;
  final String idleTime;
  final String date;
  final String sfzy;

  factory ClassroomModel.fromJson(
    Map<String, dynamic> json, {
    String buildingName = '',
  }) {
    return ClassroomModel(
      jsmc: json['classroomname']?.toString() ??
          json['JSMC']?.toString() ??
          '',
      zws: json['seatnumber']?.toString() ??
          json['ZWS']?.toString() ??
          '0',
      classroomId: json['classroomId']?.toString() ?? '',
      classroomNumber: json['classroomnumber']?.toString() ?? '',
      campusName: json['xqmc']?.toString() ?? '',
      buildingName: buildingName,
      idleTime: json['idletime']?.toString() ?? '',
      date: json['time']?.toString() ?? '',
      sfzy: json['sfzy']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'classroomId': classroomId,
        'classroomnumber': classroomNumber,
        'classroomname': jsmc,
        'seatnumber': zws,
        'xqmc': campusName,
        'teachingBuildingName': buildingName,
        'idletime': idleTime,
        'time': date,
        'sfzy': sfzy,
        'JSMC': jsmc,
        'ZWS': zws,
      };
}

/// Campus option returned by `/njwhd/campusList`.
class ClassroomCampus {
  const ClassroomCampus({
    required this.campusId,
    required this.campusName,
  });

  final String campusId;
  final String campusName;

  factory ClassroomCampus.fromJson(Map<String, dynamic> json) {
    return ClassroomCampus(
      campusId: json['campusId']?.toString() ?? '',
      campusName: json['campusName']?.toString() ?? '',
    );
  }
}

/// Teaching building option returned by `/njwhd/tchBuildingList`.
class ClassroomBuilding {
  const ClassroomBuilding({
    required this.buildingId,
    required this.buildingName,
  });

  final String buildingId;
  final String buildingName;

  factory ClassroomBuilding.fromJson(Map<String, dynamic> json) {
    return ClassroomBuilding(
      buildingId: json['buildingId']?.toString() ?? '',
      buildingName: json['buildingName']?.toString() ?? '',
    );
  }
}

/// Class period node returned by `/njwhd/nodeLIst`.
class ClassroomNode {
  const ClassroomNode({
    required this.nodeId,
    required this.nodeName,
  });

  final String nodeId;
  final String nodeName;

  /// 节次代码：官方前端用 `nodeName` 作为 `nodeId` 查询参数（如 `01`），
  /// 缺失时回退到 `nodeId`。
  String get periodCode {
    final name = nodeName.trim();
    return name.isNotEmpty ? name : nodeId.trim();
  }

  /// 空闲教室接口的 `nodeId` 是「起始节次+结束节次」拼接，单节 `01` → `0101`。
  String periodNodeId({String? endCode}) {
    final start = periodCode;
    final endRaw = endCode?.trim() ?? '';
    final end = endRaw.isEmpty ? start : endRaw;
    return '$start$end';
  }

  factory ClassroomNode.fromJson(Map<String, dynamic> json) {
    return ClassroomNode(
      nodeId: json['nodeId']?.toString() ?? '',
      nodeName: json['nodeName']?.toString() ?? '',
    );
  }
}

/// Classroom type dictionary item returned by `/njwhd/getzzdzdb?table=zzdjslx`.
class ClassroomTypeOption {
  const ClassroomTypeOption({
    required this.code,
    required this.name,
  });

  final String code;
  final String name;

  factory ClassroomTypeOption.fromJson(Map<String, dynamic> json) {
    return ClassroomTypeOption(
      code: json['dm']?.toString() ?? '',
      name: json['dmmc']?.toString() ?? '',
    );
  }
}

/// Teaching calendar date range returned by `/njwhd/getGgjxzlDate`.
class ClassroomDateRange {
  const ClassroomDateRange({
    required this.startDate,
    required this.endDate,
  });

  final DateTime startDate;
  final DateTime endDate;

  static DateTime? tryParseDate(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parts = trimmed.split(RegExp(r'[-,/]'));
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    return DateTime(year, month, day);
  }

  factory ClassroomDateRange.fromJson(Map<String, dynamic> json) {
    final start = tryParseDate(json['startDate']?.toString());
    final end = tryParseDate(json['endDate']?.toString());
    if (start == null || end == null) {
      throw const FormatException('Invalid teaching calendar date range');
    }
    return ClassroomDateRange(startDate: start, endDate: end);
  }
}

/// Available filter options fetched from YDJWXT empty-classroom endpoints.
class ClassroomInquiryOptions {
  const ClassroomInquiryOptions({
    required this.campuses,
    required this.buildings,
    required this.nodes,
    required this.roomTypes,
    this.dateRange,
  });

  final List<ClassroomCampus> campuses;
  final List<ClassroomBuilding> buildings;
  final List<ClassroomNode> nodes;
  final List<ClassroomTypeOption> roomTypes;
  final ClassroomDateRange? dateRange;
}

/// Control settings and instructions returned by `/njwhd/jiaoshijieyong/queryJsjyKz`.
class ClassroomBorrowConfig {
  const ClassroomBorrowConfig({
    this.minReasonLength = 0,
    this.phoneRequired = false,
    this.skipReviewer = false,
    this.tips = '',
  });

  /// Minimum character count required for `applyReason` (`kzzs`).
  final int minReasonLength;

  /// Whether `phone` is required (`lxfssfbt == '1'`).
  final bool phoneRequired;

  /// Whether reviewer selection is skipped (`istsrycode == '1'`).
  final bool skipReviewer;

  /// Borrow guidelines/instructions (`tips`).
  final String tips;

  factory ClassroomBorrowConfig.fromJson(Map<String, dynamic> json) {
    final minLen = int.tryParse(json['kzzs']?.toString() ?? '') ?? 0;
    return ClassroomBorrowConfig(
      minReasonLength: minLen < 0 ? 0 : minLen,
      phoneRequired: json['lxfssfbt']?.toString() == '1',
      skipReviewer: json['istsrycode']?.toString() == '1',
      tips: json['tips']?.toString().trim() ?? '',
    );
  }
}

/// Reviewer option returned by `/njwhd/selectReviewer`.
class ClassroomReviewer {
  const ClassroomReviewer({
    required this.userId,
    required this.userRealName,
    this.userAccount = '',
    this.userEmail = '',
  });

  final String userId;
  final String userRealName;
  final String userAccount;
  final String userEmail;

  factory ClassroomReviewer.fromJson(Map<String, dynamic> json) {
    return ClassroomReviewer(
      userId: json['userid']?.toString() ?? '',
      userRealName: json['userrealname']?.toString() ?? '',
      userAccount: json['useraccount']?.toString() ?? '',
      userEmail: json['useremail']?.toString() ?? '',
    );
  }
}

/// Payload for submitting a classroom borrow application to `/njwhd/teacher/saveborrowingClassrooms`.
class ClassroomBorrowRequest {
  const ClassroomBorrowRequest({
    required this.classroomId,
    required this.borrowDate,
    required this.nodeNumber,
    required this.applyReason,
    this.phone = '',
    this.userIds = '',
    this.week = '',
    this.weekday = '',
    this.attendeeCount = '',
    this.purposeCode = '',
    this.isMultimedia = '',
    this.useLabEquipment = '',
    this.fjxsjdm = '',
  });

  final String classroomId;

  /// Date string (`yyyy-MM-dd`) mapped to backend `borrwdata`.
  final String borrowDate;

  /// Concatenated start/end node string (e.g. `'0102'`).
  final String nodeNumber;
  final String applyReason;
  final String phone;

  /// Comma-separated reviewer `userid`s.
  final String userIds;
  final String week;
  final String weekday;
  final String attendeeCount;
  final String purposeCode;
  final String isMultimedia;
  final String useLabEquipment;
  final String fjxsjdm;

  Map<String, dynamic> toJson() => {
        'classroomIds': classroomId,
        'week': week,
        'applyReason': applyReason,
        'nodeNumber': nodeNumber,
        'weekday': weekday,
        'phone': phone,
        'userIds': userIds,
        'hdrs': attendeeCount,
        'jyyt': purposeCode,
        'sfdmt': isMultimedia,
        'sfsysb': useLabEquipment,
        'borrwdata': borrowDate,
        'fjxsjdm': fjxsjdm,
      };
}

/// Borrow application record returned by `/njwhd/teacher/myBorrowingClassrooms`.
class ClassroomBorrowRecord {
  const ClassroomBorrowRecord({
    this.courseName = '',
    this.classroomName = '',
    this.weekly = '',
    this.dayOfWeek = '',
    this.classroomCapacity = '',
    this.node = '',
    this.campus = '',
    this.building = '',
    this.state = '',
    this.remarks = '',
    this.phone = '',
    this.ywInstanceId = '',
    this.jsjyId = '',
  });

  final String courseName;
  final String classroomName;
  final String weekly;
  final String dayOfWeek;
  final String classroomCapacity;
  final String node;
  final String campus;
  final String building;
  final String state;
  final String remarks;
  final String phone;
  final String ywInstanceId;
  final String jsjyId;

  bool get canRevoke =>
      state == '待审核' && ywInstanceId.isNotEmpty && jsjyId.isNotEmpty;

  factory ClassroomBorrowRecord.fromJson(Map<String, dynamic> json) {
    return ClassroomBorrowRecord(
      courseName: json['courseName']?.toString() ?? '',
      classroomName: json['jsmc']?.toString() ?? '',
      weekly: json['weekly']?.toString() ?? '',
      dayOfWeek: json['dayweek']?.toString() ?? '',
      classroomCapacity: json['classroomCapacity']?.toString() ?? '',
      node: json['node']?.toString() ?? '',
      campus: json['campus']?.toString() ?? '',
      building: json['tchBuilding']?.toString() ?? '',
      state: json['state']?.toString() ?? '',
      remarks: json['remarks']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      ywInstanceId: json['ywinstanceid']?.toString() ?? '',
      jsjyId: json['jsjyid']?.toString() ?? '',
    );
  }
}
