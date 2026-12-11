import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tourist_safety/services/database_service.dart';

void main() {
  late DatabaseService db;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await deleteDatabase(p.join(await getDatabasesPath(), 'tourist_safety.db'));
    db = DatabaseService();
  });

  Future<void> zone(String id, String? expires) => db.saveGeofence(
      id: id, title: id, latitude: 18.5, longitude: 73.8, radius: 500, severityScore: 0.5,
      riskLevel: 'medium', category: 'crime', city: 'Pune', expiresAt: expires);

  test('a danger zone shows until its expiry time, however the server wrote the time', () async {
    final now = DateTime.now().toUtc();
    final later = now.add(const Duration(minutes: 30));
    final earlier = now.subtract(const Duration(minutes: 30));
    String naive(DateTime t) => t.toIso8601String().replaceFirst('Z', ''); // the server's UTC, unmarked
    await zone('utc-later', later.toIso8601String()); // ...Z
    await zone('naive-later', naive(later));
    await zone('spaced-later', naive(later).replaceFirst('T', ' '));
    await zone('offset-later', '${naive(later.add(const Duration(hours: 5, minutes: 30)))}+05:30');
    await zone('no-expiry', null);
    await zone('utc-earlier', earlier.toIso8601String());
    await zone('naive-earlier', naive(earlier));

    const showing = {'utc-later', 'naive-later', 'spaced-later', 'offset-later', 'no-expiry'};
    expect({for (final r in await db.getAllGeofences()) r['id']}, showing);
    expect({for (final r in await db.getGeofencesByCities(['pune'])) r['id']}, showing);

    await db.clearExpiredGeofences();
    await db.clearExpiredGeofences(); // nothing more to clear
    final kept = {for (final r in await (await db.database).query('geofences')) r['id']};
    expect(kept, showing, reason: 'only the ended zones are removed');
  });
}
