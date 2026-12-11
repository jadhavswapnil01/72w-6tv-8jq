import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Emoji, pictographs and dingbats (the app uses icons instead), plus the joiners that build them.
final _emoji = RegExp('[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}]', unicode: true);

/// Developer logs may keep their markers: no one using the app sees them.
final _log = RegExp(r'\b(debugPrint|print|log|_log|developer\.log)\s*\(');

/// [line] without a trailing `//` comment (a `//` inside a string, like a URL, is kept).
String _code(String line) {
  var single = false, double = false;
  for (var i = 0; i < line.length - 1; i++) {
    final c = line[i];
    if (c == "'" && !double) single = !single;
    if (c == '"' && !single) double = !double;
    if (!single && !double && c == '/' && line[i + 1] == '/') return line.substring(0, i);
  }
  return line;
}

void main() {
  test('no emoji in what the app shows: words and icons only', () {
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.endsWith('.g.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final t = lines[i].trimLeft();
        if (t.startsWith('//') || t.startsWith('*') || _log.hasMatch(lines[i])) continue;
        if (_emoji.hasMatch(_code(lines[i]))) found.add('${f.path}:${i + 1}: ${t.length > 90 ? t.substring(0, 90) : t}');
      }
    }
    expect(found, isEmpty, reason: found.join('\n'));
  });
}
