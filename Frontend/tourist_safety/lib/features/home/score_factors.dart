import 'package:flutter/widgets.dart';
import 'package:iconsax/iconsax.dart';

/// How a factor bears on the score, best first. [info] is a note that neither helps nor hurts.
enum FactorLevel { good, info, watch, bad }

/// What a reason behind the score is about.
enum FactorKind {
  zones('Zones', Iconsax.shield_tick),
  later('Next hours', Iconsax.clock),
  health('Health', Iconsax.heart),
  weather('Weather', Iconsax.cloud_sunny),
  time('Time', Iconsax.moon),
  battery('Battery', Iconsax.battery_3full),
  other('Notes', Iconsax.note_text);

  const FactorKind(this.label, this.icon);

  /// The same on the tile and on the section it opens into.
  final String label;
  final IconData icon;
}

/// One thing behind the score: a word for the tile ("Clear") and the reasons, written out, for
/// the opened card.
class ScoreFactor {
  const ScoreFactor({required this.kind, required this.level, required this.status, required this.lines});

  final FactorKind kind;
  final FactorLevel level;
  final String status;
  final List<String> lines;
}

typedef _Read = ({FactorLevel level, String status});

final _zone = RegExp(r'danger zone|\bzone\b', caseSensitive: false);
// "Drops to 58 after 9 pm: Avoid zone (...)": what changes soon, before it is read as a zone.
final _later = RegExp(r'^drops to \d+', caseSensitive: false);
// The server's weather lines start with what it is.
final _weather = RegExp(r'^(feels like|thunderstorm|heavy rain|fog)\b', caseSensitive: false);
final _health = RegExp(
  r'air quality|\baqi\b|temperature|respiratory|cardiovascular|\bheart\b|altitude|smok|fitness|environmental|health',
  caseSensitive: false,
);
final _night = RegExp(r'\bnight\b', caseSensitive: false);
final _battery = RegExp(r'battery', caseSensitive: false);

_Read _readZone(String l) {
  final s = l.toLowerCase();
  if (s.startsWith('no ') || s.contains('no active') || s.contains('no reported')) {
    return (level: FactorLevel.good, status: 'Clear');
  }
  if (s.contains('inside') && s.contains('caution')) {
    return (level: FactorLevel.watch, status: 'Inside');
  }
  if (s.contains('inside') || s.contains('critical')) {
    return (level: FactorLevel.bad, status: 'Inside');
  }
  return (level: FactorLevel.watch, status: 'Nearby');
}

final _dropScore = RegExp(r'^drops to (\d+)', caseSensitive: false);
final _dropTime = RegExp(r'after (\d{1,2}(?::\d\d)? ?[ap]m)', caseSensitive: false);

/// "Drops to 58 after 9 pm: ..." as "Drops 9 pm", red when it falls below 50.
_Read _readLater(String l) {
  final score = int.tryParse(_dropScore.firstMatch(l)?.group(1) ?? '');
  final at = _dropTime.firstMatch(l)?.group(1);
  return (
    level: score != null && score < 50 ? FactorLevel.bad : FactorLevel.watch,
    status: at == null ? 'Drops' : 'Drops $at',
  );
}

_Read _readWeather(String l) {
  final s = l.toLowerCase();
  if (s.startsWith('thunderstorm')) return (level: FactorLevel.bad, status: 'Storm');
  if (s.contains('dangerous heat')) return (level: FactorLevel.bad, status: 'Heat');
  if (s.contains('very hot')) return (level: FactorLevel.watch, status: 'Hot');
  if (s.contains('cold')) return (level: FactorLevel.watch, status: 'Cold');
  if (s.startsWith('heavy rain')) return (level: FactorLevel.watch, status: 'Rain');
  if (s.startsWith('fog')) return (level: FactorLevel.watch, status: 'Fog');
  return (level: FactorLevel.watch, status: 'Watch');
}

_Read _readHealth(String l) {
  final s = l.toLowerCase();
  if (s.contains('poor') || s.contains('severe') || s.contains('significantly') || s.contains('smok')) {
    return (level: FactorLevel.bad, status: 'Poor');
  }
  if (s.contains('optimal') || s.startsWith('good')) {
    return (level: FactorLevel.good, status: 'Good');
  }
  final air = RegExp(r'\baqi\D{0,4}(\d{2,3})').firstMatch(s)?.group(1);
  return (level: FactorLevel.watch, status: air == null ? 'Watch' : 'Air $air');
}

String _key(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// The score's [reasons] grouped by what they are about, in a fixed order: zones (always: no zone
/// line means none was found near), what changes in the next hours, health, weather, time,
/// battery, then anything else as notes. The server's own lines ([zoneLines], [laterLine],
/// [weatherLines], [healthLines]) join those groups whatever they say; a line already there is
/// not repeated.
List<ScoreFactor> scoreFactors(
  List<String> reasons, {
  List<String> zoneLines = const [],
  String? laterLine,
  List<String> weatherLines = const [],
  List<String> healthLines = const [],
}) {
  final by = <FactorKind, List<String>>{};
  final seen = <String>{};
  void add(FactorKind kind, String line) {
    if (seen.add(_key(line))) (by[kind] ??= []).add(line);
  }

  for (final r in reasons) {
    final line = r.trim();
    if (line.isEmpty) continue;
    add(_kindOf(line), line);
  }
  for (final l in zoneLines) {
    if (l.trim().isNotEmpty) add(FactorKind.zones, l.trim());
  }
  if (laterLine != null && laterLine.trim().isNotEmpty) add(FactorKind.later, laterLine.trim());
  for (final l in weatherLines) {
    if (l.trim().isNotEmpty) add(FactorKind.weather, l.trim());
  }
  for (final l in healthLines) {
    if (l.trim().isNotEmpty) add(FactorKind.health, l.trim());
  }
  return _group(by);
}

FactorKind _kindOf(String line) => _later.hasMatch(line)
    ? FactorKind.later
    : _zone.hasMatch(line)
    ? FactorKind.zones
    : _weather.hasMatch(line)
    ? FactorKind.weather
    : _health.hasMatch(line)
    ? FactorKind.health
    : _night.hasMatch(line)
    ? FactorKind.time
    : _battery.hasMatch(line)
    ? FactorKind.battery
    : FactorKind.other;

List<ScoreFactor> _group(Map<FactorKind, List<String>> by) {
  _Read worst(Iterable<_Read> reads) => reads.reduce((a, b) => b.level.index > a.level.index ? b : a);
  return [
    for (final kind in FactorKind.values)
      if (kind == FactorKind.zones || by.containsKey(kind))
        () {
          final lines = by[kind] ?? const <String>[];
          final read = switch (kind) {
            FactorKind.zones =>
              lines.isEmpty ? (level: FactorLevel.good, status: 'Clear') : worst(lines.map(_readZone)),
            FactorKind.later => worst(lines.map(_readLater)),
            FactorKind.health => worst(lines.map(_readHealth)),
            FactorKind.weather => worst(lines.map(_readWeather)),
            FactorKind.time => (level: FactorLevel.watch, status: 'Night'),
            FactorKind.battery => (level: FactorLevel.watch, status: 'Low'),
            FactorKind.other => (
              level: FactorLevel.info,
              status: lines.length == 1 ? '1 note' : '${lines.length} notes',
            ),
          };
          return ScoreFactor(kind: kind, level: read.level, status: read.status, lines: lines);
        }(),
  ];
}
