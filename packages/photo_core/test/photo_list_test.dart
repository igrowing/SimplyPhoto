import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  test('VIE-16 a photo that was moved away can stay in the list of the viewer', () {
    PhotoEntry entry(int id) => PhotoEntry(id: PhotoId(id), kind: PhotoKind.video, modified: id, duration: null);
    var list = PhotoList.empty().withEntry(entry(5), at: 3);
    list = list.withEntry(entry(4), at: 0).withEntry(entry(9), at: 1);
    expect(list.ids, [4, 9, 5]);
    expect(list.modified, [4, 9, 5]);
    expect(list[1].kind, PhotoKind.video);
  });
}
