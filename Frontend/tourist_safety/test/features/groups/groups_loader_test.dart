import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/groups/groups_loader.dart';
import 'package:tourist_safety/models/group_model.dart';

GroupModel group(String id, {int? expiresAt, int? photoVersion}) => GroupModel(
    groupId: id, name: id, ownerId: 'o', ownerName: 'O', visibility: 'INVITE_ONLY', memberCount: 2,
    settings: const {}, createdAt: 1, expiresAt: expiresAt, myRole: 'MEMBER', photoVersion: photoVersion);

void main() {
  test("the phone's copy shows at once, then the server's answer, which is saved", () async {
    final saved = <String>[];
    final steps = await loadGroups(
      cached: () async => [group('a')],
      fetch: () async => [group('a'), group('b')],
      save: (g) async => saved.add(g.groupId),
    ).toList();
    expect(steps.map((s) => (s.groups.map((g) => g.groupId).join(','), s.fromPhone, s.unreachable)).toList(), [
      ('a', true, false),
      ('a,b', false, false),
    ]);
    expect(saved, ['a', 'b']);
  });

  test("the server's answer says which photo each group has now; the phone's copy does not", () async {
    final seen = <(String, int?)>[];
    await loadGroups(
      cached: () async => [group('a', photoVersion: 1)],
      fetch: () async => [group('a', photoVersion: 7), group('b')],
      save: (_) async {},
      photoSeen: (id, v) => seen.add((id, v)),
    ).toList();
    expect(seen, [('a', 7), ('b', null)]);
  });

  test('a group from the server carries its photo version', () {
    expect(GroupModel.fromJson({'group_id': 'a', 'photo_version': 5}).photoVersion, 5);
    expect(GroupModel.fromJson({'group_id': 'a'}).photoVersion, isNull);
    expect(GroupModel.fromJson(group('a', photoVersion: 9).toJson()).photoVersion, 9);
  });

  test('server unreachable: the saved groups stay, marked as such (not "no groups")', () async {
    final steps = await loadGroups(
      cached: () async => [group('a')],
      fetch: () async => throw Exception('offline'),
      save: (_) async {},
    ).toList();
    expect(steps.last.groups.single.groupId, 'a');
    expect(steps.last.unreachable, isTrue);
  });

  test('nothing saved and nothing reachable: empty, but says the server was not reached', () async {
    final steps = await loadGroups(cached: () async => [], fetch: () async => throw Exception('offline'), save: (_) async {}).toList();
    expect(steps.single.groups, isEmpty);
    expect(steps.single.unreachable, isTrue);
  });

  test('an empty answer from the server means no groups', () async {
    final steps = await loadGroups(cached: () async => [group('old')], fetch: () async => [], save: (_) async {}).toList();
    expect(steps.last.groups, isEmpty);
    expect(steps.last.unreachable, isFalse);
  });

  test('groups split into active and ended', () {
    final now = DateTime(2026, 12, 3).millisecondsSinceEpoch;
    final split = splitByExpiry([group('open'), group('later', expiresAt: now + 1), group('ended', expiresAt: now - 1)], now);
    expect(split.active.map((g) => g.groupId), ['open', 'later']);
    expect(split.past.map((g) => g.groupId), ['ended']);
  });
}
