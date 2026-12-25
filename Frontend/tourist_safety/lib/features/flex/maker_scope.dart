// lib/features/flex/maker_scope.dart
//
// What a picture is about: the whole trip, one of its days or one place.
import 'package:flutter/foundation.dart';

import '../trips/trip_plan.dart';
import 'book/pages.dart';
import 'telling.dart';
import 'wish.dart';

@immutable
class Scope {
  const Scope(this.label, this.telling);

  final String label;
  final Telling telling;
}

@immutable
class MakerArgs {
  const MakerArgs(this.scopes, {this.at = 0, this.template, this.wish});

  /// Of a trip as far as it is behind them. [day] or [item]: with what it opens.
  factory MakerArgs.trip(
    Iterable<TripItem> items, {
    required DateTime now,
    String? trip,
    String? name,
    bool named = false,
    DateTime? day,
    TripItem? item,
  }) {
    final whole = Telling.of(items, now: now, trip: trip, name: name, named: named);
    final days = <DateTime, List<TripItem>>{};
    for (final i in items) {
      if (tripDay(i.actualStart ?? i.start) case final d?) days.putIfAbsent(d, () => []).add(i);
    }
    final some = [
      for (final d in days.keys.toList()..sort())
        if (Telling.of(days[d]!, now: now, trip: trip) case final t when t.halts.isNotEmpty) (d, Scope(dayText(d), t)),
    ];
    final scopes = [
      if (item != null) Scope(item.place?.name ?? item.label, Telling.place(item, trip: trip)),
      if (whole.halts.isNotEmpty || whole.rides.isNotEmpty) Scope(_whole, whole),
      // One day that is the whole trip needs no second line.
      if (some.length > 1) ...some.map((s) => s.$2),
    ];
    final at = day == null ? 0 : scopes.indexWhere((s) => some.any((d) => d.$1 == day && identical(d.$2, s)));
    return MakerArgs(scopes, at: at < 0 ? 0 : at);
  }

  /// What was asked for in the chat, on the [items] of the trip it is about.
  factory MakerArgs.wish(Wish w, Iterable<TripItem> items, {required DateTime now, String? trip, String? name, bool named = false}) {
    final all = MakerArgs.trip(items, now: now, trip: trip, name: name, named: named);
    final own = [
      for (final i in items)
        if (w.items.contains(i.id)) i,
    ];
    if (own.isEmpty || w.whole && !all.empty) return MakerArgs(all.scopes, wish: w);
    final t = own.length == 1 && own.single.kind == ItemKind.visit
        ? Telling.place(own.single, trip: trip)
        : Telling.of(own, now: now, trip: trip, here: w.items);
    if (t.halts.isEmpty && t.rides.isEmpty) return MakerArgs(all.scopes, wish: w);
    // A day of the trip is among them already.
    final same = all.scopes.indexWhere((s) => s.telling.from == t.from && s.telling.until == t.until && s.telling.halts.length == t.halts.length);
    return same >= 0 ? MakerArgs(all.scopes, at: same, wish: w) : MakerArgs([Scope(w.label, t), ...all.scopes], wish: w);
  }

  final List<Scope> scopes;
  final int at;

  /// Its id: opens with this one.
  final String? template;
  final Wish? wish;

  bool get empty => scopes.isEmpty;

  static const _whole = 'Whole trip';

  /// What a book is made of: the whole trip, once there are two days or more to turn.
  Telling? get book => switch (scopes.where((s) => s.label == _whole).firstOrNull?.telling) {
    final t? when bookDays(t).length > 1 => t,
    _ => null,
  };
}
