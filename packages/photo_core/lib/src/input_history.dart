import 'dart:convert';

/// How many values a text field remembers (`HIS-1`).
const historyLength = 8;

/// The last values entered in a text field, the newest first (14.4). Immutable.
class InputHistory {
  /// Creates a history.
  const InputHistory([this.values = const []]);

  /// Reads what [encode] wrote. Throws a [FormatException] for anything else.
  factory InputHistory.decode(String text) {
    if (jsonDecode(text) case final List<Object?> list when list.every((item) => item is String)) {
      return InputHistory(list.cast<String>());
    }
    throw FormatException('Not a history', text);
  }

  /// The values.
  final List<String> values;

  /// The history after [value] was entered. An empty one is not kept, and none is there twice.
  InputHistory adding(String value) {
    final entered = value.trim();
    return entered.isEmpty ? this : InputHistory([entered, ...removing(entered).values].take(historyLength).toList());
  }

  /// The history without [value].
  InputHistory removing(String value) => InputHistory([
    for (final other in values)
      if (other != value) other,
  ]);

  /// Text form for the settings.
  String encode() => jsonEncode(values);
}
