/// 湖南农大作息表。
///
/// 一天 6 个「大节」，1 大节 = 2 小节，两小节之间 10 分钟课间。
/// 数据来自学校导出的课表（学号.xls）：
///
///   第一大节 08:00-09:40    第二大节 10:05-11:45
///   第三大节 14:30-16:10    第四大节 16:35-18:15
///   第五大节 19:30-21:10    第六大节 21:20-23:00
///
/// 换算成小节：第 1 节 08:00、第 2 节 08:55、第 3 节 10:05、第 4 节 11:00、
/// 第 5 节 14:30、第 6 节 15:25、第 7 节 16:35、第 8 节 17:30、
/// 第 9 节 19:30、第 10 节 20:25、第 11 节 21:20、第 12 节 22:15。
library;

const List<int> _majorStarts = <int>[
  8 * 60, // 08:00
  10 * 60 + 5, // 10:05
  14 * 60 + 30, // 14:30
  16 * 60 + 35, // 16:35
  19 * 60 + 30, // 19:30
  21 * 60 + 20, // 21:20
];

/// 第 n 小节开始于当天第几分钟（从 0 点算）。
int minuteOfPeriod(int period) {
  final p = period.clamp(1, 99);
  final major = (p - 1) ~/ 2;
  final second = (p - 1) % 2 == 1;
  if (major >= _majorStarts.length) {
    return _majorStarts.last + (p - 11) * 50;
  }
  return _majorStarts[major] + (second ? 55 : 0);
}

/// 第 n 小节下课的分钟数（每小节 45 分钟）。
int endMinuteOfPeriod(int period) => minuteOfPeriod(period) + 45;

/// 分钟数格式化成 "08:00"。
String hhmm(int minute) {
  final h = (minute ~/ 60) % 24;
  final m = minute % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
}
