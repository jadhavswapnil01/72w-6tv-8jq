import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// How a leg is travelled: the label and the icon. Own vehicles matter for the route (parking,
/// permits, ghat roads), so they are their own modes.
enum TravelMode {
  flight('Flight', Icons.flight_outlined),
  train('Train', Icons.train_outlined),
  bus('Bus', Icons.directions_bus_outlined),
  cab('Cab', Icons.local_taxi_outlined),
  ownCar('Own car', Icons.directions_car_outlined),
  ownBike('Own bike', Icons.two_wheeler_outlined),
  rental('Rented vehicle', Icons.car_rental_outlined),
  auto('Auto', Icons.electric_rickshaw_outlined),
  metro('Metro', Icons.subway_outlined),
  ferry('Ferry', Icons.directions_boat_outlined),
  walk('Walk', Icons.directions_walk),
  other('Other', Icons.route_outlined);

  const TravelMode(this.label, this.icon);

  final String label;
  final IconData icon;

  /// The server's name ("own_car").
  String get wire => switch (this) {
    TravelMode.ownCar => 'own_car',
    TravelMode.ownBike => 'own_bike',
    _ => name,
  };

  bool get own => this == ownCar || this == ownBike || this == rental;

  /// Tickets carry a number and a PNR; own vehicles and walks do not.
  bool get ticketed => this == flight || this == train || this == bus || this == ferry;

  static TravelMode parse(Object? v) =>
      TravelMode.values.where((m) => m.wire == v).firstOrNull ?? TravelMode.other;
}

enum ItemKind {
  travel('Travel', Iconsax.routing_2),
  stay('Stay', Icons.hotel_outlined),
  visit('Place', Iconsax.location);

  const ItemKind(this.label, this.icon);

  final String label;
  final IconData icon;

  static ItemKind parse(Object? v) => ItemKind.values.where((k) => k.name == v).firstOrNull ?? ItemKind.visit;
}

/// A place on the plan: a station, an airport, a hotel, a sight, a city.
@immutable
class TripSpot {
  const TripSpot({
    required this.name,
    this.city,
    this.code,
    this.address,
    this.lat,
    this.lng,
    this.placeId,
    this.cityId,
    this.gplace,
    this.category,
  });

  factory TripSpot.fromJson(Map<String, Object?> j) => TripSpot(
    name: '${j['name'] ?? ''}',
    city: j['city'] as String?,
    code: j['code'] as String?,
    address: j['address'] as String?,
    lat: (j['lat'] as num?)?.toDouble(),
    lng: (j['lng'] as num?)?.toDouble(),
    placeId: (j['place_id'] as num?)?.toInt(),
    cityId: (j['city_id'] as num?)?.toInt(),
    gplace: j['gplace'] as String?,
    category: j['category'] as String?,
  );

  final String name;
  final String? city;
  final String? code;
  final String? address;
  final double? lat;
  final double? lng;

  /// The city guide's place, when the guide knows it.
  final int? placeId;
  final int? cityId;

  /// A Google place id from a search on the phone.
  final String? gplace;
  final String? category;

  bool get placed => lat != null && lng != null;

  Map<String, Object?> toJson() => {
    'name': name,
    'city': ?city,
    'code': ?code,
    'address': ?address,
    'lat': ?lat,
    'lng': ?lng,
    'place_id': ?placeId,
    'city_id': ?cityId,
    'gplace': ?gplace,
    'category': ?category,
  };
}

/// A name without its spaces and signs, to compare.
String plainName(String? v) => (v ?? '').toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true), '');

final _hubEnd = RegExp(r'\s+(?:junction|jn|railway station|station|stn|bus stand|bus station)\.?$', caseSensitive: false);

