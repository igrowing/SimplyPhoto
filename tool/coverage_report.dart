// Turns the lcov.info files of both packages into an HTML report with folders, files, classes and methods.
// Used by the CI, and after `flutter test --coverage` and `dart test --coverage-path=coverage/lcov.info`:
//
//   dart tool/coverage_report.dart
//
// Writes coverage/html/index.html, with the folders on the left and the chosen file on the right, and prints a
// summary in Markdown.
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;

const _out = 'coverage/html';
const _core = 'packages/photo_core';

/// Per file, how often each executable line ran.
typedef LineHits = Map<String, Map<int, int>>;

/// Lines that ran, and lines that could.
typedef Count = ({int hit, int lines});

/// A method, constructor or function, from its first to its last line. [type] is empty outside of a class.
typedef Member = ({String type, String name, int first, int last});

/// Adds the content of an lcov file to [hits]. A line that several test runs saw is counted once.
///
/// Paths become relative to [root], with `/`. A relative path belongs to the package at [package], unless it already
/// begins with `packages/`.
void addLcov(LineHits hits, String lcov, {required String root, String package = ''}) {
  Map<int, int>? lines;
  for (final line in const LineSplitter().convert(lcov)) {
    if (line.startsWith('SF:')) {
      var path = line.substring(3).replaceAll(r'\', '/');
      final prefix = '${root.replaceAll(r'\', '/')}/';
      if (path.startsWith(prefix)) {
        path = path.substring(prefix.length);
      } else if (package.isNotEmpty && !path.startsWith('packages/')) {
        path = '$package/$path';
      }
      lines = hits.putIfAbsent(path, () => {});
    } else if (line.startsWith('DA:')) {
      final parts = line.substring(3).split(',');
      final (number, count) = (int.parse(parts[0]), int.parse(parts[1]));
      lines?.update(number, (before) => before + count, ifAbsent: () => count);
    }
  }
}

/// The members of the Dart file [source], in their order.
List<Member> membersOf(String source) {
  final parsed = parseString(content: source, throwIfDiagnostics: false);
  final visitor = _Members((offset) => parsed.lineInfo.getLocation(offset).lineNumber);
  parsed.unit.accept(visitor);
  return visitor.found;
}

class _Members extends RecursiveAstVisitor<void> {
  _Members(this.lineOf);

  final int Function(int offset) lineOf;
  final found = <Member>[];

  void _add(Declaration node, String name) {
    final type = switch (node.thisOrAncestorMatching((n) => n is CompilationUnitMember && n is! FunctionDeclaration)) {
      ClassDeclaration(:final namePart) => namePart.typeName.lexeme,
      EnumDeclaration(:final namePart) => namePart.typeName.lexeme,
      ExtensionTypeDeclaration(:final namePart) => namePart.typeName.lexeme,
      MixinDeclaration(name: final token) => token.lexeme,
      ExtensionDeclaration(name: final token) => token?.lexeme ?? 'extension',
      _ => '',
    };
    final first = lineOf(node.firstTokenAfterCommentAndMetadata.offset);
    found.add((type: type, name: name, first: first, last: lineOf(node.end)));
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final kind = node.isGetter
        ? 'get '
        : node.isSetter
        ? 'set '
        : node.isOperator
        ? 'operator '
        : '';
    _add(node, '$kind${node.name.lexeme}');
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final name = node.name?.lexeme;
    _add(node, name == null ? 'constructor' : 'constructor $name');
  }

  // Functions inside of a function belong to it.
  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final kind = node.isGetter
        ? 'get '
        : node.isSetter
        ? 'set '
        : '';
    _add(node, '$kind${node.name.lexeme}');
  }
}

/// The count of the lines of [hits] from [first] to [last].
Count countOf(Map<int, int> hits, {int first = 0, int last = 1 << 30}) {
  var (hit, lines) = (0, 0);
  for (final MapEntry(key: line, value: count) in hits.entries) {
    if (line < first || line > last) continue;
    lines++;
    if (count > 0) hit++;
  }
  return (hit: hit, lines: lines);
}

Count _sum(Iterable<Count> counts) =>
    counts.fold((hit: 0, lines: 0), (a, b) => (hit: a.hit + b.hit, lines: a.lines + b.lines));

