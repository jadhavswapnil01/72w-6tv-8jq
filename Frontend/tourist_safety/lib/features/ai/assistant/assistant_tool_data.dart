import '../../guide/city_pack.dart';
import '../../guide/tour/tour.dart';
import '../../trips/trip_api.dart';
import '../../trips/trip_plan.dart';

/// What the phone's own model reads from the app's data when it uses a tool. Each answer is short
/// and plain: a small model copies what it is given, so it is given lines a traveller would say.

typedef LatLng = ({double lat, double lng});

/// "in 3 h 10 min", "in 25 min".
String inText(Duration d) {
  final m = d.inMinutes;
  if (m < 1) return 'now';
  final h = m ~/ 60, r = m % 60;
  if (h >= 48) return 'in ${(h / 24).round()} days';
  return h == 0 ? 'in $r min' : (r == 0 ? 'in $h h' : 'in $h h $r min');
}

String _where(TripSpot? s) {
  if (s == null) return '';
  final c = s.city;
  return c != null &&
          c.isNotEmpty &&
          !s.name.toLowerCase().contains(c.toLowerCase())
      ? '${s.name}, $c'
      : s.name;
}

/// One plan item as the model reads it: when, how, from where to where, and what the ticket says.
String tripItemLine(TripItem it) {
  final when = whenText(it.start);
  final parts = <String>[];
  switch (it.kind) {
    case ItemKind.travel:
      final m = it.mode ?? TravelMode.other;
      final how = m.own
          ? '${m.label.toLowerCase()} (their own vehicle)'
          : m.label.toLowerCase();
      final route = [
        if (it.from != null) 'from ${_where(it.from)}',
        if (it.to != null) 'to ${_where(it.to)}',
      ].join(' ');
      parts.add(
        '${when.isEmpty ? '' : '$when: '}${it.label} by $how${route.isEmpty ? '' : ', $route'}',
      );
      if (hasClock(it.end)) {
        parts.add(
          'arrives ${tripDay(it.end) == tripDay(it.start) ? clockText(it.end) : whenText(it.end)}',
        );
      }
      if (it.seat case final s? when s.isNotEmpty) parts.add('seat $s');
      if (it.ref case final r? when r.isNotEmpty) parts.add('booking $r');
    case ItemKind.stay:
      parts.add('Stay at ${_where(it.place)}');
      if (when.isNotEmpty) parts.add('from $when');
      if (it.end != null) parts.add('until ${whenText(it.end)}');
    case ItemKind.visit:
      parts.add('${when.isEmpty ? '' : '$when: '}visit ${_where(it.place)}');
  }
  if (it.status case final s? when s.isNotEmpty && s != 'planned')
    parts.add('status $s');
  if (it.notes case final n? when n.trim().isNotEmpty) {
    final t = n.trim();
    parts.add('note: ${t.length > 80 ? '${t.substring(0, 79)}...' : t}');
  }
  return parts.join(', ');
}

/// The part of the plan that still matters at [now]: what is under way and what comes next, in order.
List<TripItem> tripAhead(TripPlan plan, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final out = [
    for (final it in plan.items)
      if ((tripTime(it.end) ?? tripTime(it.start)) case final t?
          when !t.isBefore(today))
        it
      else if (it.start == null && it.end == null)
        it,
  ];
  out.sort((a, b) {
    final x = tripTime(a.start), y = tripTime(b.start);
    if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
    return x.compareTo(y);
  });
  return out;
}

/// The step under way, or the next timed one, and how far off it is.
({TripItem item, String when})? tripNext(TripPlan plan, DateTime now) {
  for (final it in tripAhead(plan, now)) {
    final start = tripTime(it.start), end = tripTime(it.end);
    if (start == null || !hasClock(it.start)) continue;
    if (start.isAfter(now))
      return (item: it, when: inText(start.difference(now)));
    if (end != null && end.isAfter(now))
      return (item: it, when: 'under way now');
  }
  return null;
}

