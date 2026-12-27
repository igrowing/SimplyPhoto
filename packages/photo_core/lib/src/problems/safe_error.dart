/// Describes [error] for a report without anything private (`STA-6`).
///
/// Messages often quote what they are about: a file, a search word, a database query. So the message is taken only from
/// errors of Dart itself that tell about the code, not about data. For all others the type has to do, with [code].
String safeError(Object error, {String? code}) {
  final type = '${error.runtimeType}';
  if (code != null) return '$type: $code';
  return switch (error) {
    // Names only types, or numbers.
    TypeError() ||
    ConcurrentModificationError() ||
    StackOverflowError() ||
    OutOfMemoryError() => _withType(type, error),
    RangeError(:final num? invalidValue, :final start, :final end) => '$type: $invalidValue, not in $start..$end',
    _ => type,
  };
}

String _withType(String type, Object error) {
  final message = '$error';
  return message.startsWith(type) ? message : '$type: $message';
}
