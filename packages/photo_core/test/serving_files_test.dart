import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  for (final path in [
    'DCIM/.thumbnails/1234.jpg',
    'Pictures/.thumbnails/deep/1.jpg',
    'Pictures/.trashed-1767225600-a.jpg',
    'DCIM/Camera/.pending-1767225600-a.jpg',
    'Pictures/Thumbnails/a.jpg',
    'Music/thumbs/cover.jpg',
    'Android/data/com.example/files/a.jpg',
    'Android/obb/com.example/a.png',
    'LOST.DIR/1.jpg',
  ]) {
    test('LIB-22 leaves out $path', () => expect(isServingFile(path), isTrue));
  }

  for (final path in [
    'DCIM/Camera/a.jpg',
    'a.jpg',
    'Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Images/a.jpg',
    'Pictures/My thumbnails 2024/a.jpg',
    'Pictures/thumbnails.jpg',
    'Pictures/Android/data/a.jpg',
  ]) {
    test('LIB-22 keeps $path', () => expect(isServingFile(path), isFalse));
  }

  test('LIB-22 refuses paths that are not relative to the storage root', () {
    expect(() => isServingFile('/DCIM/a.jpg'), throwsArgumentError);
    expect(() => isServingFile(''), throwsArgumentError);
  });
}
