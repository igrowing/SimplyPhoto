import 'package:path/path.dart' as p;

/// How long a deleted photo can be restored (`OPS-18`).
const binDays = 30;

/// Folder on each storage volume for deleted photos, where the system has no recycle bin (`OPS-9`).
const ownBinFolder = '.SimplyPhoto/bin';

final _systemName = RegExp(r'^\.trashed-(\d{1,12})-(.+)$');
final _ownPath = RegExp('^${RegExp.escape(ownBinFolder)}/(\\d{1,12})/(.+)\$');

/// Where a deleted photo came from.
class BinnedFile {
  /// Creates it.
  const BinnedFile({required this.origin, required this.expires});

  /// Path before it was deleted, on the same storage volume.
  final String origin;

  /// When it is deleted for good, in seconds since 1970.
  final int expires;
}

/// What the [path] of a file on its volume tells about the recycle bin. `null` if it is not in one.
BinnedFile? binnedFileOf(String path) {
  if (_ownPath.firstMatch(path) case final match?) {
    final (deleted, origin) = (int.parse(match[1] ?? ''), match[2] ?? '');
    return BinnedFile(origin: origin, expires: deleted + binDays * Duration.secondsPerDay);
  }
  final match = _systemName.firstMatch(p.posix.basename(path));
  if (match == null) return null;
  final (folder, name) = (p.posix.dirname(path), match[2] ?? '');
  return BinnedFile(origin: folder == '.' ? name : '$folder/$name', expires: int.parse(match[1] ?? ''));
}

/// Path of the photo from [origin] in the app's own bin if it is deleted at the time [seconds].
String ownBinPath(String origin, int seconds) => '$ownBinFolder/$seconds/$origin';

/// Days until a photo that [expires] is deleted for good, a begun day counting as one (`ALB-8`).
int daysLeft(int expires, DateTime now) {
  final seconds = expires - now.millisecondsSinceEpoch ~/ 1000;
  return seconds <= 0 ? 0 : (seconds / Duration.secondsPerDay).ceil();
}
