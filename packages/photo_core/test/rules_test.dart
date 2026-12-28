import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  group('camera folders', () {
    for (final folder in ['DCIM/Camera', 'dcim/camera', 'DCIM/Camera/Burst1', 'DCIM/100ANDRO', 'DCIM/100MEDIA']) {
      test('CAM-2 $folder counts', () => expect(isCameraFolder(folder), isTrue));
    }
    for (final folder in [
      'DCIM',
      'DCIM/Screenshots',
      'DCIM/Camera2',
      'DCIM/100ANDRO/x',
      'Pictures/Camera',
      'DCIM/OpenCam',
    ]) {
      test('CAM-3 $folder does not count', () => expect(isCameraFolder(folder), isFalse));
    }
  });

  group('sort order', () {
    test('GAL-28 the current order is reversed, another starts ascending', () {
      final reversed = SortOrder.initial.choose(SortField.date);
      expect(reversed, const SortOrder(SortField.date, descending: false));
      expect(reversed.choose(SortField.date), SortOrder.initial);
      expect(SortOrder.initial.choose(SortField.size), const SortOrder(SortField.size, descending: false));
    });

    test('GAL-32 survives storing', () {
      for (final field in SortField.values) {
        for (final descending in [true, false]) {
          final order = SortOrder(field, descending: descending);
          expect(SortOrder.decode(order.encode()), order);
        }
      }
      for (final text in ['', 'date', 'date up', 'colour asc', 'date asc x']) {
        expect(() => SortOrder.decode(text), throwsFormatException, reason: text);
      }
    });
  });

  group('grid', () {
    test('GAL-4 cells keep their size when the width changes', () {
      expect(columnsFor(width: 411, cellWidth: 200), 2);
      expect(columnsFor(width: 860, cellWidth: 200), 4);
      expect(columnsFor(width: 5000, cellWidth: 20), 10);
      expect(columnsFor(width: 300, cellWidth: 900), 1);
    });

    test('GAL-3 a tiny pinch changes nothing, a clear one at least one column', () {
      expect(columnsAfterPinch(columns: 4, scale: 1.04), 4);
      expect(columnsAfterPinch(columns: 4, scale: 1.06), 3);
      expect(columnsAfterPinch(columns: 4, scale: 0.94), 5);
      expect(columnsAfterPinch(columns: 4, scale: 2), 2);
      expect(columnsAfterPinch(columns: 1, scale: 3), 1);
      expect(columnsAfterPinch(columns: 10, scale: 0.3), 10);
    });

    test('GAL-1 the gap lies between cells only', () {
      const grid = GridGeometry(width: 410, columns: 4, gap: 2);
      expect(grid.cell * 4 + 2 * 3, 410);
      expect(grid.heightOf(5), grid.cell * 2 + 2);
      expect(grid.heightOf(0), 0);
      expect(grid.indexAt(x: 409, y: 0, count: 9), 3);
      expect(grid.indexAt(x: 0, y: grid.topOf(5), count: 9), 4);
      expect(grid.indexAt(x: 400, y: 9999, count: 9), 8);
      expect(grid.indexAt(x: 0, y: -50, count: 0), 0);
    });
  });

  group('access', () {
    test('PRM-2 from Android 13 media access is needed too, on 11 and 12 all-files access is enough', () {
      expect(const AccessState(sdk: 33, allFiles: true).level, AccessLevel.none);
      expect(const AccessState(sdk: 33, images: true, videos: true).level, AccessLevel.full);
      expect(const AccessState(sdk: 31, allFiles: true).level, AccessLevel.full);
      expect(const AccessState(sdk: 29, storage: true).level, AccessLevel.full);
      expect(const AccessState(sdk: 29).level, AccessLevel.none);
    });

    test('PRM-5 selected photos are a valid answer', () {
      expect(const AccessState(sdk: 34, selectedOnly: true).level, AccessLevel.partial);
      expect(const AccessState(sdk: 34, images: true, selectedOnly: true).level, AccessLevel.partial);
    });

    test('2.1 what is asked for at the first start', () {
      expect(const AccessState(sdk: 29).missing, [AccessRequest.media]);
      expect(const AccessState(sdk: 30).missing, [AccessRequest.allFiles]);
      expect(const AccessState(sdk: 36).missing, [AccessRequest.media, AccessRequest.allFiles]);
      expect(const AccessState(sdk: 36, images: true, videos: true, allFiles: true).missing, isEmpty);
    });

    test('files can be changed with all-files access, before Android 11 with storage access', () {
      expect(const AccessState(sdk: 36, images: true, videos: true).canChangeFiles, isFalse);
      expect(const AccessState(sdk: 29, storage: true).canChangeFiles, isTrue);
    });
  });

  test('DET-7 file sizes and lengths', () {
    expect([0, 1023, 1024, 1536, 1048575, 5 * 1024 * 1024, 3 * 1024 * 1024 * 1024].map(formatFileSize), [
      '0 B', '1023 B', '1 KB', '1.5 KB', '1 MB', '5 MB', '3 GB', //
    ]);
    expect(formatDuration(const Duration(seconds: 65)), '1:05');
    expect(formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    expect(formatDay(DateTime.utc(2024, 5, 7)), '2024-05-07');
  });
}