/// What get_my_trip tells the model: the plan ahead, the next step and the app's warnings.
Map<String, dynamic> tripForModel(TripView view, DateTime now, {int max = 8}) {
  final ahead = tripAhead(view.plan, now);
  final next = tripNext(view.plan, now);
  final ids = {for (final it in ahead.take(max)) it.id};
  final tips = [
    for (final s in [
      ...view.suggestions.where((s) => s.warn),
      ...view.suggestions.where((s) => !s.warn),
    ])
      if (ids.contains(s.item)) '${s.title}: ${s.line}',
  ];
  return {
    if (view.plan.title case final t? when t.isNotEmpty) 'trip': t,
    if (next != null) 'next': '${tripItemLine(next.item)} (${next.when})',
    'plan': [for (final it in ahead.take(max)) tripItemLine(it)],
    if (ahead.length > max)
      'more': '${ahead.length - max} more items later in the trip',
    if (tips.isNotEmpty) 'tips': tips.take(3).toList(),
    if (view.keptAt != null)
      'saved':
          'the copy kept on the phone, ${whenText(view.keptAt!.toIso8601String())}',
  };
}

/// Kinds of help the city guide keeps for offline use.
const helpKinds = {
  'hospital': 'Hospital',
  'police': 'Police station',
  'pharmacy': 'Pharmacy',
  'atm': 'ATM',
  'toilets': 'Toilets',
  'fuel': 'Fuel',
  'information': 'Tourist information',
  'transport': 'Bus or rail station',
};

typedef HelpPlace = ({PackService s, double? km, String city});

/// The [kind] of help nearest [at] in the city guides on the phone; with no position, the city named
/// [city]. A hospital search also takes clinics when hospitals are few.
List<HelpPlace> helpNear(
  List<CityPack> packs,
  String kind, {
  LatLng? at,
  String? city,
  int n = 3,
}) {
  CityPack? home;
  if (at != null) {
    for (final p in packs) {
      if (p.covers(at.lat, at.lng)) home = p;
    }
  }
  final want = (city ?? '').toLowerCase().trim();
  home ??= packs
      .where(
        (p) =>
            want.isNotEmpty &&
            [p.name, ...p.aliases].any((a) => a.toLowerCase() == want),
      )
      .firstOrNull;
  final from = at == null ? [?home] : packs;
  final out = <HelpPlace>[];
  for (final p in from) {
    for (final s in p.services) {
      if (s.category != kind && !(kind == 'hospital' && s.category == 'clinic'))
        continue;
      final km = at == null ? null : distanceKm(at.lat, at.lng, s.lat, s.lng);
      if (km != null && km > 30) continue;
      out.add((s: s, km: km, city: p.name));
    }
  }
  // A clinic is the second choice for somebody who asks for a hospital.
  double rank(HelpPlace h) => h.s.order(h.km) + (kind == 'hospital' && h.s.category == 'clinic' ? 1.5 : 0);

  out.sort((a, b) => rank(a).compareTo(rank(b)));
  return out.take(n).toList();
}

/// The help line the model reads: "Ooty Government Hospital, 1.2 km, open 24 hours, emergency ward".
String helpLine(HelpPlace h) => [
  h.s.name,
  if (h.km != null) formatKm(h.km!),
  if (h.s.open24h)
    'open 24 hours'
  else if (h.s.hours case final o? when o.isNotEmpty)
    'hours $o',
  if (h.s.emergency == 'yes') 'emergency ward',
  if (h.s.dial != null) 'phone ${h.s.dial}',
].join(', ');

typedef GuidePlace = ({CityPack pack, PackPlace place, double? km});

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

const _generic = {
  'the',
  'of',
  'a',
  'temple',
  'museum',
  'church',
  'park',
  'garden',
  'gardens',
  'lake',
  'fort',
  'palace',
  'falls',
  'fall',
  'hill',
  'view',
  'point',
  'government',
  'botanical',
  'national',
  'old',
  'new',
  'sri',
  'shri',
  'st',
  // The same in the guides' other words: a place that is only called "Mandir" is not the one they mean by it.
  'mandir', 'temples', 'devalaya', 'masjid', 'mosque', 'dargah', 'gurudwara', 'gurdwara', 'math', 'matha', 'qila', 'kila', 'killa', 'mahal', 'rajwada', 'wada', 'bagh', 'baug', 'bag', 'udyan', 'jheel', 'talab', 'talao', 'kere', 'tank', 'market', 'bazaar', 'bazar', 'statue', 'ground', 'grounds', 'landmark', 'trees', 'lagoon', 'aquarium', 'amphitheater', 'amphitheatre', 'gazebo', 'library', 'entrance', 'gate', 'square', 'circle', 'road', 'stage', 'hall', 'quadrangle', //
};

