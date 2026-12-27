import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  test('OPS-9 the bin of the system: the name tells the origin and the end', () {
    final file = binnedFileOf('Pictures/Trip/.trashed-1800913847-a-b.jpg');
    expect((file?.origin, file?.expires), ('Pictures/Trip/a-b.jpg', 1800913847));
    expect(binnedFileOf('.trashed-1800913847-a.jpg')?.origin, 'a.jpg');
  });

  test('OPS-9 the own bin: the path tells the origin and the end', () {
    final file = binnedFileOf(ownBinPath('Pictures/Trip/a.jpg', 1000));
    expect((file?.origin, file?.expires), ('Pictures/Trip/a.jpg', 1000 + 30 * 86400));
  });

  test('OPS-9 other files are not in a bin', () {
    for (final path in ['a.jpg', 'Pictures/.trashed-x-a.jpg', '.SimplyPhoto/bin/a.jpg', 'Pictures/.a.jpg.tmp']) {
      expect(binnedFileOf(path), isNull, reason: path);
    }
  });

  test('ALB-8 a begun day counts as one', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1000000 * 1000);
    expect(daysLeft(1000000 + binDays * 86400, now), 30);
    expect(daysLeft(1000000 + 86401, now), 2);
    expect(daysLeft(1000001, now), 1);
    expect(daysLeft(999999, now), 0);
  });
}
