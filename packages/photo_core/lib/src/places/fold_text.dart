/// Letters with accents and the like, by what they become in [foldText]. The last lines are Cyrillic and Arabic.
const _folded = {
  'a': 'àáâãäåāăąǎǟǡǻȁȃȧḁạảấầẩẫậắằẳẵặ',
  'ae': 'æ',
  'b': 'ḃḅḇɓ',
  'c': 'çćĉċčḉ',
  'd': 'ðďđḋḍḏḑḓɗ',
  'e': 'èéêëēĕėęěȅȇȩḕḗḙḛḝẹẻẽếềểễệə',
  'f': 'ḟ',
  'g': 'ĝğġģǧǵḡ',
  'h': 'ĥħȟḣḥḧḩḫẖ',
  'i': 'ìíîïĩīĭįıǐȉȋḭḯỉị',
  'j': 'ĵǰ',
  'k': 'ķĸƙǩḱḳḵ',
  'l': 'ĺļľłḷḹḻḽ',
  'm': 'ḿṁṃ',
  'n': 'ñńņňŋǹṅṇṉṋ',
  'o': 'òóôõöøōŏőơǒǫǭȍȏȫȭȯȱṍṏṑṓọỏốồổỗộớờởỡợ',
  'oe': 'œ',
  'p': 'ṕṗ',
  'r': 'ŕŗřȑȓṙṛṝṟ',
  's': 'śŝşšșṡṣṥṧṩ',
  'ss': 'ß',
  't': 'ţťŧțṫṭṯṱẗ',
  'th': 'þ',
  'u': 'ùúûüũūŭůűųưǔǖǘǚǜȕȗṳṵṷṹṻụủứừửữự',
  'v': 'ṽṿ',
  'w': 'ŵẁẃẅẇẉẘ',
  'x': 'ẋẍ',
  'y': 'ýÿŷƴȳẏẙỳỵỷỹ',
  'z': 'źżžẑẓẕ',
  '\u0435': '\u0451',
  '\u0456': '\u0457',
  '\u0627': '\u0622\u0623\u0625\u0671',
  '\u0647': '\u0629',
  '\u064a': '\u0649',
};

final _foldedOf = {
  for (final MapEntry(key: plain, value: letters) in _folded.entries)
    for (final letter in letters.runes) letter: plain,
};

/// Accents that are characters of their own, also those of Arabic and Hebrew.
final _marks = RegExp(r'\p{Mn}', unicode: true);
final _apostrophes = RegExp("['\u2018\u2019\u02bc\u02bb\u02b9\u0060\u00b4\u05f3]");
final _between = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

/// [text] in the form in which names of places are compared (`MAP-14`): lower case, without accents and apostrophes,
/// with one space in place of hyphens and other signs.
String foldText(String text) {
  final lower = text.toLowerCase();
  final folded = StringBuffer();
  for (final letter in lower.runes) {
    final plain = letter < 0x80 ? null : _foldedOf[letter];
    plain == null ? folded.writeCharCode(letter) : folded.write(plain);
  }
  return folded.toString().replaceAll(_marks, '').replaceAll(_apostrophes, '').replaceAll(_between, ' ').trim();
}
