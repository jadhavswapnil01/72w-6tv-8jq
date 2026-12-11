import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/chat/ui/widgets/group_avatar.dart';
import 'package:tourist_safety/features/groups/ui/group_card.dart';
import 'package:tourist_safety/features/people/group_photos.dart';
import 'package:tourist_safety/models/group_model.dart';

final _photos = GroupPhotos(fetch: (_) async => null, dir: () async => Directory.systemTemp);

GroupModel group({String name = 'Goa trip', int members = 4, String role = 'MEMBER'}) => GroupModel(
  groupId: 'g-1',
  name: name,
  ownerId: 'o',
  ownerName: 'Owner',
  visibility: 'INVITE_ONLY',
  memberCount: members,
  settings: const {},
  createdAt: 1764720000000,
  myRole: role,
);

Widget host(Widget child, {Brightness brightness = Brightness.light}) => MaterialApp(
  theme: buildTheme(brightness),
  home: Scaffold(body: Center(child: SizedBox(width: 360, child: child))),
);

void main() {
  testWidgets('the group in words: its photo, name, size and how people join', (t) async {
    await t.pumpWidget(host(GroupCard(photos: _photos, group: group(members: 1), onTap: () {})));
    expect(find.byType(GroupAvatar), findsOneWidget, reason: 'the group photo, as in Messages');
    expect(find.text('Goa trip'), findsOneWidget);
    expect(find.text('1 member · Invite only'), findsOneWidget);
    expect(find.textContaining('INVITE_ONLY'), findsNothing);
    expect(find.textContaining('members', findRichText: true), findsNothing, reason: 'one member, not "1 members"');
    await t.pumpWidget(host(GroupCard(photos: _photos, group: group(), onTap: () {})));
    expect(find.text('4 members · Invite only'), findsOneWidget);
  });

  testWidgets('admins see that they are one; a member sees no mark', (t) async {
    await t.pumpWidget(host(GroupCard(photos: _photos, group: group(role: 'ADMIN'), onTap: () {})));
    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('ADMIN'), findsNothing);
    await t.pumpWidget(host(GroupCard(photos: _photos, group: group(), onTap: () {})));
    expect(find.text('Admin'), findsNothing);
  });

  testWidgets('a long name ends in an ellipsis and the Admin mark and the menu stay in view', (t) async {
    const long = 'Weekend in the old city with the whole extended family and friends from school';
    await t.pumpWidget(
      host(
        GroupCard(
          photos: _photos,
          group: group(name: long, role: 'ADMIN'),
          onTap: () {},
          menu: IconButton(tooltip: 'Group options', onPressed: () {}, icon: const Icon(Icons.more_horiz)),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    final name = t.widget<Text>(find.text(long));
    expect(name.maxLines, 1);
    expect(name.overflow, TextOverflow.ellipsis);
    final card = t.getRect(find.byType(GroupCard));
    expect(t.getRect(find.text('Admin')).right, lessThanOrEqualTo(card.right));
    expect(t.getRect(find.byTooltip('Group options')).right, lessThanOrEqualTo(card.right));
  });

  testWidgets('a tap opens the group', (t) async {
    var opened = 0;
    await t.pumpWidget(host(GroupCard(photos: _photos, group: group(), onTap: () => opened++)));
    await t.tap(find.text('Goa trip'));
    expect(opened, 1);
  });

  testWidgets('drawn from the theme, so a switch between light and dark repaints it', (t) async {
    Color fill() => t.widget<Material>(
      find.descendant(of: find.byType(GroupCard), matching: find.byType(Material)).first,
    ).color!;
    await t.pumpWidget(host(GroupCard(photos: _photos, group: group(), onTap: () {})));
    final light = fill();
    await t.pumpWidget(host(GroupCard(photos: _photos, group: group(), onTap: () {}), brightness: Brightness.dark));
    await t.pumpAndSettle();
    expect(fill(), isNot(light));
  });
}
