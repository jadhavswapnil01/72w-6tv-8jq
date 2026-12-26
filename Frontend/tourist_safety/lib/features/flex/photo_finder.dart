// lib/features/flex/photo_finder.dart
//
// The right photo for every place of a template, out of what the photo book knows.
import 'dart:math' as math;

import 'photo_facts.dart';
import 'photo_score.dart';
import 'telling.dart';
import 'template.dart';

/// A choice for a place, and why.
class Pick {
  const Pick(this.photo, this.why);

  final PhotoFacts photo;
  final List<String> why;
}

/// Taken within seconds of each other, or looking the same. [near] is how alike they are ([alike]): a second shot of a scene lies around
/// 0.95, two different photos of the same kind of thing stay below 0.90 in 99 of 100 cases (measured, design 23.6).
bool twins(PhotoFacts a, PhotoFacts b, [double? near]) {
  if (a.burst != null && a.burst == b.burst) return true;
  final gap = a.at.difference(b.at).inSeconds.abs();
  final d = a.seen == null || b.seen == null ? 64 : apart(a.seen!.hash, b.seen!.hash);
  final n = near ?? alike(a.seen, b.seen) ?? 0;
  return gap <= 4 || (gap < 600 && (d <= 12 || n >= 0.87)) || d <= 5 || n >= 0.93;
}

/// What Saarthi may choose from by itself: no papers, no screens, nothing it made, no received pictures while there are enough own ones.
List<PhotoFacts> mayUse(List<PhotoFacts> all) {
  final own = [
    for (final p in all)
      if (p.origin != Origin.screenshot && p.origin != Origin.made && !paper(p) && !goods(p)) p,
  ];
  final taken = [
    for (final p in own)
      if (p.origin == Origin.camera) p,
  ];
  return taken.length >= 6 ? taken : own;
}

/// The few worth a closer look, before anything is known but their files: of each place and each quarter of an hour some, liked ones first.
List<PhotoFacts> worthALook(List<PhotoFacts> all, int most) {
  final groups = <String, List<PhotoFacts>>{};
  for (final p in mayUse(all)) {
    groups.putIfAbsent('${p.item ?? p.at.day} ${p.at.millisecondsSinceEpoch ~/ 900000}', () => []).add(p);
  }
  for (final g in groups.values) {
    // The last of a row of tries is most often the one that worked.
    g.sort((a, b) => a.liked == b.liked ? b.at.compareTo(a.at) : (a.liked ? -1 : 1));
  }
  final out = <PhotoFacts>[];
  for (var i = 0; out.length < most && groups.values.any((g) => i < g.length); i++) {
    for (final g in groups.values) {
      if (i < g.length && out.length < most) out.add(g[i]);
    }
  }
  return out;
}

/// The best photo for every slot; null where nothing fits. [keep] holds what the person chose themselves, by slot.
/// [lean]: what a photo gains for showing what was asked for.
List<Pick?> choose(
  List<Slot> slots,
  List<PhotoFacts> all, {
  Map<int, PhotoFacts> keep = const {},
  bool inOrder = false,
  int shuffle = 0,
  double Function(PhotoFacts)? lean,
}) {
  final from = mayUse(all), out = List<Pick?>.filled(slots.length, null);
  // What is out because it is in already, and how much of what is left was shown before.
  final gone = <int>{}, shown = <int, double>{};
  void take(PhotoFacts t) {
    gone.add(t.id);
    for (final p in from) {
      if (gone.contains(p.id)) continue;
      final near = alike(t.seen, p.seen) ?? 0;
      if (twins(t, p, near)) gone.add(p.id);
      if (near > (shown[p.id] ?? 0)) shown[p.id] = near;
    }
  }

  for (final MapEntry(key: i, value: p) in keep.entries) {
    if (i >= slots.length) continue;
    out[i] = Pick(p, const ['Your choice']);
    take(p);
  }
  // Rare things first: there may be only one photo of food, but any of them does for "any photo".
  final order =
      [
        for (var i = 0; i < slots.length; i++)
          if (out[i] == null) i,
      ]..sort((a, b) {
        int rank(Slot s) => (s.item != null ? 0 : 1) + (s.role == Role.any ? 4 : 0) + (s.optional ? 2 : 0);
        return rank(slots[a]).compareTo(rank(slots[b]));
      });
  final seenAt = <String?, int>{};
  // One plate tells that they ate well; the third is a menu.
  var tables = [for (final p in keep.values) if (atTable(p) > 0.5) p].length;
  for (final i in order) {
    final slot = slots[i], found = <(double, PhotoFacts)>[];
    for (final p in from) {
      if (gone.contains(p.id) || (slot.least > 0 && quality(p) < slot.least)) continue;
      final show = answers(p, slot);
      if (show < (slot.optional ? 0.3 : 0.12) && slot.role != Role.any) continue;
      // The same motif again has to be clearly better than something new.
      final again = (((shown[p.id] ?? 0) - 0.78) / 0.15).clamp(0.0, 1.0) * 0.25;
      final plates = slot.role == Role.food ? 0.0 : math.min(tables, 3) * 0.12 * atTable(p);
      found.add((fits(p, slot) - (seenAt[p.item] ?? 0) * 0.06 - again - plates + (lean?.call(p) ?? 0), p));
    }
    if (found.isEmpty) continue;
    found.sort((a, b) => b.$1.compareTo(a.$1));
    // "Another mix" takes a different one of the best few.
    final close = found.takeWhile((f) => f.$1 > found.first.$1 - 0.16).take(5).toList();
    final p = close[shuffle % close.length].$2, why = <String>[];
    fits(p, slot, why);
    out[i] = Pick(p, {...why}.toList());
    take(p);
    seenAt[p.item] = (seenAt[p.item] ?? 0) + 1;
    if (atTable(p) > 0.5) tables++;
  }
  if (inOrder && keep.isEmpty && out.length > 1) {
    // A film goes through the trip as it was; the first picture stays, because it carries the name.
    final rest = [...out.skip(1).nonNulls]..sort((a, b) => a.photo.at.compareTo(b.photo.at));
    for (var i = 1; i < out.length; i++) {
      out[i] = i - 1 < rest.length ? rest[i - 1] : null;
    }
  }
  return out;
}

/// What a place without a photo still needs, for the photo ideas: "one wide view, one of you".
List<Role> missing(List<Slot> slots, List<Pick?> picks) => [
  for (final (i, s) in slots.indexed)
    if (picks[i] == null && !s.optional) s.role,
];

final _eats = RegExp(r'food|restaurant|caf|eat|bakery|mess|dhaba', caseSensitive: false);

/// What stands below a photo. A meal beside a station or a garden is no picture of it: it gets the town, unless the stop is a place to eat.
String captionOf(PhotoFacts p, Telling t) {
  final halt = t.halts.where((h) => h.item == p.item).firstOrNull;
  return (atTable(p) > 0.5 && !_eats.hasMatch(halt?.kind ?? '') ? p.town ?? halt?.name : halt?.name ?? p.town) ?? '';
}
