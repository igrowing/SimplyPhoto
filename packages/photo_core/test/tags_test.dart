import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  final tree = TagTree(const ['Places/Italy/Rome', 'Places/France', 'People', 'Places/italy/Milan', 'Places 2']);

  test('TAG-6 the list is a tree, each parent before its children', () {
    expect(tree.paths, [
      'People',
      'Places',
      'Places/France',
      'Places/Italy',
      'Places/Italy/Milan',
      'Places/Italy/Rome',
      'Places 2',
    ]);
    expect(tree.below('places/italy'), ['Places/Italy/Milan', 'Places/Italy/Rome']);
    expect(TagTree.nameOf('Places/Italy/Rome'), 'Rome');
    expect(TagTree.parentOf('Places'), isNull);
  });

  test('TAG-8 the text form is read back, with blanks or tabs and comments', () {
    expect(TagTree.decode(tree.encode()).paths, tree.paths);
    expect(TagTree.decode('\uFEFF# list\r\nPlaces\r\n    Italy\r\n        Rome\r\n    France\r\n\r\nPeople').paths, [
      'People',
      'Places',
      'Places/France',
      'Places/Italy',
      'Places/Italy/Rome',
    ]);
  });

  test('TAG-5 unknown tags of photos come below a group, the favourite does not', () {
    final found = tree.withTagsOfPhotos(const ['rome', 'Sea', 'favorite', 'a/b'], group: 'unsorted');
    expect(found.paths.toSet().difference(tree.paths.toSet()), {'unsorted', 'unsorted/Sea'});
    expect(tree.withTagsOfPhotos(const ['Rome'], group: 'unsorted'), same(tree));
  });

  test('12.4 new tags: levels, several at once, from the top', () {
    expect(TagTree.parseNew('Italy/Rome, Spain, /Themes/Sea', parent: 'Places'), [
      'Places/Italy/Rome',
      'Places/Spain',
      'Themes/Sea',
    ]);
    expect(TagTree.parseNew('Rome'), ['Rome']);
    for (final bad in ['', ' , ', 'a//b', 'a:b', r'a\b', '#x']) {
      expect(TagTree.parseNew(bad), isNull, reason: bad);
    }
  });

  test('12.4 delete with or without children, move, copy', () {
    expect(tree.removing('Places', withChildren: true).paths, ['People', 'Places 2']);
    expect(tree.removing('Places/Italy', withChildren: false).paths, [
      'People',
      'Places',
      'Places/France',
      'Places/Milan',
      'Places/Rome',
      'Places 2',
    ]);
    expect(tree.moving('Places/Italy', 'Lands/Italia').below('Lands'), [
      'Lands/Italia',
      'Lands/Italia/Milan',
      'Lands/Italia/Rome',
    ]);
    final copied = tree.copying('Places/Italy', parent: 'People');
    expect(copied.below('People'), ['People/Italy', 'People/Italy/Milan', 'People/Italy/Rome']);
    expect(copied.below('Places'), tree.below('Places'));
  });

  test('TAG-1 separators are no part of a tag', () {
    expect(parseTags('Rome, summer ; Rome'), ['Rome', 'summer']);
    expect(parseTags('a|b'), isNull);
    expect(parseTags(''), isEmpty);
    expect(hashtagsOf('At #Rome, near#no and #été_2024'), ['Rome', 'été_2024']);
  });
}
