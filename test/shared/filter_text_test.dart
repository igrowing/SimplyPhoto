import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations_en.dart';
import 'package:simplyphoto/shared/filter_text.dart';

void main() {
  test('FIL-11 a folder is named by its path, and the top folder has a name too', () {
    final texts = AppLocalizationsEn();
    expect(describeFilter(const PhotoFilter(place: '/Pictures/Pets/'), texts), 'Pictures/Pets');
    expect(describeFilter(const PhotoFilter(place: '/'), texts), 'Storage');
    expect(describeFilter(const PhotoFilter(), texts), '');
  });

  test('FIL-11 photos in which nothing was recognized are named', () {
    expect(
      describeFilter(const PhotoFilter(words: 'cat', isWithoutLabels: true), AppLocalizationsEn()),
      'cat, nothing detected',
    );
  });
}
