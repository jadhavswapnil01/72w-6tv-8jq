// lib/features/me/me_state.dart
//
// Where the traveller is, what they are doing, since when, how sure that is and why: one small state for every screen. It comes from
// the server (`/v2/me`, Backend/server/intel/me/state.py) or, without internet, from the phone itself (derive.dart).
//
// Every time is the clock on the wall in India, kept as a UTC DateTime (see timeline.dart).
import 'package:flutter/foundation.dart';

import 'me_question.dart';

/// What the state is about: before the trip, on the way to a station, waiting there, on a journey, just arrived, somewhere in the town,
/// at a place, resting for the night, the trip over, at home; none without a plan and a position, unsure when nobody knows.
enum MePhase {
  none,
  before,
  toStation,
  waiting,
  journey,
  arriving,
  town,
  place,
  night,
  over,
  home,
  unsure;

  /// Somewhere on the trip, and known where.
  bool get onTrip => index >= toStation.index && index <= night.index;

  /// Between two places: where they are going matters more than what is planned.
  bool get underway => index >= toStation.index && index <= journey.index;

  String get wire => this == toStation ? 'to_station' : name;
  static MePhase parse(Object? v) => values.firstWhere((p) => p.wire == v, orElse: () => unsure);
}

DateTime? _time(Object? v) {
  if (v is! String) return null;
  final t = DateTime.tryParse(v);
  return t == null || t.isUtc ? t : DateTime.utc(t.year, t.month, t.day, t.hour, t.minute, t.second);
}

String? _said(DateTime? t) => t?.toIso8601String().substring(0, 19);
double? _num(Object? v) => (v as num?)?.toDouble();
Map<String, Object?> _map(Object? v) => (v as Map).cast<String, Object?>();
List<T> _list<T>(Object? v, T Function(Map<String, Object?>) read) => [for (final e in v as List? ?? const []) read(_map(e))];

/// A reason in plain words. [by]: phone, plan, you, clock.
@immutable
class Why {
  const Why(this.text, {this.at, this.by = 'phone'});

  Why.of(Map<String, Object?> j) : this('${j['text']}', at: _time(j['at']), by: '${j['by'] ?? 'phone'}');

  final String text, by;
  final DateTime? at;

  Map<String, Object?> toJson() => {'text': text, 'at': ?_said(at), 'by': by};
}

@immutable
class Where {
  const Where(this.name, this.sure, {this.lat, this.lng, this.item, this.kind, this.since, this.near = false});

  Where.of(Map<String, Object?> j)
    : this(
        '${j['name']}',
        _num(j['sure']) ?? 0,
        lat: _num(j['lat']),
        lng: _num(j['lng']),
        item: j['item'] as String?,
        kind: j['kind'] as String?,
        since: _time(j['since']),
        near: j['near'] == true,
      );

  final String name;
  final double sure;
  final double? lat, lng;
  final String? item, kind;
  final DateTime? since;

  /// Only "near" it: not sure enough to say "at".
  final bool near;

  Map<String, Object?> toJson() =>
      {'name': name, 'sure': sure, 'lat': ?lat, 'lng': ?lng, 'item': ?item, 'kind': ?kind, 'since': ?_said(since), 'near': near};
}

@immutable
class MePosition {
  const MePosition(this.lat, this.lng, this.acc, this.at, this.sure);

  MePosition.of(Map<String, Object?> j) : this(_num(j['lat'])!, _num(j['lng'])!, _num(j['acc']) ?? 0, _time(j['at'])!, _num(j['sure']) ?? 0);

  final double lat, lng, acc, sure;
  final DateTime at;

  Map<String, Object?> toJson() => {'lat': lat, 'lng': lng, 'acc': acc, 'at': _said(at), 'sure': sure};
}

/// The journey that matters now. [state]: ahead, heading, waiting, on, arrived, unclear, missed.
@immutable
class MeLeg {
  const MeLeg({
    required this.item,
    required this.label,
    required this.mode,
    required this.state,
    required this.sure,
    this.start,
    this.end,
    this.origin,
    this.to,
    this.part,
    this.since,
  });

  MeLeg.of(Map<String, Object?> j)
    : this(
        item: '${j['item']}',
        label: '${j['label']}',
        mode: '${j['mode']}',
        state: '${j['state']}',
        sure: _num(j['sure']) ?? 0,
        start: _time(j['start']),
        end: _time(j['end']),
        origin: j['origin'] as String?,
        to: j['to'] as String?,
        part: _num(j['part']),
        since: _time(j['since']),
      );

  final String item, label, mode, state;
  final double sure;
  final DateTime? start, end, since;
  final String? origin, to;

