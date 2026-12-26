// lib/features/flex/telling.dart
//
// What a picture of a trip has to tell: where, when, how far, in true numbers. Made from what is behind them on the plan. A place
// they slept at, a ticket number or a seat never gets in here, so no picture can show one.
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../../core/location/geo.dart';
import '../trips/trip_next_up.dart';
import '../trips/trip_plan.dart';

/// Somewhere they were.
@immutable
class Halt {
  const Halt(this.name, {this.item, this.town, this.lat, this.lng, this.at, this.until, this.kind, this.by});

  final String name;

  /// The plan's own id of it, by which photos belong to it.
  final String? item;
  final String? town;
  final double? lat, lng;
  final DateTime? at, until;

  /// "temple", "viewpoint", as the guide says it.
  final String? kind;

  /// How they came from the one before.
  final TravelMode? by;

  bool get placed => lat != null && lng != null;
}

/// A journey between two towns.
@immutable
class Ride {
  const Ride({required this.from, required this.to, required this.mode, this.fromCode, this.toCode, this.start, this.end});

  final String from, to;
  final String? fromCode, toCode;
  final TravelMode mode;
  final DateTime? start, end;
}

@immutable
class Telling {
  const Telling({
    required this.title,
    this.trip,
    this.from,
    this.until,
    this.halts = const [],
    this.passing = const [],
    this.rides = const [],
    this.nights = 0,
    this.words = '',
  });

  /// The whole trip or some days of it. Only what is over and was not skipped is told; [here]: also these, where they are right now.
  factory Telling.of(Iterable<TripItem> items, {required DateTime now, String? trip, String? name, bool named = false, Set<String> here = const {}}) {
    final been = [
      for (final i in items)
        if ((isOver(i, now) || here.contains(i.id)) && i.status != 'cancelled' && (i.mark == null || i.mark == TripMark.done))
          // A town stands for itself only where nothing in it is told.
          if (!i.isTown || !items.any((o) => o.isSight && plainName(o.place?.city) == plainName(i.place?.city ?? i.place?.name))) i,
    ]..sort((a, b) => (_at(a) ?? DateTime(2100)).compareTo(_at(b) ?? DateTime(2100)));
    final halts = <Halt>[], passing = <Halt>[], rides = <Ride>[];
    // Nobody shows the bus stand of a town in which there was something to see.
    bool passed(TripItem i) => _stand.hasMatch(i.place?.name ?? i.label) || (i.place?.category?.contains(_stand) ?? false);
    final shown = {for (final i in been) if (i.isSight && !passed(i)) plainName(i.place?.city)};
    TravelMode? by;
    for (final i in been) {
      switch (i.kind) {
        case ItemKind.visit when passed(i) && i.place?.city != null && shown.contains(plainName(i.place?.city)):
          passing.add(Halt(i.place!.name, town: i.place!.city, lat: i.place!.lat, lng: i.place!.lng, at: _at(i), until: tripTime(i.actualEnd ?? i.end)));
        case ItemKind.visit:
          final p = i.place;
          halts.add(
            Halt(
              p?.name ?? i.label,
              item: i.id,
              town: p?.city,
              lat: p?.lat,
              lng: p?.lng,
              at: _at(i),
              until: tripTime(i.actualEnd ?? i.end),
              kind: p?.category,
              by: by,
            ),
          );
          by = null;
        case ItemKind.travel:
          by = i.mode;
          if ((i.from?.city ?? i.from?.name, i.to?.city ?? i.to?.name) case (final a?, final b?) when a != b) {
            rides.add(
              Ride(
                from: a,
                to: b,
                mode: i.mode ?? TravelMode.other,
                fromCode: i.mode == TravelMode.flight ? i.from?.code : null,
                toCode: i.mode == TravelMode.flight ? i.to?.code : null,
                start: tripTime(i.actualStart ?? i.start),
                end: tripTime(i.actualEnd ?? i.end),
              ),
            );
          }
        case ItemKind.stay:
      }
    }
    final days = [for (final i in been) ?_at(i)];
    final nights = <DateTime>{
      for (final i in been)
        if (i.kind == ItemKind.stay)
          if ((tripDay(i.start), tripDay(i.end)) case (final a?, final b?))
            for (var d = a; d.isBefore(b); d = DateTime(d.year, d.month, d.day + 1)) d,
    }.length;
    final towns = {
      for (final h in halts) ?h.town,
      if (halts.isEmpty) ...[for (final r in rides) r.to],
    };
    return Telling(
      title: named && name != null ? name : _joined([...towns]) ?? name ?? 'My trip',
      trip: trip,
      from: days.firstOrNull,
      until: days.lastOrNull,
      halts: halts,
      passing: passing,
      rides: rides,
      nights: nights,
    );
  }

