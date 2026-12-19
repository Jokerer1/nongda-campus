import 'package:dio/dio.dart';
import '../models/classroom_models.dart';
import '../models/exam_models.dart';
import '../models/homework_models.dart';
import '../models/library_book_models.dart';
import '../models/library_models.dart';
import '../models/notice_models.dart';
import '../models/score_model.dart';
import '../models/timetable_models.dart';

/// Pure-Dart gateway interface for YDJWXT timetable fetching.
abstract interface class TimetableGateway {
  /// Fetches raw JSON for a single [week] (`1..20`).
  Future<Map<String, dynamic>> fetchRawWeekJson(int week);

  /// Fetches and merges a full semester timetable across `1..maxWeeks`.
  Future<TimetableFetchResult> fetchSemesterTimetable({
    int maxWeeks = 20,
    DateTime? firstWeekMonday,
    void Function(String progress)? onProgress,
  });
}

/// Pure-Dart gateway interface for YDJWXT semester & score queries.
abstract interface class ScoreGateway {
  /// Fetches available semesters from YDJWXT.
  Future<List<SemesterModel>> fetchSemesterList();

  /// Fetches scores for the given [semester] ID.
  Future<List<ScoreModel>> fetchScores({required String semester});
}

/// Pure-Dart gateway interface for Chaoxing exam schedule queries.
abstract interface class ExamGateway {
  /// Fetches raw exam list items from Chaoxing.
  Future<List<Map<String, String>>> fetchExamListItems();

  /// Fetches detail timing and student info for a single [taskUrl].
  Future<ExamDetailInfo?> fetchExamDetail(String taskUrl);

  /// Fetches pending/upcoming exams with details resolved.
  Future<List<ExamScheduleModel>> fetchExams({DateTime? now});
}

/// Pure-Dart gateway interface for YDJWXT empty classroom queries.
abstract interface class ClassroomGateway {
  /// Fetches available campuses, buildings, nodes, room types, and date range.
  Future<ClassroomInquiryOptions> fetchOptions({String campusId = ''});

  /// Fetches teaching buildings filtered by optional [campusId].
  Future<List<ClassroomBuilding>> fetchBuildings({String campusId = ''});

  /// Queries empty classrooms matching the given filter criteria on YDJWXT.
  ///
  /// [nodeId] is the concatenation `起始节次 + 结束节次` (e.g. single period
  /// `01` → `'0101'`), matching the official frontend's `getIdleClassroom`.
  /// [campusId] and [roomTypeCode] map to `campusId` and `jslx`.
  Future<List<ClassroomModel>> queryClassrooms({
    required String date,
    required String nodeId,
    String buildingId = '',
    String campusId = '',
    String roomTypeCode = '',
  });

  /// Fetches classroom borrow rules and instructions (`/jiaoshijieyong/queryJsjyKz`).
  Future<ClassroomBorrowConfig> fetchBorrowConfig();

  /// Fetches available reviewers for [classroomId] (`/selectReviewer`).
  Future<List<ClassroomReviewer>> fetchBorrowReviewers({
    required String classroomId,
    String ywcode = '007',
  });

  /// Uploads an optional attachment before submitting (`/jsjysq/upload`).
  Future<void> uploadBorrowAttachment({
    required List<int> bytes,
    required String filename,
  });

  /// Submits a classroom borrow application (`/teacher/saveborrowingClassrooms`).
  Future<void> submitBorrowApplication(ClassroomBorrowRequest request);

  /// Fetches the user's classroom borrow records (`/teacher/myBorrowingClassrooms`).
  Future<List<ClassroomBorrowRecord>> fetchBorrowRecords();

  /// Revokes a pending classroom borrow application (`/examine/jsjy_cs`).
  Future<void> revokeBorrowApplication({
    required String shid,
    required String jyid,
  });
}

/// Pure-Dart gateway interface for Chaoxing homework queries.
abstract interface class HomeworkGateway {
  /// Fetches and parses homework items for [studentId].
  Future<List<HomeworkModel>> fetchHomeworkList({
    required String studentId,
    DateTime? now,
  });
}

