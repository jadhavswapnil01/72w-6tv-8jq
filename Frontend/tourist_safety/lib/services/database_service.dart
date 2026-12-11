// lib/services/database_service.dart
import '../core/storage/secure_token_store.dart';
import '../core/time/server_time.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'dart:convert';
import 'package:tourist_safety/models/user_model.dart';
// import 'dart:convert';
// import 'package:sqflite/sqflite.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_wipe.dart';
import 'package:tourist_safety/models/group_model.dart';
class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  static Database? _database;
  static Future<Database>? _opening;

  final _geofenceChanges = StreamController<void>.broadcast();

  /// Fires after the cached geofences change (saved, deleted or cleared).
  Stream<void> get geofenceChanges => _geofenceChanges.stream;

  Future<Database> get database async {
    final open = _database;
    if (open != null) return open;
    return _opening ??= _initDB().then((db) {
      _database = db;
      unawaited(clearExpiredGeofences());
      return db;
    }).whenComplete(() => _opening = null);
  }

  // NEW: Add clear methods for data sync


  Future<Database> _initDB() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'tourist_safety.db');

        return await openDatabase(
      path,
      version: 4, // 3 -> 4: wipe disabled KYC document fields
      onCreate: _createDB,
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _migrateToVersion2(db);
        if (oldVersion < 3) await _migrateToVersion3(db);
        if (oldVersion < 4) await _migrateToVersion4(db);
      },
    );
  }

  Future<void> _createDB(Database db, int version) async {
    // User profile table
    await db.execute('''
      CREATE TABLE user_profile (
        id TEXT PRIMARY KEY,
        full_name TEXT,
        email TEXT,
        phone_number TEXT,
        profile_image_path TEXT,
        gender TEXT,
        age_group TEXT,
        tour_type TEXT,
        nationality TEXT,
        document_type TEXT,
        document_number TEXT,
        document_image_path TEXT,
        ble_hash TEXT,
        is_verified INTEGER DEFAULT 0,
        created_at TEXT,
        updated_at TEXT
      )
    ''');

    await db.execute('''
  CREATE TABLE geofences (
    id TEXT PRIMARY KEY,
    title TEXT,
    description TEXT,
    latitude REAL,
    longitude REAL,
    radius INTEGER,
    severity_score REAL,
    risk_level TEXT,
    category TEXT,
    city TEXT,
    reasoning TEXT,
    created_at TEXT,
    expires_at TEXT,
    cached_at TEXT
  )
''');

    // Authentication tokens table
    await db.execute('''
      CREATE TABLE auth_tokens (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        token_id TEXT UNIQUE,
        access_token TEXT,
        token_type TEXT,
        expires_in INTEGER,
        created_at TEXT
      )
    ''');

    // Itinerary destinations table
  await db.execute('''
  CREATE TABLE itinerary_destinations (
    id TEXT PRIMARY KEY,
    user_id TEXT,
    name TEXT,
    latitude REAL,
    longitude REAL,
    date_range_start TEXT,
    date_range_end TEXT,
    city TEXT,
    place_id TEXT,
    is_ai_suggestion INTEGER DEFAULT 0,
    order_index INTEGER,
    safety_score INTEGER,
    safety_category TEXT,
    safety_emoji TEXT,
    current_aqi INTEGER,
    current_temperature REAL,
    created_at TEXT,
    FOREIGN KEY (user_id) REFERENCES user_profile (id)
  )
''');


    // Emergency contacts table
    await db.execute('''
      CREATE TABLE emergency_contacts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT,
        name TEXT,
        phone_number TEXT,
        relationship TEXT,
        priority INTEGER DEFAULT 1,
        created_at TEXT,
        FOREIGN KEY (user_id) REFERENCES user_profile (id)
      )
    ''');

    // Medical conditions table
    await db.execute('''
      CREATE TABLE medical_conditions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT,
        condition_name TEXT,
        is_custom INTEGER DEFAULT 0,
        created_at TEXT,
        FOREIGN KEY (user_id) REFERENCES user_profile (id)
      )
    ''');

    // App settings table
    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT,
        updated_at TEXT
      )
    ''');

  await db.execute('''
    CREATE TABLE groups (
      group_id TEXT PRIMARY KEY,
      name TEXT,
      owner_id TEXT,
      owner_name TEXT,
      visibility TEXT,
      member_count INTEGER,
      settings TEXT,
      created_at INTEGER,
      expires_at INTEGER,
      my_role TEXT,
      photo_version INTEGER,
      updated_at TEXT
    )
  ''');

  // Group members table
  await db.execute('''
    CREATE TABLE group_members (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      group_id TEXT,
      tourist_id TEXT,
      name TEXT,
      role TEXT,
      joined_at INTEGER,
      is_me INTEGER DEFAULT 0,
      is_online INTEGER DEFAULT 0,
      updated_at TEXT,
      FOREIGN KEY (group_id) REFERENCES groups (group_id) ON DELETE CASCADE,
      UNIQUE(group_id, tourist_id)
    )
  ''');

  // Live tracking sessions table
  await db.execute('''
    CREATE TABLE live_sessions (
      session_id TEXT PRIMARY KEY,
      tourist_id TEXT,
      group_id TEXT,
      sampling_rate_seconds INTEGER,
      shared_with TEXT,
      status TEXT,
      start_ts INTEGER,
      end_ts INTEGER,
      created_at TEXT,
      updated_at TEXT
    )
  ''');

  // Location samples table for breadcrumbs
  await db.execute('''
    CREATE TABLE location_samples (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      session_id TEXT,
      tourist_id TEXT,
      timestamp INTEGER,
      lat REAL,
      lon REAL,
      accuracy REAL,
      battery_level INTEGER,
      created_at INTEGER,
      FOREIGN KEY (session_id) REFERENCES live_sessions (session_id) ON DELETE CASCADE
    )
  ''');

  // Group invites cache table
  await db.execute('''
    CREATE TABLE group_invites (
      invite_token TEXT PRIMARY KEY,
      group_id TEXT,
      group_name TEXT,
      issued_by TEXT,
      expires_at INTEGER,
      created_at TEXT,
      FOREIGN KEY (group_id) REFERENCES groups (group_id) ON DELETE CASCADE
    )
  ''');

  // Alerts table (for SOS and group alerts)
  await db.execute('''
    CREATE TABLE alerts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      alert_id INTEGER,
      tourist_id TEXT,
      alert_type TEXT,
      severity TEXT,
      title TEXT,
      description TEXT,
      status TEXT,
      location_lat REAL,
      location_lon REAL,
      live_session_id TEXT,
      extra_data TEXT,
      created_at INTEGER,
      acknowledged_at INTEGER,
      resolved_at INTEGER,
      updated_at TEXT
    )
  ''');

  // Evidence table (for SOS evidence)
  await db.execute('''
    CREATE TABLE evidence (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      evidence_id TEXT,
      alert_id INTEGER,
      media_type TEXT,
      storage_path TEXT,
      sha256_hash TEXT,
      file_size INTEGER,
      duration_seconds INTEGER,
      tx_hash TEXT,
      uploaded INTEGER DEFAULT 0,
      created_at INTEGER,
      updated_at TEXT,
      FOREIGN KEY (alert_id) REFERENCES alerts (alert_id) ON DELETE CASCADE
    )
  ''');
      await _createSyncTables(db);
  }


  /// Save geofence to local cache
Future<void> saveGeofence({
  required String id,
  required String title,
  String? description,
  required double latitude,
  required double longitude,
  required int radius,
  required double severityScore,
  required String riskLevel,
  required String category,
  String? city,
  String? reasoning,
  String? createdAt,
  String? expiresAt,
}) async {
  final db = await database;
  
  await db.insert(
    'geofences',
    {
      'id': id,
      'title': title,
      'description': description,
      'latitude': latitude,
      'longitude': longitude,
      'radius': radius,
      'severity_score': severityScore,
      'risk_level': riskLevel,
      'category': category,
      'city': city,
      'reasoning': reasoning,
      'created_at': createdAt ?? DateTime.now().toIso8601String(),
      'expires_at': expiresAt,
      'cached_at': DateTime.now().toIso8601String(),
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
  _geofenceChanges.add(null);
}

/// Get all cached geofences
Future<List<Map<String, dynamic>>> getAllGeofences() async {
  final db = await database;
  
  final results = await db.query('geofences', orderBy: 'severity_score DESC, created_at DESC');
  return _inForce(results);
}

/// Get geofences by cities
Future<List<Map<String, dynamic>>> getGeofencesByCities(List<String> cities) async {
  if (cities.isEmpty) return [];
  
  final db = await database;

  // Normalize cities to lowercase
  final normalizedCities = cities.map((c) => c.toLowerCase()).toList();
  
  final placeholders = List.filled(cities.length, '?').join(',');
  
  final results = await db.query(
    'geofences',
    where: 'LOWER(city) IN ($placeholders)',
    whereArgs: normalizedCities,
    orderBy: 'severity_score DESC, created_at DESC',
  );
  return _inForce(results);
}

/// Delete geofence
Future<void> deleteGeofence(String id) async {
  final db = await database;
  await db.delete(
    'geofences',
    where: 'id = ?',
    whereArgs: [id],
  );
  _geofenceChanges.add(null);
}

/// Clear all geofences
Future<void> clearAllGeofences() async {
  final db = await database;
  await db.delete('geofences');
  _geofenceChanges.add(null);
}

/// Clear expired geofences
Future<void> clearExpiredGeofences() async {
  final db = await database;
  final rows = await db.query('geofences', columns: ['id', 'expires_at'], where: 'expires_at IS NOT NULL');
  final ended = [for (final r in rows) if (!_inForceAt(r, DateTime.now())) r['id']];
  if (ended.isEmpty) return;
  await db.delete('geofences', where: 'id IN (${List.filled(ended.length, '?').join(',')})', whereArgs: ended);
  _geofenceChanges.add(null);
}

  /// Replaces all server-sourced geofences atomically in a single transaction,
  /// preserving locally generated `authority*` alerts.
  Future<void> replaceServerGeofences(List<Map<String, dynamic>> zones) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      await txn.delete(
        'geofences',
        where: "category NOT LIKE 'authority%'",
      );
      final batch = txn.batch();
      for (final data in zones) {
        final id = data['id']?.toString();
        if (id == null || id.isEmpty) continue;
        batch.insert(
          'geofences',
          {
            'id': id,
            'title': data['title'],
            'description': data['description'],
            'latitude': (data['lat'] as num?)?.toDouble() ??
                (data['latitude'] as num?)?.toDouble() ??
                0.0,
            'longitude': (data['lng'] as num?)?.toDouble() ??
                (data['longitude'] as num?)?.toDouble() ??
                0.0,
            'radius': (data['radius'] as num?)?.toInt() ?? 100,
            'severity_score':
                (data['severity_score'] as num?)?.toDouble() ?? 0.0,
            'risk_level': data['risk_level'] ?? 'MEDIUM',
            'category': data['category'] ?? 'unknown',
            'city': data['city'],
            'reasoning': data['reasoning'],
            'created_at': data['created_at'],
            'expires_at': data['expires_at'],
            'cached_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
    _geofenceChanges.add(null);
  }

  /// Geofences whose boundary comes within [radiusKm] of ([lat], [lon]).
  Future<List<Map<String, dynamic>>> getGeofencesNear(
    double lat,
    double lon, {
    double radiusKm = 25,
    bool includeExpired = false,
  }) async {
    final all = await getAllGeofences();
    final filtered = includeExpired ? all : _inForce(all);
    return filtered.where((z) {
      final zLat = (z['latitude'] as num?)?.toDouble();
      final zLon = (z['longitude'] as num?)?.toDouble();
      if (zLat == null || zLon == null) return false;
      final zRadiusKm = ((z['radius'] as num?)?.toDouble() ?? 100.0) / 1000.0;
      return _edgeKm(lat, lon, zLat, zLon) - zRadiusKm <= radiusKm;
    }).toList();
  }

  static double _edgeKm(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  /// Deletes cached zones the server no longer has. Call it ONLY after a successful fetch.
  /// Authority alerts are left alone here (see [reconcileAuthorityAlerts]). Rows cached after
  /// [fetchStartedAt] (a live event that arrived meanwhile) are kept. With [cities], only
  /// those cities' rows are considered. Returns how many were deleted.
  Future<int> reconcileGeofences(
    Iterable<String> serverIds, {
    Iterable<String>? cities,
    required DateTime fetchStartedAt,
  }) async {
    final args = <Object?>[];
    final where = StringBuffer("category NOT LIKE 'authority%'");
    if (cities != null) {
      final c = cities.map((e) => e.toLowerCase()).toList();
      if (c.isEmpty) return 0;
      where.write(' AND LOWER(city) IN (${List.filled(c.length, '?').join(',')})');
      args.addAll(c);
    }
    return _dropAbsent(where.toString(), args, serverIds.map((e) => '$e').toSet(), fetchStartedAt);
  }

  /// Deletes cached authority alerts that are not in [activeIds] (the server's list of alerts in
  /// force). Fixes ghost danger zones left by a missed `authority_alert_deleted` event.
  Future<int> reconcileAuthorityAlerts(Set<String> activeIds, {required DateTime fetchStartedAt}) =>
      _dropAbsent("category LIKE 'authority%'", const [], activeIds, fetchStartedAt);

  Future<int> _dropAbsent(String where, List<Object?> args, Set<String> keep, DateTime startedAt) async {
    final db = await database;
    final rows = await db.query(
      'geofences',
      columns: ['id'],
      where: '$where AND (cached_at IS NULL OR cached_at < ?)',
      whereArgs: [...args, startedAt.toIso8601String()],
    );
    final stale = [for (final r in rows) if (!keep.contains('${r['id']}')) '${r['id']}'];
    if (stale.isEmpty) return 0;
    for (var i = 0; i < stale.length; i += 500) {
      final part = stale.sublist(i, i + 500 > stale.length ? stale.length : i + 500);
      await db.delete('geofences', where: 'id IN (${List.filled(part.length, '?').join(',')})', whereArgs: part);
    }
    _geofenceChanges.add(null);
    return stale.length;
  }

  /// Remembers whose data is on this phone. True when it belonged to someone else and was wiped.
  /// Call before saving the new user's token (the wipe includes auth tokens).
  Future<String?> _verifiedProfileOtherThan(String userId) async {
    final db = await database;
    final rows = await db.query('user_profile',
        columns: ['id'], where: "id LIKE 'DTID-%' AND id != ?", whereArgs: [userId], limit: 1);
    return rows.isEmpty ? null : rows.first['id'] as String?;
  }

  Future<bool> bindCacheOwner(String userId) async {
    // Installs from before the owner was recorded have none: whoever's verified profile is on
    // the phone owns its data.
    final previous = await getSetting('cache_owner') ?? await _verifiedProfileOtherThan(userId);
    var wiped = false;
    if (previous != null && previous != userId) {
      await clearAllData();
      wiped = true;
    }
    await saveSetting('cache_owner', userId);
    return wiped;
  }

/// Saved zones still in force. Expiry is compared as a time, not as text: the server's times
/// may be UTC with or without a zone mark, or have a space for the T.
List<Map<String, dynamic>> _inForce(List<Map<String, dynamic>> rows) {
  final now = DateTime.now();
  return [for (final r in rows) if (_inForceAt(r, now)) r];
}

/// No expiry, or one that cannot be read, keeps the zone: showing a danger zone too long is
/// safer than hiding it early.
bool _inForceAt(Map<String, Object?> row, DateTime now) {
  final ends = parseServerTime(row['expires_at']);
  return ends == null || ends.isAfter(now);
}

/// Get geofence by ID
Future<Map<String, dynamic>?> getGeofenceById(String id) async {
  final db = await database;
  
  final results = await db.query(
    'geofences',
    where: 'id = ?',
    whereArgs: [id],
    limit: 1,
  );
  
  return results.isNotEmpty ? results.first : null;
}

  // Check if user has any destinations without dates
  Future<bool> hasDestinationsWithoutDates(String userId) async {
    final destinations = await getDestinations(userId);
    
    return destinations.any((dest) =>
      dest['date_range_start'] == null || dest['date_range_end'] == null
    );
  }

  // User Profile Operations
Future<void> saveUserProfile(UserModel user) async {
    final db = await database;

    // ✅ FIX 1: Generate valid ID if missing
    String userId = user.id ?? DateTime.now().millisecondsSinceEpoch.toString();
    
    // ✅ FIX 2: If we are saving a real DTID, delete any old "temporary" timestamp users
    // This prevents the "Ghost Profile" issue where the app uses the old ID
    // One phone keeps one account's profile: a row left by anyone else (a temporary id from
    // registration, or another account that used this phone) would be picked as "me" later.
    if (userId.startsWith('DTID-')) await _keepOnlyProfile(db, userId);

    // Generate BLE Hash
    String bleHash = user.bleHash ?? '';
    if (bleHash.isEmpty && userId.startsWith('DTID-')) {
      bleHash = userId.split('-').last;
      if (bleHash.length > 6) bleHash = bleHash.substring(0, 6);
      bleHash = bleHash.toUpperCase();
    }

    await db.insert(
      'user_profile',
      {
        'id': userId,
        'full_name': user.fullName,
        'email': user.email,
        'phone_number': user.phoneNumber,
        'profile_image_path': user.profileImagePath,
        'gender': user.gender,
        'age_group': user.ageGroup,
        'tour_type': user.tourType,
        'nationality': user.nationality,
        'is_verified': user.isVerified ? 1 : 0,
        'ble_hash': bleHash,
        'created_at': (user.createdAt ?? DateTime.now()).toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    profileChanges.value++;
  }

  /// Removes every profile but [userId]'s, with the contacts and conditions that hang off them.
  /// Cheap when there is nothing to remove (one indexed count).
  Future<void> _keepOnlyProfile(Database db, String userId) async {
    final others = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM user_profile WHERE id != ?', [userId]),
        ) ??
        0;
    if (others == 0) return;
    debugPrint('[profile] removing $others profile(s) of other accounts from this phone');
    await db.transaction((txn) async {
      await txn.delete('emergency_contacts', where: 'user_id != ?', whereArgs: [userId]);
      await txn.delete('medical_conditions', where: 'user_id != ?', whereArgs: [userId]);
      await txn.delete('user_profile', where: 'id != ?', whereArgs: [userId]);
    });
  }

  /// Bumped when the saved profile (or its photo) changes: screens showing the name reload it.
  static final ValueNotifier<int> profileChanges = ValueNotifier(0);

  Future<void> clearEmergencyContacts(String userId) async {
    final db = await database;
    await db.delete('emergency_contacts', where: 'user_id = ?', whereArgs: [userId]);
  }

  Future<void> clearMedicalConditions(String userId) async {
    final db = await database;
    await db.delete('medical_conditions', where: 'user_id = ?', whereArgs: [userId]);
  }

Future<UserModel?> getUserProfile() async {
    final db = await database;

    // The signed-in account's own row. Before 2026-12-11 a phone could hold two accounts' rows
    // (the owner check only started recording later), and "newest id" then picked the wrong
    // person: chat ran as them, so this user's own messages showed as someone else's.
    final signedIn = (await SecureTokenStore.instance.read())?.tokenId;
    var maps = <Map<String, dynamic>>[];
    if (signedIn != null) {
      maps = await db.query('user_profile', where: 'id = ?', whereArgs: [signedIn], limit: 1);
      if (maps.isNotEmpty) await _keepOnlyProfile(db, signedIn);
    }
    // Registration in progress (no session yet): verified (DTID) rows before temporary ones.
    if (maps.isEmpty) {
      maps = await db.query('user_profile', orderBy: 'is_verified DESC, id DESC', limit: 1);
    }

    if (maps.isNotEmpty) {
      final map = maps.first;
      return UserModel(
        id: map['id'],
        fullName: map['full_name'],
        email: map['email'],
        phoneNumber: map['phone_number'],
        profileImagePath: map['profile_image_path'],
        gender: map['gender'],
        ageGroup: map['age_group'],
        tourType: map['tour_type'],
        nationality: map['nationality'],
        documentType: map['document_type'],
        documentNumber: map['document_number'],
        documentImagePath: map['document_image_path'],
        isVerified: map['is_verified'] == 1,
        bleHash: map['ble_hash'],
        createdAt: map['created_at'] != null ? DateTime.parse(map['created_at']) : null,
      );
    }
    return null;
  }

  Future<void> updateUserProfile(UserModel user) async {
    final db = await database;
    await db.update(
      'user_profile',
      {
        'full_name': user.fullName,
        'email': user.email,
        'phone_number': user.phoneNumber,
        'profile_image_path': user.profileImagePath,
        'gender': user.gender,
        'age_group': user.ageGroup,
        'tour_type': user.tourType,
        'nationality': user.nationality,
        'is_verified': user.isVerified ? 1 : 0,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [user.id],
    );
  }

  // Auth Token Operations (secure storage; the SQLite table `auth_tokens` stays empty)
  Future<void> saveAuthToken({
    required String tokenId,
    required String accessToken,
    required String tokenType,
    required int expiresIn,
  }) async {
    final now = DateTime.now();
    await SecureTokenStore.instance.write(AuthTokenRecord(
      tokenId: tokenId,
      accessToken: accessToken,
      tokenType: tokenType,
      createdAt: now,
      expiresAt: now.add(Duration(seconds: expiresIn)),
    ));
    final db = await database;
    await db.delete('auth_tokens');
  }

  /// The stored session if it has not expired (an expired one is deleted), else null.
  Future<AuthTokenRecord?> currentTokenRecord() async {
    var rec = await SecureTokenStore.instance.read();
    rec ??= await _migrateLegacyToken();
    if (rec == null) return null;
    if (rec.isExpiredAt(DateTime.now())) {
      await SecureTokenStore.instance.clear();
      return null;
    }
    return rec;
  }

  Future<String?> getValidAuthToken() async => (await currentTokenRecord())?.accessToken;

  Future<AuthTokenRecord?> _migrateLegacyToken() async {
    final db = await database;
    final rows = await db.query('auth_tokens', orderBy: 'created_at DESC', limit: 1);
    if (rows.isEmpty) return null;
    final r = rows.first;
    await db.delete('auth_tokens'); // the plaintext copy never survives
    try {
      final created = DateTime.parse(r['created_at'] as String);
      final rec = AuthTokenRecord(
        tokenId: r['token_id'] as String,
        accessToken: r['access_token'] as String,
        tokenType: (r['token_type'] as String?) ?? 'bearer',
        createdAt: created,
        expiresAt: created.add(Duration(seconds: r['expires_in'] as int)),
      );
      if (rec.isExpiredAt(DateTime.now())) return null;
      await SecureTokenStore.instance.write(rec);
      return rec;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearAuthTokens() async {
    final db = await database;
    await db.delete('auth_tokens');
    await SecureTokenStore.instance.clear();
  }

  Future<DateTime?> getTokenCreatedAt() async => (await currentTokenRecord())?.createdAt;


  // Itinerary Operations
Future<void> saveDestination({
  required String id,
  required String userId,
  required String name,
  required double latitude,
  required double longitude,
  String? dateRangeStart,
  String? dateRangeEnd,
  String? city,
  String? placeId,
  bool isAiSuggestion = false,
  int orderIndex = 0,
  // NEW FIELDS for safety scores
  int? safetyScore,
  String? safetyCategory,
  String? safetyEmoji,
  int? currentAqi,
  double? currentTemperature,
}) async {
  final db = await database;
  await db.insert(
    'itinerary_destinations',
    {
      'id': id,
      'user_id': userId,
      'name': name,
      'latitude': latitude,
      'longitude': longitude,
      'date_range_start': dateRangeStart,
      'date_range_end': dateRangeEnd,
      'city': city,
      'place_id': placeId,
      'is_ai_suggestion': isAiSuggestion ? 1 : 0,
      'order_index': orderIndex,
      // NEW FIELDS
      'safety_score': safetyScore,
      'safety_category': safetyCategory,
      'safety_emoji': safetyEmoji,
      'current_aqi': currentAqi,
      'current_temperature': currentTemperature,
      'created_at': DateTime.now().toIso8601String(),
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _migrateToVersion2(Database db) async {

  await db.execute('''
      CREATE TABLE IF NOT EXISTS geofences (
        id TEXT PRIMARY KEY,
        title TEXT,
        description TEXT,
        latitude REAL,
        longitude REAL,
        radius INTEGER,
        severity_score REAL,
        risk_level TEXT,
        category TEXT,
        city TEXT,
        reasoning TEXT,
        created_at TEXT,
        expires_at TEXT,
        cached_at TEXT
      )
    ''');
    debugPrint('✅ Created geofences table during migration');
  // Check if columns already exist
  final tableInfo = await db.rawQuery('PRAGMA table_info(itinerary_destinations)');
  final columnNames = tableInfo.map((col) => col['name'] as String).toList();
  
  // Add new columns if they don't exist
  if (!columnNames.contains('safety_score')) {
    await db.execute('ALTER TABLE itinerary_destinations ADD COLUMN safety_score INTEGER');
    debugPrint('✅ Added safety_score column');
  }
  
  if (!columnNames.contains('safety_category')) {
    await db.execute('ALTER TABLE itinerary_destinations ADD COLUMN safety_category TEXT');
    debugPrint('✅ Added safety_category column');
  }
  
  if (!columnNames.contains('safety_emoji')) {
    await db.execute('ALTER TABLE itinerary_destinations ADD COLUMN safety_emoji TEXT');
    debugPrint('✅ Added safety_emoji column');
  }
  
  if (!columnNames.contains('current_aqi')) {
    await db.execute('ALTER TABLE itinerary_destinations ADD COLUMN current_aqi INTEGER');
    debugPrint('✅ Added current_aqi column');
  }
  
  if (!columnNames.contains('current_temperature')) {
    await db.execute('ALTER TABLE itinerary_destinations ADD COLUMN current_temperature REAL');
    debugPrint('✅ Added current_temperature column');
  }
}

  Future<void> _createSyncTables(DatabaseExecutor db) async {
    // Groups the user left/deleted: hidden everywhere until the server confirms they are gone.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS group_tombstones (
        group_id TEXT PRIMARY KEY,
        reason TEXT,
        created_at INTEGER
      )
    ''');
    // Things to send to the server when there is a way through (see PendingOps).
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pending_ops (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        kind TEXT NOT NULL,
        op_key TEXT NOT NULL,
        payload TEXT,
        attempts INTEGER NOT NULL DEFAULT 0,
        next_at INTEGER NOT NULL DEFAULT 0,
        rev INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER,
        UNIQUE(kind, op_key)
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_pending_due ON pending_ops (next_at)');
  }

  Future<void> _migrateToVersion3(Database db) async {
    final cols = await db.rawQuery('PRAGMA table_info(groups)');
    if (!cols.any((c) => c['name'] == 'photo_version')) {
      await db.execute('ALTER TABLE groups ADD COLUMN photo_version INTEGER');
    }
    await _createSyncTables(db);
    debugPrint('✅ Migrated to v3 (tombstones, pending ops, photo_version)');
  }

  Future<void> _migrateToVersion4(Database db) async {
    final rows = await db.query('user_profile', columns: ['document_image_path']);
    for (final r in rows) {
      final path = r['document_image_path'] as String?;
      if (path == null || path.isEmpty) continue;
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    await db.update('user_profile', {
      'document_type': null,
      'document_number': null,
      'document_image_path': null,
    });
  }

Future<List<Map<String, dynamic>>> getDestinations(String userId) async {
  final db = await database;
  final maps = await db.query(
    'itinerary_destinations',
    where: 'user_id = ?',
    whereArgs: [userId],
    orderBy: 'order_index ASC',
  );
  
  // --- START OF FIX ---
  // Post-process the results to convert int (0 or 1) back to bool.
  return maps.map((map) {
    final newMap = Map<String, dynamic>.from(map);
    if (newMap.containsKey('is_ai_suggestion') && newMap['is_ai_suggestion'] != null) {
      newMap['is_ai_suggestion'] = newMap['is_ai_suggestion'] == 1;
    }
    return newMap;
  }).toList();
  // --- END OF FIX ---
}

  Future<void> deleteDestination(String id) async {
    final db = await database;
    await db.delete('itinerary_destinations', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearDestinations(String userId) async {
    final db = await database;
    await db.delete('itinerary_destinations', where: 'user_id = ?', whereArgs: [userId]);
  }

  /// Atomically replaces all cached itinerary destinations for [userId].
  static const _destinationColumns = {
    'id', 'name', 'latitude', 'longitude', 'date_range_start', 'date_range_end', 'city', 'place_id',
    'is_ai_suggestion', 'order_index', 'safety_score', 'safety_category', 'safety_emoji', 'current_aqi',
    'current_temperature', 'created_at',
  };

  Future<void> replaceDestinations(
    String userId,
    List<Map<String, dynamic>> rows,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'itinerary_destinations',
        where: 'user_id = ?',
        whereArgs: [userId],
      );
      final batch = txn.batch();
      for (var i = 0; i < rows.length; i++) {
        // The server sends more than the table keeps (calculated_at, ...): an unknown column fails the whole
        // sync, so only the table's columns go in, and SQLite gets 0/1 for booleans.
        final row = <String, Object?>{
          for (final e in rows[i].entries)
            if (_destinationColumns.contains(e.key)) e.key: e.value is bool ? ((e.value as bool) ? 1 : 0) : e.value,
        };
        batch.insert(
          'itinerary_destinations',
          {...row, 'order_index': row['order_index'] ?? i, 'user_id': userId},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  // Emergency Contacts Operations
  Future<void> saveEmergencyContact({
    required String userId,
    required String name,
    required String phoneNumber,
    required String relationship,
    int priority = 1,
  }) async {
    final db = await database;
    await db.insert('emergency_contacts', {
      'user_id': userId,
      'name': name,
      'phone_number': phoneNumber,
      'relationship': relationship,
      'priority': priority,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getEmergencyContacts(String userId) async {
    final db = await database;
    return await db.query(
      'emergency_contacts',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'priority ASC',
    );
  }

  // Medical Conditions Operations
  Future<void> saveMedicalCondition({
    required String userId,
    required String conditionName,
    bool isCustom = false,
  }) async {
    final db = await database;
    await db.insert('medical_conditions', {
      'user_id': userId,
      'condition_name': conditionName,
      'is_custom': isCustom ? 1 : 0,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getMedicalConditions(String userId) async {
    final db = await database;
    return await db.query(
      'medical_conditions',
      where: 'user_id = ?',
      whereArgs: [userId],
    );
  }

  // Settings Operations
  Future<void> saveSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_settings',
      {
        'key': key,
        'value': value,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getSetting(String key) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    
    if (maps.isNotEmpty) {
      return maps.first['value'];
    }
    return null;
  }

  // Utility methods
  /// Deletes every row of every table, then compacts the file so deleted pages are not left behind.
  Future<void> clearAllData() async {
    final db = await database;
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'android_%'",
    );
    await db.transaction((txn) async {
      for (final t in tables) {
        await txn.execute('DELETE FROM "${t['name']}"');
      }
    });
    await db.execute('VACUUM');
    await SecureTokenStore.instance.clear();
    _geofenceChanges.add(null);
    await wipeAssistantData();
  }
}

extension GroupDatabaseOperations on DatabaseService {
  
  // Groups Operations
    Future<void> saveGroup(GroupModel group) async {
    if (await isTombstoned(group.groupId)) return;
    final db = await database;
    await db.insert(
      'groups',
      group.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

    Future<List<GroupModel>> getAllGroups() async {
    final db = await database;
    final maps = await db.rawQuery(
      'SELECT * FROM groups WHERE group_id NOT IN (SELECT group_id FROM group_tombstones) ORDER BY created_at DESC',
    );
    return [for (final m in maps) GroupModel.fromDbMap(m)];
  }

    Future<GroupModel?> getGroupById(String groupId) async {
    final db = await database;
    final maps = await db.rawQuery(
      'SELECT * FROM groups WHERE group_id = ? '
      'AND group_id NOT IN (SELECT group_id FROM group_tombstones) LIMIT 1',
      [groupId],
    );
    return maps.isEmpty ? null : GroupModel.fromDbMap(maps.first);
  }

    Future<void> deleteGroup(String groupId) => deleteGroupData(groupId);

  Future<void> updateGroup(GroupModel group) async {
    final db = await database;
    await db.update(
      'groups',
      group.toDbMap(),
      where: 'group_id = ?',
      whereArgs: [group.groupId],
    );
  }

  // Group Members Operations
  Future<void> saveGroupMembers(String groupId, List<GroupMemberModel> members) async {
    if (await isTombstoned(groupId)) return;
    final db = await database;
    
    // Clear existing members for this group
    await db.delete(
      'group_members',
      where: 'group_id = ?',
      whereArgs: [groupId],
    );
    
    // Insert new members
    for (final member in members) {
      await db.insert(
        'group_members',
        member.toDbMap(groupId),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

    // --- Tombstones: groups the user left/deleted, hidden until the server confirms ---
  Future<void> addTombstone(String groupId, String reason) async {
    final db = await database;
    await db.insert(
      'group_tombstones',
      {'group_id': groupId, 'reason': reason, 'created_at': DateTime.now().millisecondsSinceEpoch},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeTombstone(String groupId) async {
    final db = await database;
    await db.delete('group_tombstones', where: 'group_id = ?', whereArgs: [groupId]);
  }

  /// Group id -> when it was hidden (ms).
  Future<Map<String, int>> tombstones() async {
    final db = await database;
    final rows = await db.query('group_tombstones');
    return {for (final r in rows) r['group_id']! as String: (r['created_at'] as num?)?.toInt() ?? 0};
  }

  Future<Set<String>> tombstoneIds() async => (await tombstones()).keys.toSet();

  Future<bool> isTombstoned(String groupId) async {
    final db = await database;
    final rows = await db.query('group_tombstones',
        columns: ['group_id'], where: 'group_id = ?', whereArgs: [groupId], limit: 1);
    return rows.isNotEmpty;
  }

  Future<Set<String>> savedGroupIds() async {
    final db = await database;
    final rows = await db.query('groups', columns: ['group_id']);
    return {for (final r in rows) r['group_id']! as String};
  }

  /// A group's row, members and cached invites (no foreign-key cascade is relied on).
  Future<void> deleteGroupData(String groupId) async {
    final db = await database;
    await db.transaction((tx) async {
      for (final table in const ['group_members', 'group_invites', 'groups']) {
        await tx.delete(table, where: 'group_id = ?', whereArgs: [groupId]);
      }
    });
  }

  Future<List<GroupMemberModel>> getGroupMembers(String groupId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'group_members',
      where: 'group_id = ?',
      whereArgs: [groupId],
      orderBy: 'joined_at ASC',
    );
    
    return List.generate(maps.length, (i) {
      return GroupMemberModel.fromDbMap(maps[i]);
    });
  }

  Future<void> updateMemberOnlineStatus(String groupId, String touristId, bool isOnline) async {
    final db = await database;
    await db.update(
      'group_members',
      {
        'is_online': isOnline ? 1 : 0,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'group_id = ? AND tourist_id = ?',
      whereArgs: [groupId, touristId],
    );
  }

  // Live Sessions Operations
  Future<void> saveLiveSession(LiveSessionModel session) async {
    final db = await database;
    await db.insert(
      'live_sessions',
      {
        'session_id': session.sessionId,
        'tourist_id': session.touristId,
        'sampling_rate_seconds': session.samplingRateSeconds,
        'shared_with': json.encode(session.sharedWith),
        'status': session.status,
        'start_ts': session.startTs,
        'end_ts': session.endTs,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<LiveSessionModel?> getActiveLiveSession(String touristId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'live_sessions',
      where: 'tourist_id = ? AND status = ?',
      whereArgs: [touristId, 'ACTIVE'],
      limit: 1,
      orderBy: 'start_ts DESC',
    );
    
    if (maps.isNotEmpty) {
      final map = maps.first;
      return LiveSessionModel(
        sessionId: map['session_id'],
        touristId: map['tourist_id'],
        samplingRateSeconds: map['sampling_rate_seconds'],
        sharedWith: json.decode(map['shared_with'] ?? '{}'),
        status: map['status'],
        startTs: map['start_ts'],
        endTs: map['end_ts'],
      );
    }
    return null;
  }

  Future<void> endLiveSession(String sessionId) async {
    final db = await database;
    await db.update(
      'live_sessions',
      {
        'status': 'ENDED',
        'end_ts': DateTime.now().millisecondsSinceEpoch,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
  }

  // Location Samples Operations
  Future<void> saveLocationSample({
    required String sessionId,
    required String touristId,
    required int timestamp,
    required double lat,
    required double lon,
    double? accuracy,
    int? batteryLevel,
  }) async {
    final db = await database;
    await db.insert(
      'location_samples',
      {
        'session_id': sessionId,
        'tourist_id': touristId,
        'timestamp': timestamp,
        'lat': lat,
        'lon': lon,
        'accuracy': accuracy,
        'battery_level': batteryLevel,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
    );
  }

  Future<List<Map<String, dynamic>>> getLocationSamples(String sessionId, {int? limit}) async {
    final db = await database;
    return await db.query(
      'location_samples',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'timestamp DESC',
      limit: limit,
    );
  }

  /// Prunes old location samples so the table stays bounded over long trips.
  Future<void> pruneLocationSamples({
    Duration maxAge = const Duration(days: 7),
    int maxRowsPerSession = 2000,
  }) async {
    final db = await database;
    final cutoffMs = DateTime.now().subtract(maxAge).millisecondsSinceEpoch;
    await db.delete(
      'location_samples',
      where: 'timestamp < ?',
      whereArgs: [cutoffMs],
    );
    final sessions = await db.rawQuery(
      'SELECT session_id, COUNT(*) AS cnt FROM location_samples GROUP BY session_id HAVING cnt > ?',
      [maxRowsPerSession],
    );
    for (final s in sessions) {
      final sid = s['session_id'] as String?;
      if (sid == null) continue;
      await db.rawDelete(
        '''
        DELETE FROM location_samples
        WHERE session_id = ?
          AND id NOT IN (
            SELECT id FROM location_samples
            WHERE session_id = ?
            ORDER BY timestamp DESC
            LIMIT ?
          )
        ''',
        [sid, sid, maxRowsPerSession],
      );
    }
  }

  // Group Invites Cache Operations
  Future<void> saveGroupInvite({
    required String inviteToken,
    required String groupId,
    required String groupName,
    required String issuedBy,
    required int expiresAt,
  }) async {
    final db = await database;
    await db.insert(
      'group_invites',
      {
        'invite_token': inviteToken,
        'group_id': groupId,
        'group_name': groupName,
        'issued_by': issuedBy,
        'expires_at': expiresAt,
        'created_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>?> getGroupInviteByToken(String inviteToken) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'group_invites',
      where: 'invite_token = ?',
      whereArgs: [inviteToken],
      limit: 1,
    );
    
    return maps.isNotEmpty ? maps.first : null;
  }

  Future<void> deleteExpiredInvites() async {
    final db = await database;
    final currentTime = DateTime.now().millisecondsSinceEpoch;
    await db.delete(
      'group_invites',
      where: 'expires_at < ?',
      whereArgs: [currentTime],
    );
  }

  // Cleanup Operations
  Future<void> clearGroupData() async {
    final db = await database;
    await db.delete('groups');
    await db.delete('group_members');
    await db.delete('live_sessions');
    await db.delete('location_samples');
    await db.delete('group_invites');
  }

  // Future<void> clearExpiredSessions() async {
  //   final db = await database;
  //   final oneDayAgo = DateTime.now().subtract(const Duration(days: 8)).millisecondsSinceEpoch;
    
  //   // End sessions older than 24 hours
  //   await db.update(
  //     'live_sessions',
  //     {
  //       'status': 'ENDED',
  //       'end_ts': DateTime.now().millisecondsSinceEpoch,
  //       'updated_at': DateTime.now().toIso8601String(),
  //     },
  //     where: 'status = ? AND start_ts < ?',
  //     whereArgs: ['ACTIVE', oneDayAgo],
  //   );
  // }

  // Statistics and Analytics
  Future<Map<String, int>> getGroupStats() async {
    final db = await database;
    
    final totalGroups = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM groups')
    ) ?? 0;
    
    final activeGroups = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COUNT(*) FROM groups WHERE expires_at IS NULL OR expires_at > ?',
        [DateTime.now().millisecondsSinceEpoch]
      )
    ) ?? 0;
    
    final activeSessions = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM live_sessions WHERE status = ?', ['ACTIVE'])
    ) ?? 0;
    
    return {
      'total_groups': totalGroups,
      'active_groups': activeGroups,
      'active_sessions': activeSessions,
    };
  }
}