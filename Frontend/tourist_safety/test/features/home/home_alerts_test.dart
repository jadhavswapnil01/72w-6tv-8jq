import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/home/home_alerts.dart';

Map<String, Object?> row(String id, {String risk = 'MEDIUM', String category = 'crime', Object? created, Object? expires,
        String? description = 'Pickpocketing reported near the market', double score = 0.5}) =>
    {
      'id': id, 'title': 'Alert $id', 'description': description, 'latitude': 26.9, 'longitude': 75.8, 'radius': 300,
      'severity_score': score, 'risk_level': risk, 'category': category, 'city': 'jaipur',
      'reasoning': 'From local news', 'created_at': created, 'expires_at': expires,
    };

void main() {
  final now = DateTime.utc(2026, 12, 3, 12);

  group('server times', () {
    test('epoch milliseconds, as a number or as text', () {
      final ms = DateTime.utc(2026, 12, 3, 10).millisecondsSinceEpoch;
      expect(parseServerTime(ms), DateTime.utc(2026, 12, 3, 10));
      expect(parseServerTime('$ms'), DateTime.utc(2026, 12, 3, 10));
    });

    test('ISO without a zone is UTC (the server writes utcnow), with one it is honoured', () {
      expect(parseServerTime('2026-12-03T10:00:00'), DateTime.utc(2026, 12, 3, 10));
      expect(parseServerTime('2026-12-03T15:30:00+05:30'), DateTime.utc(2026, 12, 3, 10));
    });

    test('nothing usable is null', () {
      expect(parseServerTime(null), isNull);
      expect(parseServerTime('soon'), isNull);
    });
  });

  test('only active alerts; authority first, then the more serious, then the newest; at most five', () {
    final picked = pickHomeAlerts([
      row('old-high', risk: 'HIGH', created: '2026-12-01T10:00:00'),
      row('expired', risk: 'HIGH', created: '2026-12-03T09:00:00', expires: '2026-12-03T11:00:00'),
      row('new-high', risk: 'HIGH', created: '2026-12-03T09:00:00', expires: '2026-12-04T00:00:00'),
      row('medium', risk: 'MEDIUM', created: '2026-12-03T11:00:00'),
      row('police', risk: 'MEDIUM', category: 'authority_news', created: '${DateTime.utc(2026, 12, 2).millisecondsSinceEpoch}'),
      row('low-1', risk: 'LOW', created: '2026-12-03T11:00:00'),
      row('low-2', risk: 'LOW', created: '2026-12-03T10:00:00'),
    ], now: now);
    expect(picked.map((a) => a.id), ['police', 'new-high', 'old-high', 'medium', 'low-1']);
    expect(picked.first.fromAuthority, isTrue);
    expect(picked[1].level, AlertLevel.high);
  });

  test("an authority alert's placeholder description is not shown as its summary", () {
    final a = HomeAlert.fromRow(row('p', category: 'authority_manual', description: 'Authority Alert'))!;
    expect(a.summary, isNot('Authority Alert'));
    final b = HomeAlert.fromRow(row('q'))!;
    expect(b.summary, 'Pickpocketing reported near the market');
  });

  test('a row without an id or title is skipped', () {
    expect(pickHomeAlerts([{'id': null, 'title': 'x'}, {'id': 'y', 'title': null}], now: now), isEmpty);
  });
}
