import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/home/score_factors.dart';

ScoreFactor of(List<ScoreFactor> f, FactorKind k) => f.firstWhere((x) => x.kind == k);

void main() {
  test('the server\'s all-clear lines become clear zones and good health', () {
    final f = scoreFactors(const [
      'No active danger zones detected at this location',
      'Environmental and health factors are optimal',
    ]);
    expect(f.map((x) => x.kind), [FactorKind.zones, FactorKind.health]);
    expect(of(f, FactorKind.zones).level, FactorLevel.good);
    expect(of(f, FactorKind.zones).status, 'Clear');
    expect(of(f, FactorKind.health).level, FactorLevel.good);
    expect(of(f, FactorKind.health).status, 'Good');
    expect(of(f, FactorKind.zones).lines, ['No active danger zones detected at this location']);
  });

  test('inside a zone is bad; near one is a watch', () {
    expect(of(scoreFactors(const ['Inside a reported danger zone']), FactorKind.zones).level, FactorLevel.bad);
    expect(of(scoreFactors(const ['Inside a reported danger zone']), FactorKind.zones).status, 'Inside');
    final near = of(scoreFactors(const ['Near a reported danger zone (120 m)']), FactorKind.zones);
    expect(near.level, FactorLevel.watch);
    expect(near.status, 'Nearby');
  });

  test('no zone line still shows zones, as clear', () {
    final f = scoreFactors(const ['Night time']);
    expect(f.first.kind, FactorKind.zones);
    expect(f.first.level, FactorLevel.good);
    expect(f.first.lines, isEmpty);
  });

  test('the worst line decides a factor', () {
    final h = of(
      scoreFactors(const [
        'Good fitness level maintains health score',
        'Poor air quality (AQI: 180) significantly impacts health score',
      ]),
      FactorKind.health,
    );
    expect(h.level, FactorLevel.bad);
    expect(h.status, 'Poor');
    expect(h.lines, hasLength(2));
  });

  test('moderate air and heat are a watch', () {
    expect(of(scoreFactors(const ['Moderate air quality (AQI: 90) causes minor deduction']), FactorKind.health).level,
        FactorLevel.watch);
    expect(of(scoreFactors(const ['High temperature (41°C) adds heat stress']), FactorKind.health).status, 'Watch');
  });

  test('night and low battery from the offline score', () {
    final f = scoreFactors(const ['Night time', 'Low battery']);
    expect(f.map((x) => x.kind), [FactorKind.zones, FactorKind.time, FactorKind.battery]);
    expect(of(f, FactorKind.time).status, 'Night');
    expect(of(f, FactorKind.battery).status, 'Low');
    expect(of(f, FactorKind.battery).level, FactorLevel.watch);
  });

  test('anything else is kept as a note, not dropped', () {
    final f = scoreFactors(const ['Police post 400 m away', 'Well-lit main road']);
    final other = of(f, FactorKind.other);
    expect(other.level, FactorLevel.info);
    expect(other.status, '2 notes');
    expect(other.lines, ['Police post 400 m away', 'Well-lit main road']);
  });

  test("the server's zone and health lines join those groups, once", () {
    final f = scoreFactors(
      const ['No active danger zones detected at this location'],
      zoneLines: const ['Crowded market 300 m north after 9 pm', 'No active danger zones detected at this location'],
      healthLines: const ['Moderate air quality (AQI: 90) causes minor deduction'],
    );
    expect(of(f, FactorKind.zones).lines, [
      'No active danger zones detected at this location',
      'Crowded market 300 m north after 9 pm',
    ]);
    expect(of(f, FactorKind.zones).level, FactorLevel.watch, reason: 'a zone line that is not all-clear');
    expect(of(f, FactorKind.health).status, 'Air 90');
  });

  test('factor names read the same on the tile and in the opened card', () {
    expect(FactorKind.values.map((k) => k.label),
        ['Zones', 'Next hours', 'Health', 'Weather', 'Time', 'Battery', 'Notes']);
  });

  test('v2 lines: a drop later, the weather, and a caution zone one is inside', () {
    final f = scoreFactors(const [
      'Inside a Caution zone: Bus stand crowds',
      'Drops to 44 after 9 pm: Avoid zone (Night market)',
      'Feels like 4°C: very cold, wear layers',
      'High altitude (2240 m): less oxygen, take it slow',
    ]);
    expect(f.map((x) => x.kind), [FactorKind.zones, FactorKind.later, FactorKind.health, FactorKind.weather]);
    expect(of(f, FactorKind.zones).status, 'Inside');
    expect(of(f, FactorKind.zones).level, FactorLevel.watch, reason: 'a caution zone is a watch, not red');
    expect(of(f, FactorKind.later).status, 'Drops 9 pm');
    expect(of(f, FactorKind.later).level, FactorLevel.bad, reason: 'it falls below 50');
    expect(of(f, FactorKind.weather).status, 'Cold');
  });
}
