import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/chat/ui/widgets/group_avatar.dart';
import 'package:tourist_safety/features/people/group_photos.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('group_avatars'));
  tearDown(() => dir.delete(recursive: true));

  Future<void> pump(WidgetTester t, GroupPhotos photos) async {
    await t.runAsync(() => photos.photo('goa'));
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(body: Center(child: GroupAvatar(id: 'goa', name: 'Goa trip', photos: photos))),
    ));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  ImageProvider? image(WidgetTester t) => t.widget<CircleAvatar>(find.byType(CircleAvatar)).backgroundImage;

  testWidgets('no photo: the group mark, named for screen readers', (t) async {
    await pump(t, GroupPhotos(fetch: (_) async => null, dir: () async => dir));
    expect(image(t), isNull);
    expect(find.bySemanticsLabel('Goa trip'), findsOneWidget);
  });

  testWidgets('a photo, and a new one shows as soon as the app hears of it', (t) async {
    var version = 1;
    final photos = GroupPhotos(
      fetch: (_) async => (bytes: Uint8List.fromList([version]), version: version),
      dir: () async => dir,
    );
    await pump(t, photos);
    expect(image(t), isA<FileImage>());
    expect((image(t)! as FileImage).file.path, endsWith('goa_1.jpg'));

    version = 2;
    await t.runAsync(() async {
      photos.seen('goa', 2); // the avatar reloads at once, as when the live event arrives
      await photos.photo('goa');
    });
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300)); // past the cross-fade
    expect((image(t)! as FileImage).file.path, endsWith('goa_2.jpg'));
  });
}
