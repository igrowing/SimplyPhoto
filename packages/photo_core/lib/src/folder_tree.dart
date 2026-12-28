import 'package:photo_core/src/albums.dart';
import 'package:photo_core/src/folder_rules.dart';
import 'package:photo_core/src/library_options.dart';
import 'package:photo_core/src/messengers.dart';

/// A folder in the tree of a folder picker (`FOL-2`).
class FolderNode {
  FolderNode._(this.volume, this.path);

  /// Name of the storage volume.
  final String volume;

  /// Path on the volume. Empty for the volume itself.
  final String path;

  /// Number of photos directly in it.
  int get own => _own;
  int _own = 0;

  /// Number of photos in it and in all folders below.
  int get total => _total;
  int _total = 0;

  /// The folders in it, by name.
  List<FolderNode> get children =>
      _children.values.toList()..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
  final _children = <String, FolderNode>{};

  /// Last part of the path, empty for the volume itself.
  String get name => path.substring(path.lastIndexOf('/') + 1);

  /// The folder itself with its own photos.
  PhotoFolder get folder => PhotoFolder(volume: volume, path: path, count: own);
}

/// The volumes with all [folders] below them, the internal storage first.
List<FolderNode> buildFolderTree(Iterable<PhotoFolder> folders) {
  final volumes = <String, FolderNode>{};
  for (final folder in folders) {
    var node = volumes.putIfAbsent(folder.volume.toLowerCase(), () => FolderNode._(folder.volume, ''));
    node._total += folder.count;
    var path = '';
    for (final name in folder.path.split('/')) {
      if (name.isEmpty) continue;
      path = path.isEmpty ? name : '$path/$name';
      final whole = path;
      node = node._children.putIfAbsent(name.toLowerCase(), () => FolderNode._(folder.volume, whole));
      node._total += folder.count;
    }
    node._own += folder.count;
  }
  return volumes.values.toList()..sort((a, b) {
    final (first, second) = (a.volume == 'primary', b.volume == 'primary');
    return first == second ? a.volume.compareTo(b.volume) : (first ? -1 : 1);
  });
}

/// Folders for photos and videos that every phone has.
const _mediaFolders = ['DCIM', 'Movies', 'Pictures'];

/// The folders without photos of their own that photos and albums can be copied or moved into, by name (`FOL-16`):
/// those above the [folders] with photos, and the phone's own ones for photos and videos.
///
/// Never the root of a storage, and none that [options] or [choices] hide, as its photos would not be seen (`FOL-8`).
List<PhotoFolder> emptyDestinations(
  Iterable<PhotoFolder> folders, {
  required LibraryOptions options,
  required AlbumChoices choices,
}) {
  final found = <String, PhotoFolder>{};
  void collect(FolderNode node) {
    if (node.own == 0) found[node.folder.key] = node.folder;
    node.children.forEach(collect);
  }

  final withPhotos = {for (final folder in folders) folder.key};
  for (final path in _mediaFolders) {
    final folder = PhotoFolder(volume: 'primary', path: path, count: 0);
    if (!withPhotos.contains(folder.key)) found[folder.key] = folder;
  }
  buildFolderTree(folders.where((folder) => messengerOf(folder.path) == null)).forEach(collect);
  bool isOffered(PhotoFolder folder) =>
      folder.path.isNotEmpty &&
      !options.isHidden(folder) &&
      !choices.hiddenFromAll.any((hidden) => isFolderIn(folder, hidden)) &&
      !options.isInCameraTab(folder);
  return found.values.where(isOffered).toList()..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
}

/// The nodes from a volume down to the folder at [path], as far as they exist.
List<FolderNode> wayTo(List<FolderNode> volumes, {required String volume, required String path}) {
  FolderNode? find(Iterable<FolderNode> nodes, bool Function(FolderNode node) test) => nodes.where(test).firstOrNull;
  final root = find(volumes, (node) => node.volume.toLowerCase() == volume.toLowerCase());
  if (root == null) return const [];
  final way = [root];
  for (final name in path.toLowerCase().split('/')) {
    final next = way.last._children[name];
    if (next == null) break;
    way.add(next);
  }
  return way;
}
