// Draws any screen to a PNG with the app's real fonts, without a phone. Run with: python tool/shots/run.py <file>.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/app/theme/skeleton.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/providers/sse_providers.dart';
import 'package:tourist_safety/utils/theme_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

const out = 'build/shots';

Future<void> loadFonts(WidgetTester t) => t
    .runAsync(() async {
      Future<void> f(String family, List<String> files) async {
        final l = FontLoader(family);
        for (final x in files) l.addFont(Future.value(ByteData.sublistView(File(x).readAsBytesSync())));
        await l.load();
      }

      await f('Inter', [
        for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) 'assets/fonts/Inter-$w.ttf',
      ]);
      final cfg = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map<String, dynamic>;
      final e = (cfg['packages'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['name'] == 'iconsax');
      final root = File('.dart_tool/package_config.json').absolute.uri.resolve('${e['rootUri']}/');
      await f('packages/iconsax/iconsax', [File.fromUri(root.resolve('fonts/iconsax.ttf')).path]);
      final flutter = (cfg['flutterRoot'] as String?) ?? Platform.environment['FLUTTER_ROOT'] ?? '';
      final sdk = flutter.startsWith('file:') ? Directory.fromUri(Uri.parse(flutter)).path : flutter;
      await f('MaterialIcons', ['$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
    })
    .then((_) {});

/// Pumps [home] at [size] (dp) and saves it as [name].png (2x).
Future<void> shot(
  WidgetTester t,
  String name,
  Widget home, {
  Size size = const Size(360, 780),
  Brightness b = Brightness.light,
  List overrides = const [],
  NetState? net,
  Future<void> Function()? then,
  double top = 28,
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues({...prefs});
  await t.runAsync(() => b == Brightness.dark ? ThemeManager().setDarkMode() : ThemeManager().setLightMode());
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  t.view.padding = FakeViewPadding(top: top * 2, bottom: 32);
  final key = GlobalKey();
  await t.pumpWidget(
    ProviderScope(
      overrides: [netStateProvider.overrideWith((ref) => Stream.value(net ?? NetState.initial)), ...overrides.cast()],
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(debugShowCheckedModeBanner: false, builder: appSkeletons, theme: buildTheme(b), home: home),
      ),
    ),
  );
  for (var i = 0; i < 12; i++) await t.pump(const Duration(milliseconds: 120));
  if (then != null) {
    await then();
    for (var i = 0; i < 8; i++) await t.pump(const Duration(milliseconds: 120));
  }
  final img = await t.runAsync(
    () => (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2),
  );
  final png = await t.runAsync(() => img!.toByteData(format: ui.ImageByteFormat.png));
  Directory(out).createSync(recursive: true);
  File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
}
