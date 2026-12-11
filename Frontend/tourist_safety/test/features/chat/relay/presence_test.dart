import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/relay/live_location_items.dart';
import 'package:tourist_safety/features/chat/relay/presence.dart';
import 'package:tourist_safety/features/groups/proximity_monitor.dart';

void main() {
  final key = List<int>.generate(32, (i) => i);
  final now = DateTime.utc(2026, 12, 10, 9, 7);

  test('tag is stable within a window and changes across windows', () {
    final w = presenceWindow(now);
    expect(presenceTag(key, 'a', w), presenceTag(key, 'a', w));
    expect(presenceTag(key, 'a', w), isNot(presenceTag(key, 'a', w + 1)));
  });

  test('tags differ per member', () {
    expect(presenceTag(key, 'a', 5), isNot(presenceTag(key, 'b', 5)));
  });

  test('presence accepts the neighbouring window', () {
    final tag = presenceTag(key, 'meera', presenceWindow(now) - 1);
    expect(whoIs(tag, {'g': key}, ['ravi', 'meera'], now), 'meera');
    expect(whoIs(Uint8List.fromList([1, 2, 3, 4]), {'g': key}, ['ravi', 'meera'], now), isNull);
  });

  test('hearing a member cancels lost contact', () {
    final m = ProximityMonitor(limitM: 100);
    final t0 = DateTime.utc(2026, 12, 10, 9);
    MemberFix fix(DateTime at) => (id: 'm', name: 'Meera', lat: 0, lon: 0, at: at);
    final late = t0.add(const Duration(minutes: 6));
    expect(m.update((lat: 0, lon: 0), [fix(t0)], late).single.kind, ProximityKind.lostContact);
    m.heard('m', late);
    expect(m.update((lat: 0, lon: 0), [fix(t0)], late.add(const Duration(minutes: 1))), isEmpty);
    // still near by Bluetooth: no new lost-contact event until the hearing goes stale too
    expect(m.update((lat: 0, lon: 0), [fix(t0)], late.add(const Duration(minutes: 7))).single.kind, ProximityKind.lostContact);
  });

  test('newer live location from a sender replaces the older', () {
    final b = LiveLocationBoard();
    final t = now.millisecondsSinceEpoch;
    expect(b.offer(LiveLocationItem(sender: 's', seq: 1, lat: 1, lon: 1, acc: 5, t: t)), isTrue);
    expect(b.offer(LiveLocationItem(sender: 's', seq: 2, lat: 2, lon: 2, acc: 5, t: t)), isTrue);
    expect(b.offer(LiveLocationItem(sender: 's', seq: 1, lat: 9, lon: 9, acc: 5, t: t)), isFalse);
    expect(b.current(now).single.lat, 2);
    expect(b.current(now.add(const Duration(minutes: 16))), isEmpty);
    final round = LiveLocationItem.decode(b.current(now).single.encode());
    expect(round?.seq, 2);
  });
}
