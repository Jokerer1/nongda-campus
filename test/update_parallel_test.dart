import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/update_service.dart';

void main() {
  const int mib = 1024 * 1024;

  test('22MiB 规划为 11 片，每片 2MiB，首尾完整覆盖且无重叠', () {
    const size = 22 * mib;
    final ranges = UpdateService.planRanges(size);
    expect(ranges.length, 11);
    expect(ranges.first.$1, 0);
    expect(ranges.last.$2, size - 1);
    var next = 0;
    for (final r in ranges) {
      expect(r.$1, next);
      expect(r.$2, greaterThanOrEqualTo(r.$1));
      expect(r.$2 - r.$1 + 1, 2 * mib);
      next = r.$2 + 1;
    }
    expect(next, size);
  });

  test('小文件（< 6MiB）规划为单片', () {
    expect(UpdateService.planRanges(1024), [(0, 1023)]);
    expect(UpdateService.planRanges(5 * mib), [(0, 5 * mib - 1)]);
  });

  test('恰好 6MiB 进入分片路径，4 片覆盖完整', () {
    const size = 6 * mib;
    final ranges = UpdateService.planRanges(size);
    expect(ranges.length, 4);
    expect(ranges.first.$1, 0);
    expect(ranges.last.$2, size - 1);
    var next = 0;
    for (final r in ranges) {
      expect(r.$1, next);
      next = r.$2 + 1;
    }
    expect(next, size);
  });

  test('更大文件每片不超过 2MiB 且覆盖完整', () {
    const size = 30 * mib;
    final ranges = UpdateService.planRanges(size);
    expect(ranges.length, 15);
    expect(ranges.first.$1, 0);
    expect(ranges.last.$2, size - 1);
    for (final r in ranges) {
      expect(r.$2 - r.$1 + 1, lessThanOrEqualTo(2 * mib));
    }
  });

  test('非正大小返回空列表', () {
    expect(UpdateService.planRanges(0), isEmpty);
    expect(UpdateService.planRanges(-1), isEmpty);
  });
}
