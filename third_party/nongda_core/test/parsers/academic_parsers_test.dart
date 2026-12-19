import 'package:flutter_test/flutter_test.dart';
import 'package:nongda_core/nongda_core.dart';

const String _timetableHtml = r'''
<table id="timetable">
  <tr><th>节次</th><th>周一</th><th>周二</th><th>周三</th></tr>
  <tr>
    <td>第1-2节</td>
    <td>
      <div class="kbcontent" id="c-0001-1">
        高等数学<br>
        <font title="教师">王老师</font><br>
        <font title="周次(节次)">1-16(周)[01-02节]</font><br>
        <font title="教室">十教 305</font>
      </div>
    </td>
    <td></td>
    <td>
      <div class="kbcontent" id="c-0003-1">
        大学英语<br>
        <font title="教师">李老师</font>
        <font title="周次(节次)">1-12(周),14-16(周)[03-04节]</font>
        <font title="教室">外语楼 201</font>
      </div>
    </td>
  </tr>
  <tr>
    <td>第3-4节</td>
    <td>
      <div class="kbcontent" id="c-0001-2">
        体育<br>
        <font title="教师">赵老师</font>
        <font title="周次(节次)">1-8(周)</font>
        <font title="教室">操场</font>
      </div>
      <div class="kbcontent" id="c-0002-2">
        线性代数<br>
        <font title="教师">孙老师</font>
        <font title="周次(节次)">2-16(周)[05-06节]</font>
        <font title="教室">理教 101</font>
      </div>
    </td>
  </tr>
</table>
''';

