import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/ui/flush_icon.dart';

/// Every Iconsax sign the app uses, painted with the real font: it must show, in the middle of its box. Two signs were
/// painted half their size too far right (the selected Trip tab, the filled tick) and one drew nothing.
void main() {
  final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map<String, dynamic>;
  final entry = (config['packages'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['name'] == 'iconsax');
  final root = File('.dart_tool/package_config.json').absolute.uri.resolve('${entry['rootUri']}/');
  final source = File.fromUri(root.resolve('lib/iconsax.dart')).readAsStringSync();
  final codes = {
    for (final m in RegExp(r'IconData (\w+) =\s*IconData\((0x[0-9a-fA-F]+)').allMatches(source))
      m.group(1)!: int.parse(m.group(2)!),
  };
  final uses = <String, Set<String>>{}; // icon name -> files
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    for (final m in RegExp(r'\bIconsax\.(\w+)').allMatches(f.readAsStringSync())) {
      (uses[m.group(1)!] ??= {}).add(f.path);
    }
  }

  testWidgets('every icon shows, in the middle of its box', (t) async {
    expect(codes.length, greaterThan(500));
    await t.runAsync(() async {
      final font = File.fromUri(root.resolve('fonts/iconsax.ttf')).readAsBytesSync();
      await (FontLoader('packages/iconsax/iconsax')..addFont(Future.value(ByteData.sublistView(font)))).load();
    });
    final key = GlobalKey();
    final wrong = <String>[];
    for (final name in uses.keys.toList()..sort()) {
      final code = codes[name];
      if (code == null) continue; // the analyzer reports unknown names
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 150,
                height: 50,
                child: Center(
                  child: FlushIcon(
                    // ignore: non_const_argument_for_const_parameter
                    IconData(code, fontFamily: 'iconsax', fontPackage: 'iconsax'),
                    size: 50,
                    color: const Color(0xFF000000),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = (await t.runAsync(box.toImage))!;
      final pixels = (await t.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
      var left = image.width, right = -1;
      for (var y = 0; y < image.height; y += 2) {
        for (var x = 0; x < image.width; x++) {
          if (pixels.getUint8((y * image.width + x) * 4 + 3) < 40) continue;
          if (x < left) left = x;
          if (x > right) right = x;
        }
      }
      if (right < 0) {
        wrong.add('$name draws nothing (${uses[name]!.join(', ')})');
      } else if (((left + right + 1) / 2 - image.width / 2).abs() > 5) {
        wrong.add('$name is off its middle');
      }
      image.dispose();
    }
    expect(wrong, isEmpty);
  });

  test('icons without a width of their own are drawn by FlushIcon', () {
    final marks = [for (final n in uses.keys) if (FlushIcon.isMark(codes[n] ?? 0x41)) n];
    final plain = RegExp('(?<!Flush)\\bIcon\\(\\s*(?:\\w+ \\? )?Iconsax\\.(?:${marks.join('|')})\\b');
    final wrong = [
      for (final path in {for (final n in marks) ...uses[n]!})
        if (plain.hasMatch(File(path).readAsStringSync())) path,
    ];
    expect(wrong, isEmpty);
  });
}