/// "Train to ...": the town, where the ticket's name for the stop says it too; else the stop's own name (the server's plan.py goes_to).
String goesTo(TripSpot s) {
  Set<String> words(String v) => {for (final m in RegExp(r'\p{L}{3,}', unicode: true).allMatches(v.toLowerCase())) m[0]!};
  final town = s.city, cut = s.name.replaceFirst(_hubEnd, '').trim(), said = cut.isEmpty ? s.name : cut;
  if (town == null) return said;
  final same = RegExp(r'^[A-Z]{2,5}$').hasMatch(s.name.trim()) || s.name.toLowerCase().contains('airport') || words(town).intersection(words(s.name)).isNotEmpty;
  return same ? town : said;
}

/// What became of something on the plan.
enum TripMark { done, skipped, missed }

/// One leg, stay or visit. Times are local wall-clock strings as tickets print them:
/// "2026-12-21" (a day) or "2026-12-21T06:15".
@immutable
class TripItem {
  const TripItem({
    required this.id,
    required this.kind,
    this.title,
    this.mode,
    this.from,
    this.to,
    this.place,
    this.start,
    this.end,
    this.carrier,
    this.number,
    this.seat,
    this.ref,
    this.status,
    this.notes,
    this.price,
    this.source,
    this.locked = false,
    this.mark,
    this.actualStart,
    this.actualEnd,
    this.by,
  });

  factory TripItem.fromJson(Map<String, Object?> j) {
    TripSpot? spot(Object? v) => v is Map ? TripSpot.fromJson(v.cast<String, Object?>()) : null;
    return TripItem(
      id: '${j['id'] ?? ''}',
      kind: ItemKind.parse(j['kind']),
      title: j['title'] as String?,
      mode: j['mode'] == null ? null : TravelMode.parse(j['mode']),
      from: spot(j['from']),
      to: spot(j['to']),
      place: spot(j['place']),
      start: j['start'] as String?,
      end: j['end'] as String?,
      carrier: j['carrier'] as String?,
      number: j['number'] as String?,
      seat: j['seat'] as String?,
      ref: j['ref'] as String?,
      status: j['status'] as String?,
      notes: j['notes'] as String?,
      price: (j['price'] as num?)?.toInt(),
      source: j['source'] as String?,
      locked: j['locked'] == true,
      mark: TripMark.values.where((m) => m.name == j['state']).firstOrNull,
      actualStart: j['actual_start'] as String?,
      actualEnd: j['actual_end'] as String?,
      by: j['by'] as String?,
    );
  }

  final String id;
  final ItemKind kind;
  final String? title;
  final TravelMode? mode;
  final TripSpot? from;
  final TripSpot? to;
  final TripSpot? place;
  final String? start;
  final String? end;
  final String? carrier;
  final String? number;
  final String? seat;
  final String? ref;

  /// confirmed, waitlist, rac, cancelled, tentative.
  final String? status;
  final String? notes;

  /// What the ticket or booking says it costs, for everybody on it, in paise.
  final int? price;

  /// ticket, photo, text, voice, manual, map, guide, saarthi.
  final String? source;

  /// A ticket or a booking backs it.
  final bool locked;

  /// What became of it; null while it is open. Set through [TripMarks], never by saving the plan.
  final TripMark? mark;

  /// When it really was.
  final String? actualStart, actualEnd;

  /// Who said so: you or saarthi.
  final String? by;

  TripSpot? get spot => kind == ItemKind.travel ? to : place;

  /// A town they are in for some days: the heading of those days, nothing to tick (the server's trips/plan.py says the same).
  bool get isTown {
    final p = place;
    return kind == ItemKind.visit && p != null && !hasClock(start) && (title ?? '').isEmpty && (p.category == 'town' || plainName(p.name) == plainName(p.city));
  }

  /// Something to see or to do.
  bool get isSight => kind == ItemKind.visit && !isTown;

  String get label {
    if (title != null && title!.isNotEmpty) return title!;
    if (kind != ItemKind.travel) return place?.name ?? kind.label;
    final m = mode ?? TravelMode.other;
    final what = carrier != null && carrier!.isNotEmpty
        ? '$carrier ${number ?? ''}'.trim()
        : (number != null && number!.isNotEmpty ? '${m.label} $number' : m.label);
    final dest = to == null ? null : goesTo(to!);
    return dest == null ? what : '$what to $dest';
  }