void main() {
  group('TimetableHtmlParser', () {
    test('解析正常课表：星期列偏移、教师/周次/教室、节次与回退节次', () {
      final courses = TimetableHtmlParser.parseTimetable(_timetableHtml);

      expect(courses, hasLength(4));

      final math = courses[0];
      expect(math.id, 'c-0001-1');
      expect(math.name, '高等数学');
      expect(math.teacher, '王老师');
      expect(math.classroom, '十教 305');
      expect(math.weeks, '1-16(周)');
      expect(math.periods, '01-02');
      expect(math.dayOfWeek, 1);
      expect(math.startPeriod, 1);
      expect(math.endPeriod, 2);

      final english = courses[1];
      expect(english.id, 'c-0003-1');
      expect(english.name, '大学英语');
      expect(english.teacher, '李老师');
      expect(english.classroom, '外语楼 201');
      expect(english.weeks, '1-12,14-16(周)');
      expect(english.periods, '03-04');
      expect(english.dayOfWeek, 3);
      expect(english.startPeriod, 3);
      expect(english.endPeriod, 4);

      // 没有 [xx-xx节] 时用 id 最后一段 slot=2 推算 (slot-1)*2+1 .. +1。
      final pe = courses[2];
      expect(pe.id, 'c-0001-2');
      expect(pe.name, '体育');
      expect(pe.weeks, '1-8(周)');
      expect(pe.periods, '');
      expect(pe.dayOfWeek, 1);
      expect(pe.startPeriod, 3);
      expect(pe.endPeriod, 4);

      final linear = courses[3];
      expect(linear.id, 'c-0002-2');
      expect(linear.name, '线性代数');
      expect(linear.weeks, '2-16(周)');
      expect(linear.periods, '05-06');
      expect(linear.startPeriod, 5);
      expect(linear.endPeriod, 6);
    });

    test('一个单元格多个课程块按 ----------<br> 拆分并生成 block id', () {
      const html = r'''
<table id="timetable">
  <tr><td>节次</td><td>周一</td></tr>
  <tr><td>1</td><td>
    <div class="kbcontent" id="c-0004-1">
      课程A<br>
      <font title="教师">甲</font><br>
      <font title="周次(节次)">1-4(周)[01-02节]</font><br>
      <font title="教室">A101</font>
      ----------<br>
      课程B<br>
      <font title="教师">乙</font><br>
      <font title="周次(节次)">5-8(周)[01-02节]</font><br>
      <font title="教室">B202</font>
    </div>
  </td></tr>
</table>
''';

      final courses = TimetableHtmlParser.parseTimetable(html);
      expect(courses, hasLength(2));
      expect(courses[0].id, 'c-0004-1_block1');
      expect(courses[0].name, '课程A');
      expect(courses[0].teacher, '甲');
      expect(courses[0].classroom, 'A101');
      expect(courses[0].startPeriod, 1);
      expect(courses[0].endPeriod, 2);
      expect(courses[1].id, 'c-0004-1_block2');
      expect(courses[1].name, '课程B');
      expect(courses[1].teacher, '乙');
      expect(courses[1].classroom, 'B202');
    });

    test('finder 标签必须是 教师，写成 老师 时教师为空', () {
      const html = r'''
<table id="timetable">
  <tr><td>节次</td><td>周一</td></tr>
  <tr><td>1</td><td>
    <div class="kbcontent" id="c-0005-1">
      课程C<br>
      <font title="老师">旧标签</font>
      <font title="周次(节次)">1-2(周)[01-02节]</font>
    </div>
  </td></tr>
</table>
''';
      final courses = TimetableHtmlParser.parseTimetable(html);
      expect(courses, hasLength(1));
      expect(courses.single.teacher, '');
      expect(TimetableHtmlParser.teacherLabel, '教师');
    });

    test('没有课表表格抛 UpstreamChangedException，空表格返回空列表', () {
      expect(
        () => TimetableHtmlParser.parseTimetable('<div>没有表格</div>'),
        throwsA(
          isA<UpstreamChangedException>().having(
            (e) => e.message,
            'message',
            '未找到课表表格',
          ),
        ),
      );
      expect(
        TimetableHtmlParser.parseTimetable('<table id="timetable"></table>'),
        isEmpty,
      );
      // 没有 id 时回退到第一个 table。
      expect(
        TimetableHtmlParser.parseTimetable(
          '<table><tr><td>h</td><td>d</td></tr></table>',
        ),
        isEmpty,
      );
    });
  });

  group('WeekParser', () {
    test('parseWeeks 支持范围/列表/倒置范围/去重排序与脏数据跳过', () {
      expect(WeekParser.parseWeeks('1-10,13(周)'), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 13]);
      expect(WeekParser.parseWeeks('1,3,5,7,9(周)'), [1, 3, 5, 7, 9]);
      expect(WeekParser.parseWeeks('3-1(周)'), [1, 2, 3]);
      expect(WeekParser.parseWeeks('5,5,2(周)'), [2, 5]);
      expect(WeekParser.parseWeeks('abc,1-x,4(周)'), [4]);
      expect(WeekParser.parseWeeks(''), isEmpty);
      expect(WeekParser.parseWeeks('(周)'), isEmpty);
    });

    test('formatWeeksRange/formatWeeks/formatWeeksForCourse 压缩输出', () {
      expect(WeekParser.formatWeeksRange([5, 2, 3, 4, 1]), '1-5');
      expect(WeekParser.formatWeeksRange([1, 2, 4, 6, 7]), '1-2,4,6-7');
      expect(WeekParser.formatWeeksRange([]), '');
      expect(WeekParser.formatWeeks([3]), '第3周');
      expect(WeekParser.formatWeeks([2, 4]), '第2,4周');
      expect(WeekParser.formatWeeks([]), '');
      expect(WeekParser.formatWeeksForCourse([1, 2, 3, 5]), '1-3,5(周)');
      expect(WeekParser.formatWeeksForCourse([]), '');
    });
  });

  group('YdjwxtJsonParser', () {
    test('extractFirstWeekMonday 按 xqid=1 找周一并回推 (zc-1)*7 天', () {
      final json = {
        'data': [
          {
            'date': [
              {'xqid': '7', 'mxrq': '2026-09-20', 'zc': '3'},
              {'xqid': '1', 'mxrq': '2026-09-14', 'zc': '3'},
            ],
          },
        ],
      };
      final monday = YdjwxtJsonParser.extractFirstWeekMonday(json);
      expect(monday, DateTime(2026, 8, 31));

      expect(YdjwxtJsonParser.extractFirstWeekMonday({'data': []}), isNull);
      expect(YdjwxtJsonParser.extractFirstWeekMonday({'data': 'oops'}), isNull);
      expect(
        YdjwxtJsonParser.extractFirstWeekMonday({
          'data': [
            {'date': []},
          ],
        }),
        isNull,
      );
    });

    test('extractFirstWeekMonday 非 Map 日期项触发 onError 并返回 null', () {
      Object? captured;
      final result = YdjwxtJsonParser.extractFirstWeekMonday(
        {
          'data': [
            {
              'date': ['not-a-map'],
            },
          ],
        },
        onError: (e) => captured = e,
      );
      expect(result, isNull);
      expect(captured, isNotNull);
    });

    test('parseWeekJson 解析 classTime 长编码、缺省周次拼接、day 0 归到周日', () {
      final json = {
        'data': [
          {
            'courses': [
              {
                'courseName': '数据结构',
                'teacherName': '陈老师',
                'classroomName': '十教 101',
                'weekDay': '1',
                'classTime': '10304',
                'classWeek': '1-16',
                'jx0408id': 'J-1',
              },
              {
                'courseName': '操作系统',
                'weekDay': '6',
                'classTime': '609101112',
                'classWeek': '2-8(周)',
              },
              {
                'courseName': '周日实验',
                'weekDay': '0',
                'classTime': '',
                'weekNoteDetail': '103,104',
                'coursesNote': '4',
              },
              {'courseName': ''},
            ],
          },
        ],
      };

      final courses = YdjwxtJsonParser.parseWeekJson(json);
      expect(courses, hasLength(3));

      final ds = courses[0];
      expect(ds.id, 'J-1');
      expect(ds.name, '数据结构');
      expect(ds.teacher, '陈老师');
      expect(ds.classroom, '十教 101');
      expect(ds.dayOfWeek, 1);
      expect(ds.periods, '03-04');
      expect(ds.startPeriod, 3);
      expect(ds.endPeriod, 4);
      expect(ds.weeks, '1-16(周)');

      final os = courses[1];
      expect(os.id, '操作系统_6_9');
      expect(os.dayOfWeek, 6);
      expect(os.periods, '09-12');
      expect(os.startPeriod, 9);
      expect(os.endPeriod, 12);
      // 已带 (周) 后缀不再重复拼接。
      expect(os.weeks, '2-8(周)');

      final sunday = courses[2];
      expect(sunday.dayOfWeek, 7);
      expect(sunday.startPeriod, 3);
      // coursesNote=4 把 103,104 的结束节次补到 3+4-1=6。
      expect(sunday.endPeriod, 6);
      expect(sunday.periods, '03-06');
      expect(sunday.weeks, '(周)');
    });

    test('parseWeekJson 空数据返回空，mergeWeeks 按五元组去重', () {
      expect(YdjwxtJsonParser.parseWeekJson({}), isEmpty);
      expect(YdjwxtJsonParser.parseWeekJson({'data': []}), isEmpty);
      expect(
        YdjwxtJsonParser.parseWeekJson({
          'data': [
            {'courses': 'bad'},
          ],
        }),
        isEmpty,
      );

      CourseModel c(String id, {String room = 'A101'}) => CourseModel(
            id: id,
            name: '高数',
            teacher: '王老师',
            classroom: room,
            weeks: '1-16(周)',
            periods: '01-02',
            dayOfWeek: 1,
            startPeriod: 1,
            endPeriod: 2,
          );
      final merged = YdjwxtJsonParser.mergeWeeks([
        [c('a'), c('b', room: 'B202')],
        [c('c'), c('d', room: 'B202')],
      ]);
      expect(merged.map((e) => e.id).toList(), ['a', 'b']);
    });
  });

  group('ScoreParser', () {
    test('parseSemesterList 解析当前学期标记与回退字段', () {
      final list = ScoreParser.parseSemesterList([
        {'semesterId': '2025-2026-2', 'semesterName': '2025-2026-2', 'isdqxq': '1'},
        {'semesterId': '2025-2026-1', 'isdqxq': '0'},
        {'semesterName': '无 id 学期', 'isdqxq': 1},
        'not-a-map',
      ]);

      expect(list, hasLength(3));
      expect(list[0].id, '2025-2026-2');
      expect(list[0].name, '2025-2026-2');
      expect(list[0].isActive, isTrue);
      expect(list[0].value, '2025-2026-2');
      expect(list[0].xq, '2');

      expect(list[1].id, '2025-2026-1');
      expect(list[1].name, '2025-2026-1');
      expect(list[1].isActive, isFalse);

      expect(list[2].id, '');
      expect(list[2].name, '无 id 学期');
      // isdqxq 统一走 toString() == '1'，数字 1 也识别为当前学期。
      expect(list[2].isActive, isTrue);
      expect(list[2].xq, '');
      expect(list[0], SemesterModel(id: '2025-2026-2', name: '不同名字'));
    });

    test('parseScoreList 解析成绩字段并处理缺省与异常载荷', () {
      final scores = ScoreParser.parseScoreList([
        {
          'achievement': [
            {
              'courseName': '高等数学',
              'fraction': 92,
              'credit': 4.5,
              'examinationNature': '正常考试',
              'curriculumAttributes': '必修',
              'courseNature': '公共基础',
              'kcbh': 'A001',
              'cj0708id': 'cj-1',
            },
            {'fraction': 60},
            'skip-me',
          ],
        },
      ]);

      expect(scores, hasLength(2));
      expect(scores[0].courseName, '高等数学');
      expect(scores[0].score, '92');
      expect(scores[0].credit, '4.5');
      expect(scores[0].examType, '正常考试');
      expect(scores[0].curriculumAttributes, '必修');
      expect(scores[0].courseNature, '公共基础');
      expect(scores[0].courseCode, 'A001');
      expect(scores[0].id, 'cj-1');

      expect(scores[1].courseName, '未知课程');
      expect(scores[1].score, '60');
      expect(scores[1].credit, isNull);
      expect(scores[1].examType, '正常考试');
      expect(scores[1].id, isNull);

      expect(ScoreParser.parseScoreList([]), isEmpty);
      expect(ScoreParser.parseScoreList(['bad']), isEmpty);
      expect(
        ScoreParser.parseScoreList([
          {'achievement': null},
        ]),
        isEmpty,
      );
    });

    test('isAuthError 识别 token 失效码与提示文案', () {
      expect(ScoreParser.isAuthError('401', null), isTrue);
      expect(ScoreParser.isAuthError('-1', null), isTrue);
      expect(ScoreParser.isAuthError('0', null), isTrue);
      expect(ScoreParser.isAuthError('200', '登录已失效'), isTrue);
      expect(ScoreParser.isAuthError('200', 'token expired'), isTrue);
      expect(ScoreParser.isAuthError('200', 'Token 无效'), isTrue);
      expect(ScoreParser.isAuthError('200', 'ok'), isFalse);
      expect(ScoreParser.isAuthError(null, null), isFalse);
    });
  });

  group('ExamParser', () {
    test('buildTaskExamUrl 补全 host、追加 ut=s 并保留 fragment', () {
      final fromRelative = ExamParser.buildTaskExamUrl(
        '/my/course/studentexam?courseId=1&taskrefId=99#/exam',
      );
      expect(fromRelative, startsWith(ExamParser.hostPrefix));
      expect(fromRelative, endsWith('#/exam'));
      final relUri = Uri.parse(fromRelative.split('#').first);
      expect(relUri.queryParameters, {
        'courseId': '1',
        'taskrefId': '99',
        'ut': 's',
      });

      final withoutSlash = ExamParser.buildTaskExamUrl('foo/bar?x=1');
      expect(withoutSlash, startsWith('${ExamParser.hostPrefix}/foo/bar'));
      expect(Uri.parse(withoutSlash).queryParameters['ut'], 's');

      final keepsExisting = ExamParser.buildTaskExamUrl(
        'https://example.invalid/exam?ut=x&id=1',
      );
      expect(Uri.parse(keepsExisting).queryParameters, {'ut': 'x', 'id': '1'});
    });

    test('parseExamListHtml 解析 title/dt/aria 回退与 taskrefId/examId', () {
      const html = r'''
<ul class="ks_list">
  <li data="/my/course/studentexam?courseId=1&taskrefId=777&ut=s" title="期末考试" data-stopexam="1">
    <span class="ks_state">未开始</span>
  </li>
  <li data="https://mooc1-api.chaoxing.com/my/course/studentexam?examId=888">
    <dl class="ks_text" aria-label="考试名称：补考;考试状态：已完成;">
      <dt>补考</dt>
    </dl>
  </li>
  <li data="https://mooc1-api.chaoxing.com/my/course/studentexam?courseId=2">
    <dl class="ks_text" aria-label="考试名称：随堂测验;考试状态：进行中;">
      <dt></dt>
    </dl>
  </li>
  <li>没有 data 的项应跳过</li>
</ul>
''';
      final items = ExamParser.parseExamListHtml(html);
      expect(items, hasLength(3));

      expect(items[0]['id'], '777');
      expect(items[0]['title'], '期末考试');
      expect(items[0]['status'], '未开始');
      expect(items[0]['stopExam'], '1');
      expect(items[0]['dataUrl'], contains('ut=s'));

      expect(items[1]['id'], '888');
      expect(items[1]['title'], '补考');
      expect(items[1]['status'], '已完成');
      expect(items[1]['stopExam'], '0');

      expect(items[2]['id'], items[2]['dataUrl']);
      expect(items[2]['title'], '随堂测验');
      expect(items[2]['status'], '进行中');
    });

    test('parseExamDetailHtml 解析开始/结束时间与姓名学号', () {
      const html = r'''
<div class="result_Main">
  <div class="row">姓名：张三 学号：20240001</div>
  <p>领取时间：2026-12-20 09:00:00</p>
  <p>提交时间：2026-12-20 11:00:00</p>
</div>
''';
      final detail = ExamParser.parseExamDetailHtml(html)!;
      expect(detail.startTime, DateTime(2026, 12, 20, 9));
      expect(detail.endTime, DateTime(2026, 12, 20, 11));
      expect(detail.allTimes, [DateTime(2026, 12, 20, 9), DateTime(2026, 12, 20, 11)]);
      expect(detail.rawTimeStrs, ['2026-12-20 09:00:00', '2026-12-20 11:00:00']);
      expect(detail.studentName, '张三');
      expect(detail.studentId, '20240001');
      expect(detail.displayTime, detail.startTime);
    });

    test('parseExamDetailHtml 解析考试时间表格的 MM-dd 范围并参考年份', () {
      const html = r'''
<table>
  <tr><td>考试时间</td><td>12-25 09:00-12-25 11:30</td></tr>
</table>
''';
      final detail = ExamParser.parseExamDetailHtml(
        html,
        referenceTime: DateTime(2026, 11, 1),
      )!;
      expect(detail.startTime, DateTime(2026, 12, 25, 9));
      expect(detail.endTime, DateTime(2026, 12, 25, 11, 30));
      expect(detail.rawTimeStrs, ['12-25 09:00', '12-25 11:30']);
      expect(detail.studentName, isNull);
      expect(detail.studentId, isNull);
    });

    test('parseExamDetailHtml 忽略 dynamicNowTime，无时间返回 null', () {
      const withDynamicClock = r'''
<div id="dynamicNowTime">2026-12-18 15:00:00</div>
<div class="result_Main"><p>考试时间：2026-12-20 09:00</p></div>
''';
      final detail = ExamParser.parseExamDetailHtml(withDynamicClock)!;
      expect(detail.startTime, DateTime(2026, 12, 20, 9));
      expect(detail.endTime, isNull);
      expect(detail.allTimes, [DateTime(2026, 12, 20, 9)]);

      expect(
        ExamParser.parseExamDetailHtml('<div>没有时间信息</div>'),
        isNull,
      );
      expect(
        ExamParser.parseExamDetailHtml('<div id="dynamicNowTime">2026-12-18 15:00</div>'),
        isNull,
      );
    });

    test('parseDateTimeString 支持多种格式并拒绝非法字符串', () {
      expect(ExamParser.parseDateTimeString('2026-12-20 09:30:15'), DateTime(2026, 12, 20, 9, 30, 15));
      expect(ExamParser.parseDateTimeString(' 2026-12-20 09:30 '), DateTime(2026, 12, 20, 9, 30));
      expect(ExamParser.parseDateTimeString('2026-12-20T09:30:15'), DateTime(2026, 12, 20, 9, 30, 15));
      expect(ExamParser.parseDateTimeString('not a date'), isNull);
    });

    test('考试状态与待考筛选纯逻辑', () {
      expect(ExamParser.isPendingOrUnfinished('未开始'), isTrue);
      expect(ExamParser.isPendingOrUnfinished('进行中'), isTrue);
      expect(ExamParser.isPendingOrUnfinished('待考'), isTrue);
      expect(ExamParser.isPendingOrUnfinished('未交'), isTrue);
      expect(ExamParser.isPendingOrUnfinished(' 考试中 '), isTrue);
      expect(ExamParser.isPendingOrUnfinished('已完成'), isFalse);
      expect(ExamParser.isPendingOrUnfinished('已结束'), isFalse);
      expect(ExamParser.isPendingOrUnfinished(''), isFalse);
      expect(ExamParser.isPendingOrUnfinished('其他'), isFalse);

      final now = DateTime(2026, 12, 18, 15);
      final today = ExamScheduleModel(
        id: '1',
        title: '今天的考试',
        time: DateTime(2026, 12, 18),
      );
      final past = ExamScheduleModel(
        id: '2',
        title: '昨天的考试',
        time: DateTime(2026, 12, 17, 23, 59),
      );
      final undated = ExamScheduleModel(id: '3', title: '无时间');
      final tomorrow = ExamScheduleModel(
        id: '4',
        title: '明天的考试',
        time: DateTime(2026, 12, 19, 9),
      );

      expect(ExamParser.isUpcomingOrToday(today, now), isTrue);
      expect(ExamParser.isUpcomingOrToday(past, now), isFalse);
      expect(ExamParser.isUpcomingOrToday(undated, now), isTrue);
      expect(
        ExamParser.filterUpcomingAndToday([past, today, undated, tomorrow], now)
            .map((e) => e.id)
            .toList(),
        ['1', '3', '4'],
      );
    });

    test('ExamScheduleModel JSON 往返、排序与当前学期判断', () {
      final exam = ExamScheduleModel(
        id: 'e1',
        title: '期中考试',
        courseName: '高等数学',
        time: DateTime(2026, 12, 20, 9),
        endTime: DateTime(2026, 12, 20, 11),
        allTimes: [DateTime(2026, 12, 20, 9)],
        rawTimeStrs: const ['2026-12-20 09:00'],
        detailUrl: 'https://example.invalid/exam/1',
        status: '未开始',
        isManual: true,
        location: '十教 101',
        remarks: '闭卷',
        studentName: '张三',
        studentId: '20240001',
        createdAt: DateTime(2026, 12, 1),
      );
      final roundTrip = ExamScheduleModel.fromJson(exam.toJson());
      expect(roundTrip.id, 'e1');
      expect(roundTrip.title, '期中考试');
      expect(roundTrip.courseName, '高等数学');
      expect(roundTrip.time, DateTime(2026, 12, 20, 9));
      expect(roundTrip.endTime, DateTime(2026, 12, 20, 11));
      expect(roundTrip.allTimes, [DateTime(2026, 12, 20, 9)]);
      expect(roundTrip.rawTimeStrs, ['2026-12-20 09:00']);
      expect(roundTrip.location, '十教 101');
      expect(roundTrip.isManual, isTrue);
      expect(roundTrip.createdAt, DateTime(2026, 12, 1));
      expect(roundTrip.startTime, DateTime(2026, 12, 20, 9));

      final copy = exam.copyWith(title: '期末考试', status: '已完成');
      expect(copy.title, '期末考试');
      expect(copy.status, '已完成');
      expect(copy.time, exam.time);

      final undated = ExamScheduleModel(id: 'e2', title: '无时间');
      final earlier = ExamScheduleModel(id: 'e3', title: '早', time: DateTime(2026, 10, 1));
      expect(ExamScheduleModel.compareTime(exam, undated), lessThan(0));
      expect(ExamScheduleModel.compareTime(undated, exam), greaterThan(0));
      expect(ExamScheduleModel.compareTime(undated, undated), 0);
      expect(ExamScheduleModel.compareTime(earlier, exam), lessThan(0));

      expect(exam.isCurrentSemester(firstWeekMonday: DateTime(2026, 9, 7)), isTrue);
      expect(
        ExamScheduleModel(id: 'e4', title: '暑假', time: DateTime(2026, 7, 1))
            .isCurrentSemester(firstWeekMonday: DateTime(2026, 9, 7)),
        isFalse,
      );
      expect(undated.isCurrentSemester(), isTrue);
    });
  });

  group('ClassroomParser', () {
    test('isSuccess / isAuthError / extractMessage 判定', () {
      expect(ClassroomParser.isSuccess({'code': '1'}), isTrue);
      expect(ClassroomParser.isSuccess({'code': 1}), isTrue);
      expect(ClassroomParser.isSuccess({'code': '0'}), isFalse);

      expect(ClassroomParser.isAuthError({'code': '401'}), isTrue);
      expect(ClassroomParser.isAuthError({'code': '403'}), isTrue);
      expect(ClassroomParser.isAuthError({'code': '1', 'Msg': 'Token 过期'}), isTrue);
      expect(ClassroomParser.isAuthError({'code': '1', 'msg': '请先登录'}), isTrue);
      expect(ClassroomParser.isAuthError({'code': '1', 'msg': '未授权'}), isTrue);
      expect(ClassroomParser.isAuthError({'code': '1', 'msg': 'ok'}), isFalse);

      expect(ClassroomParser.extractMessage({'Msg': ' 教室已占用 '}), '教室已占用');
      expect(ClassroomParser.extractMessage({'msg': '  '}), isNull);
      expect(ClassroomParser.extractMessage({}), isNull);
    });

    test('parseDateRange 解析教学日历并拒绝异常数据', () {
      final range = ClassroomParser.parseDateRange({
        'data': [
          {'startDate': '2026-09-01', 'endDate': '2027-01-15'},
        ],
      })!;
      expect(range.startDate, DateTime(2026, 9, 1));
      expect(range.endDate, DateTime(2027, 1, 15));

      expect(ClassroomParser.parseDateRange({'data': []}), isNull);
      expect(ClassroomParser.parseDateRange({'data': 'bad'}), isNull);
      expect(
        ClassroomParser.parseDateRange({
          'data': [
            {'startDate': 'bad', 'endDate': '2027-01-15'},
          ],
        }),
        isNull,
      );
      expect(ClassroomDateRange.tryParseDate('2026/9/1'), DateTime(2026, 9, 1));
      expect(ClassroomDateRange.tryParseDate(''), isNull);
      expect(ClassroomDateRange.tryParseDate('2026-09'), isNull);
    });

    test('parseClassroomsJson 支持分组与扁平两种载荷', () {
      final rooms = ClassroomParser.parseClassroomsJson({
        'data': [
          {
            'teachingBuildingName': '十一教',
            'classroomList': [
              {
                'classroomId': '1053',
                'classroomname': '1053',
                'classroomnumber': '1053',
                'seatnumber': '40',
                'xqmc': '校本部',
                'idletime': '01小节',
                'time': '2026-12-15',
              },
            ],
          },
          {'classroomname': '205', 'ZWS': '60'},
          'skip-me',
        ],
      });

      expect(rooms, hasLength(2));
      expect(rooms[0].buildingName, '十一教');
      expect(rooms[0].jsmc, '1053');
      expect(rooms[0].zws, '40');
      expect(rooms[0].classroomId, '1053');
      expect(rooms[0].campusName, '校本部');
      expect(rooms[0].idleTime, '01小节');
      expect(rooms[0].date, '2026-12-15');

      expect(rooms[1].buildingName, '');
      expect(rooms[1].jsmc, '205');
      expect(rooms[1].zws, '60');
    });

    test('节次代码、借用配置与可撤销状态纯逻辑', () {
      const node = ClassroomNode(nodeId: '01', nodeName: '01');
      expect(node.periodCode, '01');
      expect(node.periodNodeId(), '0101');
      expect(node.periodNodeId(endCode: '02'), '0102');
      expect(const ClassroomNode(nodeId: '02', nodeName: '').periodCode, '02');

      final config = ClassroomParser.parseBorrowConfig({
        'data': {
          'kzzs': '8',
          'lxfssfbt': '1',
          'istsrycode': '1',
          'tips': ' 请提前申请 ',
        },
      });
      expect(config.minReasonLength, 8);
      expect(config.phoneRequired, isTrue);
      expect(config.skipReviewer, isTrue);
      expect(config.tips, '请提前申请');
      expect(
        ClassroomParser.parseBorrowConfig({'data': []}).minReasonLength,
        0,
      );

      final record = ClassroomParser.parseBorrowRecords({
        'data': [
          {
            'courseName': '班会',
            'jsmc': '十教 101',
            'state': '待审核',
            'ywinstanceid': 'yw1',
            'jsjyid': 'js1',
          },
          {'jsmc': '十教 102', 'state': '已通过', 'ywinstanceid': 'yw2', 'jsjyid': 'js2'},
        ],
      });
      expect(record, hasLength(2));
      expect(record[0].classroomName, '十教 101');
      expect(record[0].canRevoke, isTrue);
      expect(record[1].canRevoke, isFalse);
    });
  });
}