/// How well [name] names [place]: 1 for the same name, less for the share of its words the place has,
/// 0 when a distinctive word ("Stone" in "Stone House") is missing.
double nameScore(String name, String place) {
  final a = _norm(name), b = _norm(place);
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  if (b.contains(a) || a.contains(b)) return 0.85;
  String stem(String w) =>
      w.length > 3 && w.endsWith('s') ? w.substring(0, w.length - 1) : w;
  final wa = {for (final w in a.split(' ')) stem(w)}..remove('the');
  final wb = {for (final w in b.split(' ')) stem(w)};
  if (wa.isEmpty) return 0;
  final strong = wa.difference(_generic);
  if (strong.isNotEmpty && strong.intersection(wb).isEmpty) return 0;
  final cover = wa.intersection(wb).length / wa.length;
  if (cover < 0.5) return 0;
  // Only common words ("the temple"): a weak match, which the nearest place wins.
  return (strong.isEmpty ? 0.4 : 0.8) * cover;
}

/// How much the guide has to tell about a place.
int tells(PackPlace p) => (p.tour == null ? 0 : 1000) + p.card.length * 10 + (p.about?.length ?? 0) ~/ 20;

/// The place of the guides on the phone whose whole name stands in [said] ("tell me about Shaniwar Wada"), the longest name first.
GuidePlace? placeSaid(List<CityPack> packs, String said) {
  final text = ' ${_norm(said)} ';
  GuidePlace? best;
  var most = 0;
  for (final p in packs) {
    for (final pl in p.places) {
      final name = _norm(pl.name);
      // A sight may stand in the guide of its town and in that of the city beside it: the entry that tells more.
      if (name.isEmpty || name.length < most || !text.contains(' $name ') || name.length == most && tells(pl) <= tells(best!.place)) continue;
      if (name.split(' ').every((w) => _generic.contains(w) || w.length < 3)) continue;
      best = (pack: p, place: pl, km: null);
      most = name.length;
    }
  }
  return best;
}

/// A guide-worthy place named [name] in the city guides on the phone, the one in the city the traveller
/// is in first; with no name, the nearest within [withinKm] of [at].
GuidePlace? guidePlace(
  List<CityPack> packs, {
  String? name,
  LatLng? at,
  String? city,
  double withinKm = 0.6,
}) {
  final want = (city ?? '').toLowerCase().trim();
  GuidePlace? best;
  var bestScore = 0.0;
  for (final p in packs) {
    final here =
        want.isNotEmpty &&
        [p.name, ...p.aliases].any((a) => a.toLowerCase() == want);
    for (final pl in p.places) {
      if (!tourKinds.contains(pl.category)) continue;
      final km = at != null && pl.lat != null && pl.lng != null
          ? distanceKm(at.lat, at.lng, pl.lat!, pl.lng!)
          : null;
      double score;
      if (name == null || name.trim().isEmpty) {
        if (km == null || km > withinKm) continue;
        score = 1 - km / (withinKm + 0.01);
      } else {
        score = nameScore(name, pl.name);
        if (score < 0.3) continue;
        if (here) score += 0.1;
        if (km != null && km < 5) score += 0.05;
      }
      if (pl.tour != null) score += 0.02;
      if (score > bestScore) {
        best = (pack: p, place: pl, km: km);
        bestScore = score;
      }
    }
  }
  return best;
}

/// Guide-worthy places near [at], for "what can I see around here?".
List<GuidePlace> guidePlacesNear(
  List<CityPack> packs,
  LatLng at, {
  double withinKm = 3,
  int n = 4,
}) {
  final out = <GuidePlace>[
    for (final p in packs)
      for (final pl in p.places)
        if (tourKinds.contains(pl.category) && pl.lat != null && pl.lng != null)
          if (distanceKm(at.lat, at.lng, pl.lat!, pl.lng!) case final km
              when km <= withinKm)
            (pack: p, place: pl, km: km),
  ]..sort((a, b) => a.km!.compareTo(b.km!));
  return out.take(n).toList();
}

String _clip(String s, int n) =>
    s.length <= n ? s : '${s.substring(0, n - 3).trimRight()}...';

/// The tour as the model reads it: the outline, or one stop in full when [stop] (from 1) is asked.
Map<String, dynamic> tourForModel(Tour t, String place, {int? stop}) {
  if (stop != null && stop >= 1 && stop <= t.stops.length) {
    final s = t.stops[stop - 1];
    return {
      'place': place,
      'stop': '$stop of ${t.stops.length}',
      'title': s.title,
      'points': s.points.take(4).toList(),
      if (s.lookFor != null) 'look_for': s.lookFor,
      if (s.story.isNotEmpty) 'story': _clip(s.story, 700),
    };
  }
  return {
    'place': place,
    if (t.hook.isNotEmpty) 'about': t.hook,
    if (t.era != null) 'era': t.era,
    if (t.timeNeeded != null) 'time_needed': t.timeNeeded,
    'stops': [
      for (var i = 0; i < t.stops.length && i < 10; i++)
        '${i + 1}. ${t.stops[i].title}',
    ],
    if (t.welcome.isNotEmpty) 'welcome': _clip(t.welcome, 360),
    if (t.etiquette.isNotEmpty) 'etiquette': t.etiquette.take(3).toList(),
  };
}