String _percent(Count count) => count.lines == 0 ? '–' : '${(100 * count.hit / count.lines).toStringAsFixed(1)} %';

const _escape = HtmlEscape(HtmlEscapeMode.element);

const _style = '''
<style>
:root { color-scheme: light dark; }
body { font: 14px system-ui, sans-serif; margin: 2em; }
table { border-collapse: collapse; margin-bottom: 1.5em; }
th, td { padding: 2px 10px; text-align: end; border-bottom: 1px solid #8884; }
th:first-child, td:first-child { text-align: start; }
summary { cursor: pointer; padding: 3px 0; }
details > div { margin-inline-start: 1.5em; }
.row { display: flex; gap: 1em; padding: 2px 0; }
.row > span:first-child { min-width: 18em; }
body.frames { display: flex; margin: 0; height: 100vh; }
nav { box-sizing: border-box; width: 34em; min-width: 12em; overflow: auto; resize: horizontal; padding: 1em;
  white-space: nowrap; }
iframe { flex: 1; border: 0; border-inline-start: 1px solid #8884; }
a.shown { font-weight: bold; }
.low { color: #d33; } .mid { color: #b80; } .high { color: #2a2; }
pre { font: 12px monospace; margin: 0; }
pre span { display: block; white-space: pre; }
pre .run { background: #2a22; } pre .missed { background: #d333; }
</style>''';

String _html(String title, String body, {String attributes = ''}) =>
    '<!doctype html>\n<html lang="en"><head><meta charset="utf-8"><title>${_escape.convert(title)}</title>$_style'
    '</head><body$attributes>\n$body</body></html>\n';

String _page(String title, String body) => _html(title, '<h1>${_escape.convert(title)}</h1>\n$body');

// Marks the file that is shown. Without it, only the mark is missing.
const _mark = '''
<script>
document.querySelector('nav').addEventListener('click', (event) => {
  const link = event.target.closest('a');
  if (!link) return;
  document.querySelector('a.shown')?.classList.remove('shown');
  link.classList.add('shown');
});
</script>''';

/// The start page: [tree] stays on the left, and its links open on the right, where the totals are shown first.
String indexPage(String title, String tree) => _html(
  title,
  '<nav>\n<p><a href="summary.html" target="file">Totals</a></p>\n$tree</nav>\n'
  '<iframe name="file" title="Chosen file" src="summary.html"></iframe>\n$_mark',
  attributes: ' class="frames"',
);

String _rate(Count count) {
  final share = count.lines == 0 ? 1.0 : count.hit / count.lines;
  final level = share < 0.5
      ? 'low'
      : share < 0.8
      ? 'mid'
      : 'high';
  return '<span class="$level">${_percent(count)}</span> <small>${count.hit} of ${count.lines}</small>';
}

/// The page of one file: its classes and methods, and its source with the lines that ran and those that did not.
String filePage(String path, String source, Map<int, int> hits) {
  final body = StringBuffer()..writeln('<p>Lines covered: ${_rate(countOf(hits))}</p>');
  final types = <String, List<Member>>{};
  for (final member in membersOf(source)) {
    types.putIfAbsent(member.type, () => []).add(member);
  }
  body.writeln('<table><tr><th>Class and method</th><th>Lines covered</th></tr>');
  for (final MapEntry(key: type, value: members) in types.entries) {
    final counted = [
      for (final member in members)
        if (countOf(hits, first: member.first, last: member.last) case final count when count.lines > 0)
          (member, count),
    ];
    if (counted.isEmpty) continue;
    final name = type.isEmpty ? 'Outside of classes' : type;
    final total = _sum([for (final (_, count) in counted) count]);
    body.writeln('<tr><td><b>${_escape.convert(name)}</b></td><td><b>${_rate(total)}</b></td></tr>');
    for (final (member, count) in counted) {
      body.writeln(
        '<tr><td>&emsp;<a href="#L${member.first}">${_escape.convert(member.name)}</a></td><td>${_rate(count)}</td></tr>',
      );
    }
  }
  body.writeln('</table>\n<pre>');
  for (final (i, text) in const LineSplitter().convert(source).indexed) {
    final kind = switch (hits[i + 1]) {
      null => '',
      0 => ' class="missed"',
      _ => ' class="run"',
    };
    body.write('<span id="L${i + 1}"$kind>${'${i + 1}'.padLeft(5)}  ${_escape.convert(text)}</span>');
  }
  body.writeln('</pre>');
  return _page(path, body.toString());
}

