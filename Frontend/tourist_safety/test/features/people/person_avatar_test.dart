import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/people/person_avatar.dart';
import 'package:tourist_safety/features/people/person_photos.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('avatars'));
  tearDown(() => dir.delete(recursive: true));

  Future<void> pump(WidgetTester t, PersonPhotos photos, {bool online = false}) async {
    // Load first, with real file access; the avatar then gets the finished load.
    await t.runAsync(() => photos.photo('asha'));
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: Scaffold(body: Center(child: PersonAvatar(id: 'asha', name: 'Asha Kumar', online: online, photos: photos))),
    ));
    await t.runAsync(() => Future<void>.delayed(Duration.zero)); // the load's callbacks run there
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('with no photo, the initials', (t) async {
    await pump(t, PersonPhotos(fetch: (_) async => null, dir: () async => dir));
    expect(find.text('AK'), findsOneWidget);
    expect(find.bySemanticsLabel('Asha Kumar'), findsOneWidget);
  });

  testWidgets('with a photo, the photo', (t) async {
    await pump(t, PersonPhotos(fetch: (_) async => Uint8List.fromList([1, 2, 3]), dir: () async => dir));
    final avatar = t.widget<CircleAvatar>(find.byType(CircleAvatar));
    expect(avatar.backgroundImage, isA<FileImage>());
    expect(find.text('AK'), findsNothing);
  });

  testWidgets('online shows a dot, and says so', (t) async {
    await pump(t, PersonPhotos(fetch: (_) async => null, dir: () async => dir), online: true);
    expect(find.bySemanticsLabel('Asha Kumar, online'), findsOneWidget);
  });
}