/// Words for a screen the assistant can open: its name on the card and a line under it.
(String, String) screenWords(String screen) => switch (screen) {
  'home' => ('Home', 'Your day at a glance'),
  'walk_me_home' => ('Walk me home', 'Your group is told only if you miss the check-in'),
  'ride_check' => ('Ride check', 'Your group gets the plate and knows when you arrive'),
  'help' => ('Help', 'Helplines, nearest hospital and police, lost passport or phone'),
  'trip' => ('Your trip', 'Plans, tickets and suggestions'),
  'trip_import' => (
    'Add to your trip',
    'Tickets, photos, notes or a voice note',
  ),
  'map' => ('Safety map', 'Zones and places around you'),
  'guides' => ('City guides', 'Guides kept on this phone'),
  'guide' => ('City guide', 'Places, food, transport and safety'),
  'arrival' => ('Arrival brief', 'First steps, fares and what to watch for'),
  'sos' => ('SOS', 'Alert your contacts and people nearby'),
  'share_location' => (
    'Share location',
    'Live location with people you choose',
  ),
  'mesh' => ('Offline mesh', 'Reach phones nearby without signal'),
  'medical' => ('Medical card', 'Blood group, allergies and conditions'),
  'emergency_profile' => ('Emergency contacts', 'Who Saarthi alerts in an SOS'),
  'groups' => ('Groups', 'Travel together'),
  'chats' => ('Chats', 'Messages with your groups'),
  'offline_models' => ('Offline assistant', 'Models on this phone'),
  'safety_settings' => (
    'Safety settings',
    'Alerts, tracking and shake for SOS',
  ),
  'permissions' => ('Permissions', 'Location, Bluetooth and notifications'),
  'profile' => ('Profile', 'Your details'),
  _ => ('Settings', 'Everything Saarthi can do'),
};

typedef Contact = ({String name, String relationship, String phone});

/// Contacts that match [who] by name or relation ("mom" finds Mother); all of them when it is empty.
List<Contact> matchContacts(List<Contact> all, String? who) {
  final w = _norm(who ?? '');
  if (w.isEmpty ||
      RegExp(
        r'^(my )?(emergency )?(contacts?|family|someone|anyone)$',
      ).hasMatch(w))
    return all;
  const kin = {
    'mom': 'mother',
    'mum': 'mother',
    'mummy': 'mother',
    'maa': 'mother',
    'amma': 'mother',
    'dad': 'father',
    'papa': 'father',
    'appa': 'father',
    'hubby': 'husband',
    'bro': 'brother',
    'sis': 'sister',
  };
  final words = {for (final x in w.split(' ')) kin[x] ?? x}
    ..removeAll({'my', 'the', 'call'});
  return [
    for (final c in all)
      if (words.any(
        (x) =>
            x.length > 1 &&
            (_norm(c.name).split(' ').contains(x) ||
                _norm(c.relationship).contains(x)),
      ))
        c,
  ];
}

/// "17:30" or "5:30 pm" on [now]'s day, or the next day when that time has passed; [minutes] from now
/// wins. Null when neither says a time.
DateTime? reminderTime(DateTime now, {String? time, num? minutes}) {
  if (minutes != null && minutes > 0)
    return now.add(Duration(minutes: minutes.round()));
  final m = RegExp(
    r'^\s*(\d{1,2})(?:[:.](\d{2}))?\s*([ap])?\.?m?\.?\s*$',
    caseSensitive: false,
  ).firstMatch(time ?? '');
  if (m == null) return null;
  var h = int.parse(m[1]!);
  final min = int.tryParse(m[2] ?? '0') ?? 0;
  final ap = m[3]?.toLowerCase();
  if (ap == 'p' && h < 12) h += 12;
  if (ap == 'a' && h == 12) h = 0;
  if (h > 23 || min > 59) return null;
  var at = DateTime(now.year, now.month, now.day, h, min);
  if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
  return at;
}
