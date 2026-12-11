import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/groups/ui/group_page_parts.dart';
import 'package:tourist_safety/features/people/group_photos.dart';
import 'package:tourist_safety/models/group_model.dart';

final _photos = GroupPhotos(fetch: (_) async => null, dir: () async => Directory.systemTemp);

Widget host(Widget child, {double width = 360}) => MaterialApp(
  theme: buildTheme(Brightness.dark),
  home: Scaffold(
    body: Center(child: SizedBox(width: width, child: child)),
  ),
);

GroupMemberModel member(String name, {String role = 'MEMBER', bool me = false, bool online = false}) =>
    GroupMemberModel(touristId: 'id-$name', name: name, role: role, joinedAt: 1764720000000, isMe: me, isOnline: online);

GroupHero hero({int members = 4, bool admin = false, bool hasPhoto = false, VoidCallback? onPhoto}) => GroupHero(
  groupId: 'g-1',
  name: 'Goa trip',
  memberCount: members,
  visibility: 'INVITE_ONLY',
  isAdmin: admin,
  hasPhoto: hasPhoto,
  photos: _photos,
  onPhoto: onPhoto ?? () {},
);

void main() {
  group('members', () {
    testWidgets('a long name ends in an ellipsis and the You and Admin marks stay in view', (t) async {
      const long = 'Venkatanarasimharajuvaripeta Subramanyam Krishnamurthy Iyer';
      await t.pumpWidget(host(GroupMemberRow(member: member(long, role: 'ADMIN', me: true), onMessage: null)));
      expect(t.takeException(), isNull);
      final name = t.widget<Text>(find.text(long));
      expect(name.maxLines, 1);
      expect(name.overflow, TextOverflow.ellipsis);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('Admin'), findsOneWidget);
      expect(t.getRect(find.text('Admin')).right, lessThanOrEqualTo(t.getRect(find.byType(GroupMemberRow)).right));
    });

    testWidgets('others can be messaged from their row; the user cannot message themselves', (t) async {
      final messaged = <String>[];
      await t.pumpWidget(
        host(
          Column(
            children: [
              GroupMemberRow(member: member('Ravi', online: true), onMessage: () => messaged.add('Ravi')),
              GroupMemberRow(member: member('Me', me: true), onMessage: null),
            ],
          ),
        ),
      );
      expect(find.text('Online'), findsOneWidget);
      expect(find.byTooltip('Message Ravi'), findsOneWidget);
      expect(find.byTooltip('Message Me'), findsNothing);
      await t.tap(find.byTooltip('Message Ravi'));
      expect(messaged, ['Ravi']);
    });
  });

  group('header', () {
    testWidgets('says how many are in the group and how people join it', (t) async {
      await t.pumpWidget(host(hero()));
      expect(find.text('Goa trip'), findsOneWidget);
      expect(find.text('4 members · Invite only'), findsOneWidget);
      await t.pumpWidget(host(hero(members: 1)));
      expect(find.text('1 member · Invite only'), findsOneWidget);
    });

    testWidgets('admins get photo options; members can only look at a photo there is', (t) async {
      var tapped = 0;
      await t.pumpWidget(host(hero(admin: true, onPhoto: () => tapped++)));
      await t.tap(find.byTooltip('Group photo options'));
      expect(tapped, 1);

      await t.pumpWidget(host(hero(hasPhoto: true, onPhoto: () => tapped++)));
      expect(find.byTooltip('Group photo options'), findsNothing);
      await t.tap(find.byTooltip('View group photo'));
      expect(tapped, 2);

      await t.pumpWidget(host(hero()));
      expect(find.byTooltip('View group photo'), findsNothing, reason: 'no photo, nothing to open');
    });
  });

  group('photo options', () {
    Future<GroupPhotoAction?> choose(WidgetTester t, {required bool hasPhoto, required String pick}) async {
      GroupPhotoAction? result;
      await t.pumpWidget(
        host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showGroupPhotoActions(context, hasPhoto: hasPhoto),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.text(pick));
      await t.pumpAndSettle();
      return result;
    }

    testWidgets('with a photo: look at it, replace it or remove it', (t) async {
      expect(await choose(t, hasPhoto: true, pick: 'Remove photo'), GroupPhotoAction.remove);
      expect(await choose(t, hasPhoto: true, pick: 'View photo'), GroupPhotoAction.view);
      expect(await choose(t, hasPhoto: true, pick: 'Choose a new photo'), GroupPhotoAction.change);
    });

    testWidgets('without one: only choosing a photo', (t) async {
      expect(await choose(t, hasPhoto: false, pick: 'Choose a photo'), GroupPhotoAction.change);
      expect(find.text('Remove photo'), findsNothing);
    });
  });

  group('group SOS', () {
    Future<bool?> answer(WidgetTester t, String button) async {
      bool? sent;
      await t.pumpWidget(
        host(
          Builder(
            builder: (context) => GroupSosRow(onPressed: () async => sent = await confirmGroupSos(context, 'Goa trip')),
          ),
        ),
      );
      await t.tap(find.text('Send group SOS'));
      await t.pumpAndSettle();
      expect(find.text('Send an SOS to Goa trip?'), findsOneWidget);
      await t.tap(find.text(button));
      await t.pumpAndSettle();
      return sent;
    }

    testWidgets('asks first, and sends only when confirmed', (t) async {
      expect(await answer(t, 'Send SOS'), isTrue);
      expect(await answer(t, 'Cancel'), isFalse);
    });
  });
}