  /// How much of the way is behind them, 0 to 1.
  final double? part;

  Map<String, Object?> toJson() => {
    'item': item,
    'label': label,
    'mode': mode,
    'state': state,
    'sure': sure,
    'start': ?_said(start),
    'end': ?_said(end),
    'origin': ?origin,
    'to': ?to,
    'part': ?part,
    'since': ?_said(since),
  };
}

@immutable
class MeNext {
  const MeNext({required this.item, required this.name, required this.kind, this.start, this.leaveBy, this.km});

  MeNext.of(Map<String, Object?> j)
    : this(item: '${j['item']}', name: '${j['name']}', kind: '${j['kind']}', start: _time(j['start']), leaveBy: _time(j['leave_by']), km: _num(j['km']));

  final String item, name, kind;
  final DateTime? start, leaveBy;
  final double? km;

  Map<String, Object?> toJson() => {'item': item, 'name': name, 'kind': kind, 'start': ?_said(start), 'leave_by': ?_said(leaveBy), 'km': ?km};
}

/// What became of something on today's plan. [state]: open, now, done, missed, skipped, unclear.
@immutable
class MeDid {
  const MeDid(this.item, this.state, {this.sure = 1, this.start, this.end});

  MeDid.of(Map<String, Object?> j) : this('${j['item']}', '${j['state']}', sure: _num(j['sure']) ?? 1, start: _time(j['start']), end: _time(j['end']));

  final String item, state;
  final double sure;
  final DateTime? start, end;

  Map<String, Object?> toJson() => {'item': item, 'state': state, 'sure': sure, 'start': ?_said(start), 'end': ?_said(end)};
}

/// What only they can tell: ticket, aboard, arrived, stay, sleeps_here, went, over.
@immutable
class MeAsk {
  const MeAsk(this.kind, [this.item]);

  MeAsk.of(Map<String, Object?> j) : this('${j['kind']}', j['item'] as String?);

  final String kind;
  final String? item;

  Map<String, Object?> toJson() => {'kind': kind, 'item': ?item};
}

@immutable
class MeState {
  const MeState({
    required this.at,
    required this.phase,
    required this.sure,
    this.town,
    this.place,
    this.position,
    this.movingBy,
    this.movingKmh,
    this.leg,
    this.tonight,
    this.next,
    this.today = const [],
    this.because = const [],
    this.ask = const [],
    this.question,
    this.own = false,
  });

  factory MeState.fromJson(Map<String, Object?> j) {
    T? one<T>(String key, T Function(Map<String, Object?>) read) => j[key] is Map ? read(_map(j[key])) : null;
    final moving = j['moving'] as Map?;
    return MeState(
      at: _time(j['at'])!,
      phase: MePhase.parse(j['phase']),
      sure: _num(j['sure']) ?? 0,
      town: one('town', Where.of),
      place: one('place', Where.of),
      position: one('position', MePosition.of),
      movingBy: moving?['by'] as String?,
      movingKmh: (moving?['kmh'] as num?)?.round(),
      leg: one('leg', MeLeg.of),
      tonight: one('tonight', Where.of),
      next: one('next', MeNext.of),
      today: _list(j['today'], MeDid.of),
      because: _list(j['because'], Why.of),
      ask: _list(j['ask'], MeAsk.of),
      question: one('question', MeQuestion.of),
    );
  }

  final DateTime at;
  final MePhase phase;
  final double sure;
  final Where? town, place, tonight;
  final MePosition? position;

  /// walk, run, cycle, road or air, while they are moving.
  final String? movingBy;
  final int? movingKmh;
  final MeLeg? leg;
  final MeNext? next;
  final List<MeDid> today;
  final List<Why> because;
  final List<MeAsk> ask;

  /// The one that is asked now, chosen by the server.
  final MeQuestion? question;

  /// The phone worked it out itself, without the server.
  final bool own;

  MeDid? did(String item) => today.where((d) => d.item == item).firstOrNull;

  Map<String, Object?> toJson() => {
    'at': _said(at),
    'phase': phase.wire,
    'sure': sure,
    'town': ?town?.toJson(),
    'place': ?place?.toJson(),
    'position': ?position?.toJson(),
    if (movingBy != null) 'moving': {'by': movingBy, 'kmh': movingKmh ?? 0},
    'leg': ?leg?.toJson(),
    'tonight': ?tonight?.toJson(),
    'next': ?next?.toJson(),
    'today': [for (final d in today) d.toJson()],
    'because': [for (final w in because) w.toJson()],
    'ask': [for (final a in ask) a.toJson()],
    'question': ?question?.toJson(),
  };
}
