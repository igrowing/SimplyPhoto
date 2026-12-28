import 'package:photo_core/src/library_options.dart';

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

/// The folders above [folders] that have no photos of their own, such as `Pictures`, by path. An album can be moved
/// into one of them (`FOL-16`).
List<PhotoFolder> foldersAbove(Iterable<PhotoFolder> folders) {
  final found = <PhotoFolder>[];
  void collect(FolderNode node) {
    if (node.own == 0 && node._children.isNotEmpty) found.add(node.folder);
    node.children.forEach(collect);
  }

  buildFolderTree(folders).forEach(collect);
  return found;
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