/// Pure-Dart gateway interface for Chaoxing notice queries.
abstract interface class NoticeGateway {
  /// Fetches a page of notices. Pass [lastValue] for pagination.
  Future<NoticeResult> fetchMessageList({String? lastValue, int? year});

  /// Fetches detailed notice payload by [uuid].
  Future<Map<String, dynamic>> fetchNoticeDetail(String uuid);

  /// Marks a notice as read by [noticeId].
  Future<void> setNoticeRead(String noticeId);
}

/// Pure-Dart gateway interface for Chaoxing library seat reservation.
abstract interface class LibraryGateway {
  /// Fetches library seat index data (current & recent reservations, config).
  Future<LibraryIndexData> fetchIndexData();

  /// Fetches reading rooms for the given [day] (`yyyy-MM-dd`).
  Future<List<LibraryRoomModel>> fetchRoomList({required String day});

  /// Checks reservation window status for [roomId] on [day].
  Future<Map<String, dynamic>> checkReserveWindow({
    required int roomId,
    required String day,
  });

  /// Fetches seat grid coordinates and obstacles for [roomId].
  Future<LibrarySeatGridData> fetchSeatGrid({required int roomId});

  /// Fetches occupied seat numbers for [roomId] in `[startTime, endTime]` on [day].
  Future<Set<String>> fetchUsedSeats({
    required int roomId,
    required String startTime,
    required String endTime,
    required String day,
  });

  /// Submits a standard seat reservation.
  Future<LibraryReserveModel> submitReservation({
    required int roomId,
    required String seatNum,
    required String day,
    required String startTime,
    required String endTime,
  });

  /// Fetches library level names (`type`: 0=building, 1=floor, 2=room).
  Future<List<String>> fetchLevels({
    required int type,
    String? firstLevelName,
    String? secondLevelName,
  });

  /// Fetches quick-reserve live open/close times and current date.
  Future<Map<String, dynamic>> fetchLiveStartEndTime();

  /// Matches an available seat for quick reservation.
  Future<LibraryMatchedSeatModel> matchSeat({
    required String startTime,
    required String endTime,
    String firstLevelName = '',
    String secondLevelName = '',
    String thirdLevelName = '',
  });

  /// Submits a quick-matched seat reservation.
  Future<LibraryReserveModel> submitQuickReservation({
    required int roomId,
    required String seatNum,
    required String day,
    required String startTime,
    required String endTime,
  });

  /// Cancels an active reservation by [reserveId].
  Future<bool> cancelReservation(int reserveId);

  /// Signs in to an active reservation.
  Future<bool> signInSeat(LibraryReserveModel reserve);

  /// Signs back (releases) a seated reservation.
  Future<bool> signBackSeat(LibraryReserveModel reserve, {String? objectId});

  /// Fetches a single cursor-paginated page of seat reservation history.
  Future<LibraryReserveHistoryPage> fetchReserveHistoryPage({
    int indexId = 0,
    int pageSize = 20,
    int type = -1,
  });

  /// Fetches seat reservation history across pages, stopping early once
  /// records precede [since].
  Future<List<LibraryReserveModel>> fetchReserveHistory({
    DateTime? since,
    int pageSize = 20,
    int type = -1,
    int maxPages = 50,
  });
}

/// Pure-Dart gateway interface for HUNAU OPAC book search and holdings.
abstract interface class LibraryBookGateway {
  /// Searches library books across all paginated pages.
  Future<LibraryBookSearchResult> searchBooks({
    required String keyword,
    String searchType = 'title',
    CancelToken? cancelToken,
    void Function(int current, int total)? onProgress,
  });

  /// Fetches detailed metadata and physical holdings for [book].
  Future<LibraryBookDetail> fetchBookDetail(LibraryBook book);

  /// Fetches the user's current OPAC borrowing records.
  Future<LibraryBorrowStatus> getBorrowingRecords({CancelToken? cancelToken});

  /// Renews a borrowed book via OPAC `renewAjax.action`.
  Future<LibraryRenewResult> renewBook({
    required String sn,
    required String token,
    required String renewParam,
    CancelToken? cancelToken,
  });
}
