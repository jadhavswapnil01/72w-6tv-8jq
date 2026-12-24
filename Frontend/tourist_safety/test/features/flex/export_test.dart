import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/features/flex/export.dart';
import 'package:tourist_safety/features/flex/media.dart';
import 'package:tourist_safety/features/flex/photo_facts.dart';
import 'package:tourist_safety/features/flex/scene.dart';
import 'package:tourist_safety/features/flex/telling.dart';
import 'package:tourist_safety/features/flex/template.dart';

void main() {
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final folder = Directory.systemTemp.createTempSync('flex');
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => folder.path);
    m.setMockMethodCallHandler(Media.channel, (c) async {
      calls.add(c);
      return c.method == 'room' ? 1 << 33 : null;
    });
  });

  testWidgets('an exported file carries no place', (t) async {
    final photo = PhotoFacts.read(
      const {'id': 7, 'uri': 'content://media/7', 'width': 4000, 'height': 3000, 'name': 'IMG_20261013.jpg'},
      const {'time': '2026:10:13 06:20:00', 'camera': 'Some Phone', 'lat': 11.4009, 'lng': 76.7359},
    );
    expect(photo.placeBy, PlaceBy.measured);
    final telling = Telling(title: 'Hills', from: DateTime(2026, 10, 13), until: DateTime(2026, 10, 13), halts: const [], rides: const [], nights: 0);
    Scene scene({required bool film}) {
      final x = templateOf('clean');
      return x.build(Sheet(shape: SceneShape.story, telling: telling, look: x.looks.first, at: 0, film: film, photos: const [Placed('7')]));
    }

    final still = scene(film: false), moving = scene(film: true);
    var frames = 0;
    await t.runAsync(() async {
      final path = await FlexExport.picture(still, {'7': photo});
      expect(p.basename(path), matches(RegExp(r'^saarthi_story_\d{6}\.jpg$')));
      // A few frames are enough: what goes into the file is the same for all of them.
      await expectLater(FlexExport.film(moving, {'7': photo}, stop: () => ++frames > 2), throwsA(isA<Stopped>()));
    });

    // Whatever writes a file is given pixels and a size, and nothing that is known of the photo.
    final out = calls.where((c) => c.method == 'jpeg' || c.method.startsWith('film.')).toList();
    expect(out.map((c) => c.method), containsAll(['jpeg', 'film.start', 'film.frame', 'film.cancel']));
    for (final c in out) {
      final a = c.arguments;
      if (a == null || a is Uint8List) continue;
      expect((a as Map).keys, everyElement(isIn(const ['pixels', 'path', 'width', 'height', 'quality', 'fps', 'bitrate', 'music'])));
      expect(p.basename('${a['path']}'), matches(RegExp(r'^saarthi_[a-z]+_\d{6}\.(jpg|mp4)$')));
    }
  });
}
