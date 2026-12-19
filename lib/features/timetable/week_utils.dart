/// 课表周次解析。课表 UI、首页摘要、日历导出共用同一套口径。
library;

/// 判断「1-16(周)」「1-8,10-16(周)」「3-15单周」这类写法是否覆盖 [week]。
///
/// [weeks] 为空时视为每周都有（与历史 UI 行为一致）。
bool weekMatches(String weeks, int week) {
  if (weeks.trim().isEmpty) return true;
  final cleaned = weeks.replaceAll('(周)', '').replaceAll('（周）', '');
  for (final raw in cleaned.split(RegExp(r'[,，、]'))) {
    final part = raw.trim();
    if (part.isEmpty) continue;
    final isOdd = part.contains('单');
    final isEven = part.contains('双');
    final numbers = RegExp(r'\d+')
        .allMatches(part)
        .map((m) => int.parse(m.group(0)!))
        .toList();
    if (numbers.isEmpty) continue;
    final start = numbers.first;
    final end = numbers.length > 1 ? numbers[1] : start;
    if (week < start || week > end) continue;
    if (isOdd && week.isEven) continue;
    if (isEven && week.isOdd) continue;
    return true;
  }
  return false;
}