  /// One place of it.
  factory Telling.place(TripItem i, {String? trip}) => Telling(
    title: i.place?.name ?? i.label,
    trip: trip,
    from: _at(i),
    until: _at(i),
    halts: [
      Halt(
        i.place?.name ?? i.label,
        item: i.id,
        town: i.place?.city,
        lat: i.place?.lat,
        lng: i.place?.lng,
        at: _at(i),
        until: tripTime(i.actualEnd ?? i.end),
        kind: i.place?.category,
      ),
    ],
  );

  /// One place of it.
  Telling only(Halt h) => Telling(title: h.name, trip: trip, from: h.at ?? from, until: h.until ?? h.at ?? until, halts: [h]);

  final String title;
  final String? trip;
  final DateTime? from, until;
  final List<Halt> halts;

  /// Where they only came through. Never told; a photo knows its town by them.
  final List<Halt> passing;
  final List<Ride> rides;
  final int nights;

  /// A line in their own words.
  final String words;

  /// It is called after its towns, not as they named it.
  bool get plain => title == _joined(towns);

  Telling copyWith({String? title, String? words}) => Telling(
    title: title ?? this.title,
    trip: trip,
    from: from,
    until: until,
    halts: halts,
    passing: passing,
    rides: rides,
    nights: nights,
    words: words ?? this.words,
  );

  static final _stand = RegExp(r'\b(bus ?(stand|station|stop|depot|terminus|terminal)|airport|metro station|taxi stand|auto stand)\b', caseSensitive: false);

  static DateTime? _at(TripItem i) => tripTime(i.actualStart ?? i.start);

  static String? _joined(List<String> names) => switch (names) {
    [] => null,
    [final a] => a,
    [final a, final b] => '$a and $b',
    _ => '${names.first} to ${names.last}',
  };

  int get days => from == null ? 0 : daysBetween(from!, until ?? from!) + 1;

  /// Its towns in the order they came, each once.
  List<String> get towns => {for (final h in halts) ?h.town}.toList();

  /// "14 October 2026", "12 to 14 October 2026", "28 Sep to 2 Oct 2026".
  String get when {
    final a = from, b = until ?? from;
    if (a == null || b == null) return '';
    String f(String p, DateTime d) => DateFormat(p).format(d);
    if (daysBetween(a, b) == 0) return f('d MMMM yyyy', b);
    if (a.year == b.year && a.month == b.month) return '${a.day} to ${f('d MMMM yyyy', b)}';
    return a.year == b.year ? '${f('d MMM', a)} to ${f('d MMM yyyy', b)}' : '${f('d MMM yyyy', a)} to ${f('d MMM yyyy', b)}';
  }

  /// "14 OCT 26"
  String get stamp => from == null ? '' : DateFormat('d MMM yy').format(from!).toUpperCase();

  /// "OCTOBER 2026"
  String get month => from == null ? '' : DateFormat('MMMM yyyy').format(from!).toUpperCase();

  /// The places in their order as the crow flies. Never more than it really was.
  int get km {
    var m = 0.0;
    Halt? last;
    for (final h in halts.where((h) => h.placed)) {
      if (last != null) m += distanceM(last.lat!, last.lng!, h.lat!, h.lng!);
      last = h;
    }
    return m ~/ 1000;
  }

  /// What can be counted, the most telling first. Nothing that is one or none.
  List<(String, String)> get numbers {
    final places = halts.length, by = <TravelMode, int>{};
    for (final r in rides) {
      by[r.mode] = (by[r.mode] ?? 0) + 1;
    }
    return [
      if (days > 1) ('$days', 'days'),
      if (places > 1) ('$places', 'places'),
      if (km >= 5) (NumberFormat.decimalPattern('en_IN').format(km), 'km between places'),
      if (towns.length > 1) ('${towns.length}', 'towns'),
      if (nights > 1) ('$nights', 'nights'),
      for (final MapEntry(key: m, value: n) in by.entries)
        if (switch (m) {
              TravelMode.train => ('train', 'trains'),
              TravelMode.flight => ('flight', 'flights'),
              TravelMode.bus => ('bus', 'buses'),
              TravelMode.ferry => ('ferry', 'ferries'),
              _ => null,
            }
            case (final one, final more)?)
          ('$n', n == 1 ? one : more),
    ];
  }

  /// Three letters for a town, as on a boarding pass.
  static String code(String town, [String? official]) {
    if (official != null && RegExp(r'^[A-Z]{3}$').hasMatch(official)) return official;
    final name = town.toUpperCase(),
        letters = name.replaceFirst(RegExp(r'^(NEW|OLD|PORT|FORT|MOUNT|SRI) (?=\w{3})'), '').replaceAll(RegExp('[^A-Z]'), '');
    return letters.length < 3 ? letters.padRight(3, 'X') : letters.substring(0, 3);
  }
}