  IconData get icon => switch (kind) {
    ItemKind.travel => (mode ?? TravelMode.other).icon,
    ItemKind.stay => Icons.hotel_outlined,
    ItemKind.visit => Iconsax.location,
  };

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'title': ?title,
    'mode': ?mode?.wire,
    'from': ?from?.toJson(),
    'to': ?to?.toJson(),
    'place': ?place?.toJson(),
    'start': ?start,
    'end': ?end,
    'carrier': ?carrier,
    'number': ?number,
    'seat': ?seat,
    'ref': ?ref,
    'status': ?status,
    'notes': ?notes,
    'price': ?price,
    'source': ?source,
    if (locked) 'locked': true,
    'state': ?mark?.name,
    'actual_start': ?actualStart,
    'actual_end': ?actualEnd,
    'by': ?by,
  };

  TripItem copyWith({
    String? id,
    TravelMode? mode,
    TripSpot? from,
    TripSpot? to,
    TripSpot? place,
    String? start,
    String? end,
    bool clearStart = false,
    bool clearEnd = false,
    String? carrier,
    String? number,
    String? seat,
    String? ref,
    String? status,
    String? notes,
    String? source,
  }) => TripItem(
    id: id ?? this.id,
    kind: kind,
    title: title,
    mode: mode ?? this.mode,
    from: from ?? this.from,
    to: to ?? this.to,
    place: place ?? this.place,
    start: clearStart ? null : (start ?? this.start),
    end: clearEnd ? null : (end ?? this.end),
    carrier: carrier ?? this.carrier,
    number: number ?? this.number,
    seat: seat ?? this.seat,
    ref: ref ?? this.ref,
    status: status ?? this.status,
    notes: notes ?? this.notes,
    price: price,
    source: source ?? this.source,
    locked: locked,
    mark: mark,
    actualStart: actualStart,
    actualEnd: actualEnd,
    by: by,
  );
}

@immutable
class TripPlan {
  const TripPlan({this.rev = 0, this.title, this.items = const [], this.updatedAt});

  factory TripPlan.fromJson(Map<String, Object?> j) => TripPlan(
    rev: (j['rev'] as num?)?.toInt() ?? 0,
    title: j['title'] as String?,
    items: [
      for (final i in (j['items'] as List? ?? const []).whereType<Map>()) TripItem.fromJson(i.cast<String, Object?>()),
    ],
    updatedAt: j['updated_at'] as String?,
  );

  final int rev;
  final String? title;
  final List<TripItem> items;
  final String? updatedAt;

  bool get isEmpty => items.isEmpty;

  Map<String, Object?> toJson() => {
    'v': 2,
    'rev': rev,
    'title': ?title,
    'items': [for (final i in items) i.toJson()],
    'updated_at': ?updatedAt,
  };

  TripPlan withItems(List<TripItem> items) => TripPlan(rev: rev, title: title, items: items, updatedAt: updatedAt);

  /// The towns of the trip in their order.
  List<TripItem> get towns => [for (final i in items) if (i.isTown) i];

  /// The items grouped by day, in order; undated ones come last. The towns are not among them: they are where the days are spent.
  List<(DateTime?, List<TripItem>)> byDay() {
    final out = <(DateTime?, List<TripItem>)>[];
    for (final it in items) {
      if (it.isTown) continue;
      final d = tripDay(it.start) ?? tripDay(it.end);
      if (out.isNotEmpty && out.last.$1 == d) {
        out.last.$2.add(it);
      } else {
        out.add((d, [it]));
      }
    }
    return out;
  }
}

/// A suggestion for an item (or "trip"): a check (gap, clash, tight, night, ticket, plan_b, zone,
/// unplaced) or a guide tip. [action] says what tapping it does.
@immutable
class TripSuggestion {
  const TripSuggestion({
    required this.item,
    required this.kind,
    required this.icon,
    required this.title,
    required this.line,
    required this.warn,
    this.action,
  });