/// The folders from [prefix] on, as a tree that opens and closes.
String _tree(Map<String, Count?> files, String prefix) {
  final folders = <String, Map<String, Count?>>{};
  final here = <String, Count?>{};
  for (final MapEntry(key: path, value: count) in files.entries) {
    final rest = path.substring(prefix.length);
    final slash = rest.indexOf('/');
    if (slash < 0) {
      here[path] = count;
    } else {
      folders.putIfAbsent(rest.substring(0, slash), () => {})[path] = count;
    }
  }
  final body = StringBuffer();
  for (final name in folders.keys.toList()..sort()) {
    final inside = folders[name] ?? const {};
    body
      ..writeln(
        '<details${prefix.isEmpty ? ' open' : ''}><summary><b>$name/</b> ${_rate(_sum(inside.values.nonNulls))}',
      )
      ..writeln('</summary><div>${_tree(inside, '$prefix$name/')}</div></details>');
  }
  for (final path in here.keys.toList()..sort()) {
    final name = path.substring(prefix.length);
    final count = here[path];
    body.writeln(
      count == null
          ? '<div class="row"><span>$name</span><span>not loaded by any test, or nothing to run</span></div>'
          : '<div class="row"><span><a href="files/$path.html" target="file">$name</a></span>'
                '<span>${_rate(count)}</span></div>',
    );
  }
  return body.toString();
}

/// The covered lines of the two packages and of both together, as rows of a table.
List<(String, Count)> _parts(Map<String, Count?> files) {
  Count part({required bool isCore}) => _sum([
    for (final MapEntry(key: path, value: count) in files.entries)
      if (path.startsWith('$_core/') == isCore) ?count,
  ]);
  return [('photo_core', part(isCore: true)), ('app', part(isCore: false)), ('Total', _sum(files.values.nonNulls))];
}

bool _isSource(String path) => path.endsWith('.dart') && !path.startsWith('lib/l10n/app_localizations');

void main() {
  final root = Directory.current.path;
  final hits = <String, Map<int, int>>{};
  for (final package in ['', _core]) {
    final file = File(p.join(package, 'coverage', 'lcov.info'));
    addLcov(hits, file.readAsStringSync(), root: root, package: package);
  }
  final sources = [
    for (final folder in ['lib', '$_core/lib'])
      for (final file in Directory(folder).listSync(recursive: true).whereType<File>())
        if (_isSource(file.path.replaceAll(r'\', '/'))) file.path.replaceAll(r'\', '/'),
  ];

  final out = Directory(_out);
  if (out.existsSync()) out.deleteSync(recursive: true);
  final files = <String, Count?>{};
  for (final path in sources) {
    final lines = hits[path];
    if (lines == null || lines.isEmpty) {
      files[path] = null;
      continue;
    }
    files[path] = countOf(lines);
    File(p.join(_out, 'files', '$path.html'))
      ..createSync(recursive: true)
      ..writeAsStringSync(filePage(path, File(path).readAsStringSync(), lines));
  }

  final parts = _parts(files);
  final table = [for (final (name, count) in parts) '<tr><td>$name</td><td>${_rate(count)}</td></tr>'].join('\n');
  const title = 'SimplyPhoto code coverage';
  File(p.join(_out, 'index.html'))
    ..createSync(recursive: true)
    ..writeAsStringSync(indexPage(title, _tree(files, '')));
  File(p.join(_out, 'summary.html'))
      .writeAsStringSync(_page(title, '<table><tr><th>Part</th><th>Lines covered</th></tr>\n$table\n</table>'));

  stdout
    ..writeln('### Code coverage')
    ..writeln('| Part | Lines covered | Count |')
    ..writeln('| --- | ---: | ---: |');
  for (final (name, count) in parts) {
    stdout.writeln('| $name | ${_percent(count)} | ${count.hit} of ${count.lines} |');
  }
  stdout.writeln('\nThe report by file, class and method is in the artifact `coverage`: open `index.html` in it.');
}
