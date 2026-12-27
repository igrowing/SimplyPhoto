import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  test('OPS-3 a taken name gets a number before its extension', () async {
    final taken = {'a.jpg', 'a(1).jpg', 'b.tar.gz', 'c'};
    Future<String> free(String name) => freeName(name, (name) async => taken.contains(name));
    expect(await free('a.jpg'), 'a(2).jpg');
    expect(await free('b.tar.gz'), 'b.tar(1).gz');
    expect(await free('c'), 'c(1)');
    expect(await free('new.jpg'), 'new.jpg');
  });

  test('VIE-15 a new name keeps the extension', () {
    expect(renamedPhoto('IMG_1.JPG', ' Beach '), 'Beach.JPG');
    expect(renamedPhoto('IMG_1.JPG', 'v1.2'), 'v1.2.JPG');
    expect(renamedPhoto('IMG_1.JPG', 'IMG_1'), 'IMG_1.JPG');
    for (final text in ['', '  ', '.hidden', 'a/b', '../a', 'a:b', 'x' * 230]) {
      expect(
        () => renamedPhoto('IMG_1.JPG', text),
        throwsA(isA<FolderException>().having((e) => e.problem, 'problem', FolderProblem.name)),
        reason: text,
      );
    }
  });
}