  factory TripSuggestion.fromJson(Map<String, Object?> j) => TripSuggestion(
    item: '${j['item'] ?? 'trip'}',
    kind: '${j['kind'] ?? 'tip'}',
    icon: '${j['icon'] ?? 'lightbulb'}',
    title: '${j['title'] ?? ''}',
    line: '${j['line'] ?? ''}',
    warn: j['level'] == 'warn',
    action: (j['action'] as Map?)?.cast<String, Object?>(),
  );

  final String item;
  final String kind;
  final String icon;
  final String title;
  final String line;
  final bool warn;
  final Map<String, Object?>? action;
}

/// One row of a preview: an item added, changed (with fields before and after) or removed.
@immutable
class TripChange {
  const TripChange({
    required this.op,
    required this.id,
    required this.kind,
    required this.icon,
    required this.title,
    this.when,
    this.fields = const [],
  });

  factory TripChange.fromJson(Map<String, Object?> j) => TripChange(
    op: '${j['op'] ?? 'add'}',
    id: '${j['id'] ?? ''}',
    kind: ItemKind.parse(j['kind']),
    icon: '${j['icon'] ?? 'place'}',
    title: '${j['title'] ?? ''}',
    when: j['when'] as String?,
    fields: [
      for (final f in (j['fields'] as List? ?? const []).whereType<Map>())
        (field: '${f['field']}', before: f['before']?.toString(), after: f['after']?.toString()),
    ],
  );

  /// add, update, remove, same.
  final String op;
  final String id;
  final ItemKind kind;
  final String icon;
  final String title;
  final String? when;
  final List<({String field, String? before, String? after})> fields;
}

// ------------------------------------------------------------------------------------------ times

DateTime? tripTime(String? v) => v == null ? null : DateTime.tryParse(v);

DateTime? tripDay(String? v) {
  final t = tripTime(v);
  return t == null ? null : DateTime(t.year, t.month, t.day);
}

bool hasClock(String? v) => v != null && v.length > 10;

/// Calendar days from [a] to [b]: from 10 pm to 6 am it is one, though only eight hours pass.
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

String wireDay(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

String wireTime(DateTime d) => DateFormat("yyyy-MM-dd'T'HH:mm").format(d);

/// "6:15 am".
String clockText(String? v) {
  final t = tripTime(v);
  if (t == null || !hasClock(v)) return '';
  return DateFormat('h:mm a').format(t).toLowerCase();
}

/// "Sat 21 Dec".
String dayText(DateTime d) => DateFormat('EEE d MMM').format(d);

/// "Sat 21 Dec, 6:15 am" or "Sat 21 Dec".
String whenText(String? v) {
  final t = tripTime(v);
  if (t == null) return '';
  final c = clockText(v);
  return c.isEmpty ? dayText(t) : '${dayText(t)}, $c';
}

/// "9 h 10 min" between two timed values.
String? durationText(String? a, String? b) {
  final x = tripTime(a), y = tripTime(b);
  if (x == null || y == null || !hasClock(a) || !hasClock(b)) return null;
  final m = y.difference(x).inMinutes;
  if (m <= 0) return null;
  final h = m ~/ 60, r = m % 60;
  return h == 0 ? '$r min' : (r == 0 ? '$h h' : '$h h $r min');
}

/// Field names on a preview row, in words.
String fieldLabel(String f) => switch (f) {
  'start' => 'Starts',
  'end' => 'Ends',
  'origin' => 'From',
  'to' => 'To',
  'place' => 'Place',
  'mode' => 'Travel by',
  'carrier' => 'Operator',
  'number' => 'Number',
  'seat' => 'Seat',
  'ref' => 'Booking',
  'status' => 'Status',
  'notes' => 'Notes',
  'price' => 'Price',
  _ => f,
};
