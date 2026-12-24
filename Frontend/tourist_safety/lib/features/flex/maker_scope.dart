// lib/features/flex/maker_scope.dart
//
// What a picture is about: the whole trip, one of its days or one place.
import 'package:flutter/foundation.dart';

import '../trips/trip_plan.dart';
import 'telling.dart';

@immutable
class Scope {
  const Scope(this.label, this.telling);

  final String label;
  final Telling telling;
}

@immutable
class MakerArgs {
  const MakerArgs(this.scopes, {this.at = 0, this.template});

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
      if (whole.halts.isNotEmpty || whole.rides.isNotEmpty) Scope('Whole trip', whole),
      // One day that is the whole trip needs no second line.
      if (some.length > 1) ...some.map((s) => s.$2),
    ];
    final at = day == null ? 0 : scopes.indexWhere((s) => some.any((d) => d.$1 == day && identical(d.$2, s)));
    return MakerArgs(scopes, at: at < 0 ? 0 : at);
  }

  final List<Scope> scopes;
  final int at;

  /// Its id: opens with this one.
  final String? template;

  bool get empty => scopes.isEmpty;
}
