import 'package:flutter/foundation.dart';

import '../../../services/database_service.dart';

/// What the phone itself knows about the traveller, for answers written on the phone. It never
/// leaves the device through this class; the online path builds its own, narrower payload from the
/// same rows (see `OnlineAssistant`).
@immutable
class UserContext {
  const UserContext({
    this.firstName,
    this.conditions = const [],
    this.trip = const [],
    this.tripPlaces = const [],
    this.contacts = const [],
  });

  static const empty = UserContext();

  final String? firstName;
  final List<String> conditions;

  /// Current and upcoming stops, each like "Jaipur (5 Dec to 8 Dec)".
  final List<String> trip;

  /// Names and cities of stops starting within a month (or under way), for choosing city guides.
  final List<String> tripPlaces;
  final List<({String name, String relationship, String phone})> contacts;

  bool get isEmpty => conditions.isEmpty && trip.isEmpty && contacts.isEmpty;

  /// The notes for the model's instructions, at most about [maxChars] characters. Health and trip
  /// are always useful ("is it safe to eat street food?", "what about tomorrow?"); contacts only
  /// when the question is about them.
  String? notes({required bool includeContacts, int maxChars = 600}) {
    if (isEmpty) return null;
    final parts = <String>[];
    if (firstName != null && firstName!.isNotEmpty)
      parts.add('Traveller: $firstName.');
    if (conditions.isNotEmpty)
      parts.add(
        'Health conditions to keep in mind: ${conditions.take(5).join(', ')}.',
      );
    if (trip.isNotEmpty) parts.add('Trip: ${trip.take(3).join('; ')}.');
    if (includeContacts && contacts.isNotEmpty) {
      parts.add(
        'Emergency contacts: ${contacts.take(3).map((c) => '${c.name} (${c.relationship}) ${c.phone}').join('; ')}.',
      );
    }
    var out = parts.join(' ');
    if (out.length > maxChars)
      out = '${out.substring(0, maxChars - 1).trimRight()}…';
    return out;
  }
}

final _contactIntent = RegExp(
  r'\b(my (emergency )?contacts?|call (my|mom|mum|dad|family|home)|tell (my|them)|notify|family|emergency contact)\b',
  caseSensitive: false,
);

/// Whether [question] is about the traveller's emergency contacts.
bool asksAboutContacts(String question) => _contactIntent.hasMatch(question);

/// Reads the traveller's profile, trip, health conditions and contacts from the phone's database.
class UserContextService {
  UserContextService({DatabaseService? db, DateTime Function()? now})
    : _db = db ?? DatabaseService(),
      _now = now ?? DateTime.now;

  static final instance = UserContextService();

  final DatabaseService _db;
  final DateTime Function() _now;

  Future<UserContext> load() async {
    try {
      final profile = await _db.getUserProfile();
      final id = profile?.id;
      if (id == null) return UserContext.empty;
      final conditions = [
        for (final c in await _db.getMedicalConditions(id))
          if ('${c['condition_name'] ?? ''}'.trim().isNotEmpty)
            '${c['condition_name']}'.trim(),
      ];
      final contacts = [
        for (final c in await _db.getEmergencyContacts(id))
          (
            name: '${c['name'] ?? ''}',
            relationship: '${c['relationship'] ?? ''}',
            phone: '${c['phone_number'] ?? ''}',
          ),
      ];
      final stops = await _db.getDestinations(id);
      return UserContext(
        firstName: profile?.fullName?.trim().split(RegExp(r'\s+')).first,
        conditions: conditions,
        trip: tripLines(stops, _now()),
        tripPlaces: tripPlacesOf(stops, _now()),
        contacts: contacts,
      );
    } catch (e) {
      debugPrint('[assistant] user context unavailable: $e');
      return UserContext.empty;
    }
  }

  /// Stops that have not ended, with coordinates and dates, for fetching city guides ahead of the
  /// trip: `{name, lat, lng, start, end}`. Stops without coordinates are left out.
  Future<List<Map<String, Object?>>> tripStops() async {
    try {
      final profile = await _db.getUserProfile();
      final id = profile?.id;
      if (id == null) return const [];
      return [
        for (final r in upcomingStops(await _db.getDestinations(id), _now()))
          if (r['latitude'] case final num lat)
            if (r['longitude'] case final num lng)
              if (lat != 0 || lng != 0)
                {
                  'name': '${r['city'] ?? r['name'] ?? ''}'.trim(),
                  'lat': lat.toDouble(),
                  'lng': lng.toDouble(),
                  'start': r['date_range_start']?.toString(),
                  'end': r['date_range_end']?.toString(),
                },
      ];
    } catch (e) {
      debugPrint('[assistant] trip stops unavailable: $e');
      return const [];
    }
  }

  /// The next stop: its name and city, for suggestions.
  Future<String?> nextStop() async {
    final c = await load();
    return c.trip.isEmpty ? null : c.trip.first.split(' (').first;
  }
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _day(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// Stops that have not ended yet, in their saved order. Stops without dates are kept.
List<Map<String, dynamic>> upcomingStops(
  List<Map<String, dynamic>> rows,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);
  return [
    for (final r in rows)
      if ('${r['name'] ?? r['city'] ?? ''}'.trim().isNotEmpty &&
          !_ended(r, today))
        r,
  ];
}

bool _ended(Map<String, dynamic> r, DateTime today) {
  final end = DateTime.tryParse('${r['date_range_end'] ?? ''}');
  return end != null && DateTime(end.year, end.month, end.day).isBefore(today);
}

/// [upcomingStops] as short text, like "Jaipur (5 Dec to 8 Dec)".
List<String> tripLines(List<Map<String, dynamic>> rows, DateTime now) {
  return [
    for (final r in upcomingStops(rows, now))
      () {
        final name = '${r['name'] ?? r['city'] ?? ''}'.trim();
        final start = DateTime.tryParse('${r['date_range_start'] ?? ''}');
        final end = DateTime.tryParse('${r['date_range_end'] ?? ''}');
        return start != null && end != null
            ? '$name (${_day(start)} to ${_day(end)})'
            : name;
      }(),
  ];
}

/// Place names of stops that are under way or start within [days], for matching city guides.
List<String> tripPlacesOf(
  List<Map<String, dynamic>> rows,
  DateTime now, {
  int days = 30,
}) {
  final horizon = now.add(Duration(days: days));
  final out = <String>{};
  for (final r in upcomingStops(rows, now)) {
    final start = DateTime.tryParse('${r['date_range_start'] ?? ''}');
    if (start != null && start.isAfter(horizon)) continue;
    for (final key in ['city', 'name']) {
      final v = '${r[key] ?? ''}'.trim();
      if (v.isNotEmpty) out.add(v);
    }
  }
  return out.toList();
}
