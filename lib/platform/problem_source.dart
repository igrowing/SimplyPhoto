import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// What a report says about the app and the phone.
typedef PhoneInfo = ({String app, String system, String phone});

/// How the app ended before. [trace] is what the system wrote about it.
typedef AppExit = ({DateTime time, bool isNative, String? description, Uint8List? trace});

/// The reports in the app's own folder, and what the system knows about earlier ends of the app (STA-6).
abstract interface class ProblemSource {
  /// Versions and model.
  Future<PhoneInfo> phone();

  /// The ends after [time] that the app could not notice itself.
  Future<List<AppExit>> exitsAfter(DateTime time);

  /// All files with their names. Throws a [FileSystemException], like the other two.
  Future<Map<String, String>> readFiles();

  /// Stores a file in one step.
  Future<void> writeFile(String name, String text);

  /// Removes a file.
  Future<void> deleteFile(String name);
}

/// [ProblemSource] of Android.
class AndroidProblemSource implements ProblemSource {
  /// Creates it.
  AndroidProblemSource();

  static const _channel = MethodChannel('simplyphoto/problems');

  late final Future<(PhoneInfo, String)> _phone = _readPhone();

  Future<(PhoneInfo, String)> _readPhone() async {
    final answer = await _channel.invokeMapMethod<String, Object>('phone');
    if (answer case {
      'app': final String app,
      'system': final String system,
      'phone': final String phone,
      'folder': final String folder,
    }) {
      return ((app: app, system: system, phone: phone), folder);
    }
    throw const FormatException('Unexpected answer about the phone');
  }

  @override
  Future<PhoneInfo> phone() async => (await _phone).$1;

  @override
  Future<List<AppExit>> exitsAfter(DateTime time) async => [
    for (final exit
        in await _channel.invokeListMethod<Map<Object?, Object?>>('exits', time.millisecondsSinceEpoch) ??
            const <Map<Object?, Object?>>[])
      if (exit case {'time': final int time, 'kind': final String kind})
        (
          time: DateTime.fromMillisecondsSinceEpoch(time),
          isNative: kind == 'native',
          description: exit['description'] as String?,
          trace: exit['trace'] as Uint8List?,
        ),
  ];

  Future<File> _file(String name) async => File(p.join((await _phone).$2, name));

  @override
  Future<Map<String, String>> readFiles() async {
    final folder = Directory((await _phone).$2);
    if (!await folder.exists()) return const {};
    return {
      await for (final file in folder.list())
        if (file is File && p.extension(file.path) == '.json') p.basename(file.path): await file.readAsString(),
    };
  }

  @override
  Future<void> writeFile(String name, String text) async {
    final file = await _file(name);
    await file.parent.create(recursive: true);
    final copy = File('${file.path}.tmp');
    await copy.writeAsString(text, flush: true);
    await copy.rename(file.path);
  }

  @override
  Future<void> deleteFile(String name) async => (await _file(name)).delete();
}
