import 'package:photo_core/src/library_options.dart';

/// How visible the photos in a folder are (`FOL-6`).
enum FolderMark {
  /// They are shown.
  visible,

  /// The folder itself hides them: the user hid it, or it has a `.nomedia`.
  hides,

  /// A folder above hides them.
  hidden,
}

/// A folder of the device as a destination (`FOL-8`).
class DeviceFolder {
  /// Creates it.
  const DeviceFolder(this.folder, this.mark);

  /// The folder with the number of its photos.
  final PhotoFolder folder;

  /// Whether photos in it are shown.
  final FolderMark mark;
}

/// The marks of the folders of one storage volume. [paths] tells for each path whether it has a `.nomedia`, and
/// [isHidden] whether the user hid the folder in the app.
Map<String, FolderMark> markFolders(Map<String, bool> paths, bool Function(String path) isHidden) {
  final marks = <String, FolderMark>{};
  final hiding = {
    for (final MapEntry(key: path, value: hasNoMedia) in paths.entries)
      if (hasNoMedia) path,
  };
  bool isBelow(String path) {
    if (path.isEmpty) return false;
    if (hiding.contains('')) return true;
    for (var end = path.lastIndexOf('/'); end > 0; end = path.lastIndexOf('/', end - 1)) {
      if (hiding.contains(path.substring(0, end))) return true;
    }
    return false;
  }

  for (final path in paths.keys) {
    marks[path] = hiding.contains(path) || isHidden(path)
        ? FolderMark.hides
        : (isBelow(path) ? FolderMark.hidden : FolderMark.visible);
  }
  return marks;
}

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
