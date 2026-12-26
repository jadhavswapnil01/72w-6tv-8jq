// lib/features/flex/book/pages.dart
//
// The pages of a trip book: a cover, the way, one page for every day, and the numbers at the end. Each is a template like those of a
// story, so choosing photos, changing one and drawing it large work the same.
import 'dart:math' as math;

import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../trips/trip_plan.dart' show TravelMode, daysBetween;
import '../look.dart';
import '../map_layer.dart';
import '../map_piece.dart';
import '../maker.dart';
import '../photo_facts.dart';
import '../photo_finder.dart';
import '../photo_score.dart';
import '../scene.dart';
import '../telling.dart';
import '../template.dart';

/// One day of the trip as the book tells it.
@immutable
class BookDay {
  const BookDay(this.day, this.number, this.telling);

  /// Null: places of the trip that carry no day.
  final DateTime? day;
  final int number;
  final Telling telling;

  String get id => day == null ? 'also' : 'd${DateFormat('yyyyMMdd').format(day!)}';
}

DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

/// [taken]: the days of their photos. One of the trip without a sight or a journey still has its page when they took photos that day.
List<BookDay> bookDays(Telling t, {Iterable<DateTime> taken = const []}) {
  final halts = <DateTime?, List<Halt>>{}, rides = <DateTime?, List<Ride>>{};
  for (final h in t.halts) {
    halts.putIfAbsent(h.at == null ? null : _dayOf(h.at!), () => []).add(h);
  }
  for (final r in t.rides) {
    if (r.start case final s?) rides.putIfAbsent(_dayOf(s), () => []).add(r);
  }
  final told = {...halts.keys, ...rides.keys}.nonNulls.toList()..sort();
  final from = t.from == null ? told.firstOrNull : _dayOf(t.from!), until = t.until == null ? told.lastOrNull : _dayOf(t.until!);
  final days = {
    ...told,
    if (from != null && until != null)
      for (final d in taken)
        if (!d.isBefore(from) && !d.isAfter(until)) d,
  }.toList()..sort();
  final first = days.firstOrNull;
  return [
    for (final d in [...days, if (halts.containsKey(null)) null])
      BookDay(
        d,
        d == null ? 0 : daysBetween(first!, d) + 1,
        Telling(
          title:
              _nameOf(halts[d] ?? const [], rides[d] ?? const []) ??
              _nameOf([for (final h in t.passing) if (d != null && h.at != null && _dayOf(h.at!) == d) h], const []) ??
              (d == null ? 'Also seen' : (told.contains(d) ? t.title : 'Along the way')),
          trip: t.trip,
          from: d,
          until: d,
          halts: halts[d] ?? const [],
          rides: rides[d] ?? const [],
        ),
      ),
  ];
}

String? _nameOf(List<Halt> halts, List<Ride> rides) {
  if (halts.isEmpty && rides.isNotEmpty) return 'To ${rides.last.to}';
  final towns = {for (final h in halts) ?h.town}.toList();
  return switch (towns) {
    [] => null,
    [final a] => a,
    [final a, final b] => '$a and $b',
    _ => '${towns.first} to ${towns.last}',
  };
}

/// The day a photo was taken on; the hours after midnight belong to the evening before.
DateTime _takenOn(PhotoFacts p) => _dayOf(p.at.subtract(const Duration(hours: 4)));
bool _on(PhotoFacts p, DateTime day) => _takenOn(p) == day;

/// All pages, by what is known of the photos so far.
List<Template> bookPages(Maker m) {
  final t = m.telling, taken = {for (final p in mayUse([...m.photos.where(m.may)])) _takenOn(p)}, days = bookDays(t, taken: taken);
  return [
    Template(id: 'cover', name: 'Cover', icon: Iconsax.book_1, looks: _looks, slots: (_, _) => const [Slot(Role.wide, 0.95, sight: true)], build: _cover),
    if (MapWay.of(t).drawn)
      Template(
        id: 'way',
        name: 'The way',
        icon: Iconsax.routing_2,
        looks: _looks,
        slots: (_, _) => const [],
        build: _way,
        view: (t, s) => Sheet.viewOf(t, s.size, room: _wayRoom),
      ),
    for (final d in days) ..._dayPages(m, d),
    if (t.numbers.isNotEmpty) Template(id: 'end', name: 'In numbers', icon: Iconsax.chart_2, looks: _looks, slots: (_, _) => const [], build: _end),
  ];
}

Iterable<Template> _dayPages(Maker m, BookDay d) {
  final day = d.day, name = day == null ? 'Also seen' : 'Day ${d.number}';
  final items = {for (final h in d.telling.halts) ?h.item};
  bool from(PhotoFacts p) => day == null ? items.contains(p.item) : _on(p, day);
  late final Template first;
  first = Template(
    id: d.id,
    name: name,
    icon: Iconsax.calendar_1,
    looks: _looks,
    tells: d.telling,
    from: from,
    slots: (_, _) => const [
      Slot(Role.wide, 1.4),
      Slot(Role.person, 1, optional: true),
      Slot(Role.food, 1, optional: true),
      Slot(Role.any, 1, optional: true, least: 0.42),
      Slot(Role.any, 1, optional: true, least: 0.42),
    ],
    build: (s) => _day(s, d),
    // A day without photos shows where it went.
    view: (t, s) => m.picksOf(first).nonNulls.isEmpty ? Sheet.viewOf(t, _mapField(t).size) : null,
  );
  // A day with many good ones gets a second page of nothing but photos.
  final good = <PhotoFacts>[];
  for (final p in mayUse([...m.photos.where((p) => from(p) && m.may(p))])) {
    if (good.length < 14 && quality(p) > 0.45 && !good.any((g) => twins(g, p))) good.add(p);
  }
  return [
    first,
    if (good.length > 9)
      Template(
        id: '${d.id}+',
        name: '$name, more',
        icon: Iconsax.gallery,
        looks: _looks,
        tells: d.telling,
        from: (p) => from(p) && !m.picksOf(first).nonNulls.any((x) => x.photo.id == p.id || twins(x.photo, p)),
        slots: (_, _) => List.filled(math.min(6, good.length - 5), const Slot(Role.any, 1.2, optional: true, least: 0.42)),
        build: _more,
      ),
  ];
}

// How it looks ------------------------------------------------------------------------------------------------------------------------

const _looks = [
  Look('Paper', ground: Color(0xFFFBF8F1), paper: Color(0xFFFFFFFF), ink: Color(0xFF22252A), soft: Color(0xFF6C675F), accent: Color(0xFFB8432A)),
  Look('Magazine', ground: Color(0xFFFFFFFF), paper: Color(0xFFFFFFFF), ink: Color(0xFF111417), soft: Color(0xFF5E666E), accent: Color(0xFF0B6B68)),
  Look(
    'Album',
    ground: Color(0xFF24272B),
    paper: Color(0xFFFDFBF5),
    ink: Color(0xFFF6F2E8),
    soft: Color(0xFFBDB8AC),
    accent: Color(0xFFF2C14E),
    wash: warm,
  ),
  Look(
    'Kraft',
    ground: Color(0xFFD9BF96),
    paper: Color(0xFFFFFDF8),
    ink: Color(0xFF35260F),
    soft: Color(0xFF5A4529),
    accent: Color(0xFF8E3219),
    wash: warm,
  ),
];
const _inks = [MapInk.paper, MapInk.plain, MapInk.night, MapInk.paper];

const _w = 1080.0, _h = 1528.0, _edge = 72.0, _inner = _w - _edge * 2;

TextStyle _titleStyle(Sheet s, double size) => switch (s.at) {
  0 => serif(size, s.look.ink),
  1 => poster(size * 1.25, s.look.ink, spacing: 1),
  _ => hand(size * 1.18, s.look.ink),
};
String _titleText(Sheet s, String t) => s.at == 1 ? t.toUpperCase() : t;

Layer _ground(Sheet s) => s.drawing((c, z, _) {
  if (s.at != 1) grain(c, z, s.look.ink.withValues(alpha: s.at == 3 ? 0.10 : 0.045), specks: s.at == 3 ? 2600 : 1500);
});

/// A photo as this look holds it: bare, or as a print with a white edge, a little askew, with corners or tape.
Iterable<Layer> _photo(Sheet s, Placed? p, int i, Rect r, {String? number}) sync* {
  const lean = [-0.0030, 0.0036, 0.0022, -0.0040, 0.0030, -0.0024];
  final print = s.at >= 2, angle = print ? lean[i % lean.length] : 0.0, inner = print ? r.deflate(14) : r;
  if (print) yield s.drawing((c, z, _) => sheet(c, Path()..addRect(Offset.zero & z), s.look.paper, lift: 9), box: r, angle: angle);
  yield s.frame(p, i, inner, radius: s.at == 0 ? 8 : 0, angle: angle);
  if (s.at == 3) {
    yield s.drawing(
      (c, z, _) => tape(c, Offset(z.width / 2, 4), i.isEven ? -0.05 : 0.06, width: math.min(170, z.width * 0.4)),
      box: r,
      angle: angle,
    );
  }
  if (number != null) {
    yield s.drawing(
      (c, z, _) => _badge(c, z.center(Offset.zero), 22, number, s.look),
      box: Rect.fromLTWH(inner.left + 14, inner.bottom - 58, 44, 44),
    );
  }
}

void _badge(Canvas c, Offset at, double r, String number, Look l) {
  c.drawCircle(at, r, fill(l.accent));
  words(
    c,
    number,
    sans(r * 1.05, l.accent.computeLuminance() > 0.45 ? const Color(0xFF1E2226) : Colors.white, weight: FontWeight.w800),
    Rect.fromCircle(center: at, radius: r * 0.7),
    stand: Alignment.center,
  );
}

/// Places for photos of these [shapes] (width by height), row by row, so that they fill [field] and as little as possible is cut off.
/// Where the field is far too high for them, some of it stays free.
List<Rect> rowsOf(List<double> shapes, Rect field, {double gap = 16, double most = 2.1}) {
  final n = shapes.length;
  if (n == 0) return const [];
  var best = double.infinity;
  var out = const <Rect>[];
  for (var cut = 0; cut < 1 << (n - 1); cut++) {
    final rows = <List<int>>[
      [0],
    ];
    for (var i = 1; i < n; i++) {
      cut >> (i - 1) & 1 == 1 ? rows.add([i]) : rows.last.add(i);
    }
    double wide(List<int> row) => row.fold(0.0, (a, i) => a + shapes[i]);
    final natural = [for (final r in rows) (field.width - gap * (r.length - 1)) / wide(r)];
    final room = field.height - gap * (rows.length - 1), all = natural.fold(0.0, (a, h) => a + h), k = math.min(room / all, most);
    var cost = math.log(k).abs() + math.max(0, 1 - all * k / room) * 1.5;
    for (final (i, r) in rows.indexed) {
      // Nothing smaller than a stamp, and no long rows.
      if (natural[i] * k < field.height * 0.17) cost += 0.5;
      cost += const [0.0, 0.0, 0.0, 0.1, 0.45, 0.9, 1.4][math.min(r.length, 6)];
    }
    if (n > 2 && rows.first.length == 1) cost -= 0.15;
    if (cost >= best) continue;
    best = cost;
    final places = <Rect>[];
    var y = field.top + (room - all * k) / 2;
    for (final (i, r) in rows.indexed) {
      final h = natural[i] * k;
      var x = field.left;
      for (final j in r) {
        final w = (field.width - gap * (r.length - 1)) * shapes[j] / wide(r);
        places.add(Rect.fromLTWH(x, y, w, h));
        x += w + gap;
      }
      y += h + gap;
    }
    out = places;
  }
  return out;
}

// Cover -------------------------------------------------------------------------------------------------------------------------------

/// The cover as long as there are no photos in it.
Scene bookCover(Telling t, {int look = 0}) => _cover(Sheet(shape: SceneShape.page, telling: t, look: _looks[look], at: look, photos: const [null]));

Scene _cover(Sheet s) {
  final t = s.telling, l = s.look, towns = t.towns.where((x) => !t.title.contains(x)).take(5).join('  ·  ');
  if (s.at == 1) {
    return s.scene([
      s.picture(0, s.whole),
      s.drawing((c, z, _) {
        final r = Rect.fromLTWH(0, z.height * 0.42, z.width, z.height * 0.58);
        c.drawRect(
          r,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0x66000000), Color(0xD9000000)],
            ).createShader(r),
        );
      }),
      s.text(
        t.title.toUpperCase(),
        poster(300, Colors.white),
        const Rect.fromLTWH(_edge, 860, _inner, 420),
        lines: 2,
        least: 0.3,
        stand: Alignment.bottomLeft,
      ),
      s.drawing((c, z, _) => c.drawRect(Offset.zero & z, fill(Colors.white)), box: const Rect.fromLTWH(_edge, 1312, _inner, 3)),
      s.text(t.when, sans(38, Colors.white, weight: FontWeight.w700), const Rect.fromLTWH(_edge, 1336, _inner, 52)),
      if (towns.isNotEmpty) s.text(towns, sans(30, const Color(0xE6FFFFFF), weight: FontWeight.w500), const Rect.fromLTWH(_edge, 1396, _inner, 44)),
    ]);
  }
  final print = s.at >= 2, photo = print ? const Rect.fromLTRB(110, 130, 970, 1050) : const Rect.fromLTRB(_edge, _edge, _w - _edge, 1040);
  return s.scene([
    _ground(s),
    ..._photo(s, s.photo(0), 0, photo),
    if (s.at == 2)
      // The little corners that hold a print in an album.
      s.drawing((c, z, _) {
        for (final (x, y, a, b) in [(0.0, 0.0, 1, 1), (z.width, 0.0, -1, 1), (0.0, z.height, 1, -1), (z.width, z.height, -1, -1)]) {
          c.drawPath(
            Path()
              ..moveTo(x, y)
              ..lineTo(x + 92 * a, y)
              ..lineTo(x, y + 92 * b)
              ..close(),
            fill(const Color(0xFF14161A)),
          );
        }
      }, box: photo.inflate(6)),
    s.text(
      t.title,
      _titleStyle(s, 128),
      const Rect.fromLTWH(_edge, 1092, _inner, 196),
      lines: 2,
      least: 0.45,
      stand: print ? Alignment.center : Alignment.bottomLeft,
    ),
    s.text(
      t.when,
      sans(36, l.accent, weight: FontWeight.w700),
      const Rect.fromLTWH(_edge, 1312, _inner, 50),
      stand: print ? Alignment.center : Alignment.centerLeft,
    ),
    if (towns.isNotEmpty)
      s.text(
        towns,
        sans(30, l.soft, weight: FontWeight.w500),
        const Rect.fromLTWH(_edge, 1374, _inner, 44),
        stand: print ? Alignment.center : Alignment.centerLeft,
      ),
  ]);
}

// The way -----------------------------------------------------------------------------------------------------------------------------

const _wayRoom = Rect.fromLTRB(90, 300, 990, 1330);

Scene _way(Sheet s) {
  final t = s.telling, ink = _inks[s.at], map = s.map(s.whole, ink, room: _wayRoom);
  return s.scene([
    ?map,
    s.drawing((c, z, _) {
      final r = Rect.fromLTWH(0, 0, z.width, 330);
      c.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [ink.ground, ink.ground, ink.ground.withValues(alpha: 0)],
            stops: const [0, 0.66, 1],
          ).createShader(r),
      );
    }),
    s.text(_titleText(s, 'The way'), _titleStyle(s, 104).copyWith(color: ink.name), const Rect.fromLTWH(_edge, 64, _inner, 122)),
    s.text(
      [if (t.km >= 5) '${t.km} km between places', if (t.towns.length > 1) '${t.towns.length} towns'].join('   '),
      sans(32, ink.name.withValues(alpha: 0.75), weight: FontWeight.w600),
      const Rect.fromLTWH(_edge, 188, _inner, 46),
    ),
    if (map != null) s.credit(ink.name, ink.ground, at: Alignment.bottomRight, within: const Rect.fromLTRB(_edge, 0, _w - _edge, _h - 52)),
  ], ground: ink.ground);
}

// A day -------------------------------------------------------------------------------------------------------------------------------

/// The stops of a day: how many lines, in how many columns.
({int lines, int columns, List<Halt> shown, int more}) _stops(Telling t) {
  final n = t.halts.length, shown = t.halts.take(n > 10 ? 9 : 10).toList(), columns = n > 3 ? 2 : 1;
  return (lines: ((shown.length + (n > shown.length ? 1 : 0)) / columns).ceil(), columns: columns, shown: shown, more: n - shown.length);
}

const _lineHeight = 54.0;
double _footOf(Telling t) => _h - _edge - _stops(t).lines * _lineHeight;
double _wordsOf(Telling t) => t.words.isEmpty ? 0 : 128;
Rect _mapField(Telling t) => Rect.fromLTRB(_edge, t.rides.isEmpty ? 262 : 312, _w - _edge, _footOf(t) - _wordsOf(t) - 30);

String _by(TravelMode m) => switch (m) {
  TravelMode.train => 'By train',
  TravelMode.flight => 'By plane',
  TravelMode.bus => 'By bus',
  TravelMode.ferry => 'By ferry',
  TravelMode.cab => 'By cab',
  TravelMode.ownCar || TravelMode.rental => 'By car',
  TravelMode.ownBike => 'By bike',
  TravelMode.auto => 'By auto',
  TravelMode.metro => 'By metro',
  TravelMode.walk => 'On foot',
  TravelMode.other => 'On the way',
};

Scene _day(Sheet s, BookDay d) {
  final t = s.telling, l = s.look, got = s.there, foot = _footOf(t), date = d.day == null ? '' : DateFormat('EEEE, d MMMM').format(d.day!);
  final stops = _stops(t), number = {for (final (i, h) in t.halts.indexed) ?h.item: '${i + 1}'};
  final label = d.number > 0 ? 'DAY ${d.number}' : '', mag = s.at == 1 && got.isNotEmpty;
  final ride = t.rides.firstOrNull, rides = [for (final r in t.rides.take(2)) '${_by(r.mode)} from ${r.from} to ${r.to}'].join('   ');

  Iterable<Layer> head(double y) => [
    if (label.isNotEmpty) s.text(label, sans(30, l.accent, weight: FontWeight.w800, spacing: 4), Rect.fromLTWH(_edge, y, 300, 42)),
    if (date.isNotEmpty)
      s.text(date, sans(30, l.soft, weight: FontWeight.w500), Rect.fromLTWH(_edge + 300, y, _inner - 300, 42), stand: Alignment.centerRight),
    s.text(_titleText(s, t.title), _titleStyle(s, 96), Rect.fromLTWH(_edge, y + 46, _inner, 118), least: 0.42),
    if (ride != null) s.text(rides, sans(30, l.soft, weight: FontWeight.w600), Rect.fromLTWH(_edge, y + 172, _inner, 44)),
  ];

  final said = t.words.isEmpty
      ? null
      : s.text(
          t.words,
          s.at < 2 ? serif(46, l.accent, height: 1.2) : hand(64, l.accent),
          Rect.fromLTWH(_edge, foot - _wordsOf(t) - 14, _inner, _wordsOf(t) - 6),
          lines: 2,
        );

  Iterable<Layer> list(double top, {double height = _lineHeight, double size = 31}) sync* {
    final each = _inner / stops.columns;
    for (final (i, h) in stops.shown.indexed) {
      final x = _edge + (i ~/ stops.lines) * each, y = top + (i % stops.lines) * height, r = height * 0.33;
      final time = h.at == null ? '' : DateFormat('h:mm a').format(h.at!).toLowerCase(), end = time.isEmpty ? 0.0 : size * 4.7;
      if (t.halts.length > 1) {
        yield s.drawing((c, z, _) => _badge(c, z.center(Offset.zero), r, '${i + 1}', l), box: Rect.fromLTWH(x, y + height / 2 - r, r * 2, r * 2));
      }
      final left = x + (t.halts.length > 1 ? r * 2 + 16 : 0);
      yield s.text(h.name, sans(size, l.ink, weight: FontWeight.w600), Rect.fromLTRB(left, y, x + each - end - 24, y + height), least: 0.62);
      if (time.isNotEmpty) {
        yield s.text(
          time,
          sans(size * 0.86, l.soft, weight: FontWeight.w500),
          Rect.fromLTRB(x + each - end - 16, y, x + each - (stops.columns > 1 ? 16 : 0), y + height),
          stand: Alignment.centerRight,
        );
      }
    }
    if (stops.more > 0) {
      final i = stops.shown.length;
      yield s.text(
        'and ${stops.more} more',
        sans(size, l.soft, weight: FontWeight.w500),
        Rect.fromLTWH(_edge + (i ~/ stops.lines) * each, top + (i % stops.lines) * height, each - 20, height),
      );
    }
  }

  if (got.isEmpty) {
    final field = _mapField(t), map = s.map(field, _inks[s.at], places: true, radius: s.at == 1 ? 0 : 14);
    if (map != null) {
      return s.scene([
        _ground(s),
        ...head(_edge),
        map,
        s.credit(_inks[s.at].name, _inks[s.at].ground, at: Alignment.bottomRight, within: field.deflate(18)),
        ?said,
        ...list(foot),
      ]);
    }
    // Nothing but its words: large, so that the page is not empty.
    final top = ride == null ? 330.0 : 380.0, each = math.min(104.0, (_h - _edge - _wordsOf(t) - top) / math.max(1, stops.lines));
    return s.scene([
      _ground(s),
      ...head(_edge),
      if (t.halts.isEmpty && ride != null) ..._journey(s, ride) else ...list(top, height: each, size: stops.columns > 1 ? 34 : 46),
      if (t.words.isNotEmpty)
        s.text(
          t.words,
          s.at < 2 ? serif(46, l.accent, height: 1.2) : hand(64, l.accent),
          const Rect.fromLTWH(_edge, _h - 200, _inner, 122),
          lines: 2,
        ),
    ]);
  }

  // The magazine starts with its photos, from edge to edge; the others with the day.
  final under = foot - _wordsOf(t) - 30, headHeight = ride == null ? 172.0 : 222.0;
  final field = mag ? Rect.fromLTRB(0, 0, _w, under - headHeight - 34) : Rect.fromLTRB(_edge, _edge + headHeight + 18, _w - _edge, under);
  final places = rowsOf([for (final p in got) p.shape.clamp(0.6, 2.2)], field, gap: s.at >= 2 ? 22 : (mag ? 8 : 16));
  return s.scene([
    if (!mag) _ground(s),
    for (final (i, p) in got.indexed) ..._photo(s, p, i, places[i], number: t.halts.length > 1 ? number[p.item] : null),
    ...head(mag ? under - headHeight : _edge),
    ?said,
    ...list(foot),
  ]);
}

/// A day that was only a journey.
Iterable<Layer> _journey(Sheet s, Ride r) => [
  s.text(r.from, _titleStyle(s, 110), const Rect.fromLTWH(_edge, 520, _inner, 150), stand: Alignment.center),
  s.drawing((c, z, _) {
    dashes(c, Offset(z.width / 2, 0), Offset(z.width / 2, z.height - 26), line(s.look.accent, 6));
    c.drawCircle(Offset(z.width / 2, z.height - 12), 12, fill(s.look.accent));
  }, box: const Rect.fromLTWH(_edge, 700, _inner, 190)),
  s.text(r.to, _titleStyle(s, 110), const Rect.fromLTWH(_edge, 920, _inner, 150), stand: Alignment.center),
];

/// Nothing but photos.
Scene _more(Sheet s) {
  final got = s.there,
      mag = s.at == 1,
      places = rowsOf([for (final p in got) p.shape.clamp(0.6, 2.2)], mag ? s.whole : s.whole.deflate(_edge), gap: s.at >= 2 ? 24 : (mag ? 8 : 16));
  return s.scene([
    if (!mag) _ground(s),
    for (final (i, p) in got.indexed) ..._photo(s, p, i + 1, places[i]),
    if (got.isEmpty) s.text(s.telling.title, _titleStyle(s, 110), const Rect.fromLTWH(_edge, 640, _inner, 200), stand: Alignment.center),
  ]);
}

// The end -----------------------------------------------------------------------------------------------------------------------------

Scene _end(Sheet s) {
  final t = s.telling,
      l = s.look,
      all = t.numbers.take(6).toList(),
      each = math.min(176.0, 880 / all.length),
      top = 300 + (880 - each * all.length) / 2;
  return s.scene([
    _ground(s),
    s.text(_titleText(s, t.title), _titleStyle(s, 104), const Rect.fromLTWH(_edge, 72, _inner, 150), least: 0.42),
    for (final (i, (value, what)) in all.indexed) ...[
      s.drawing((c, z, _) => c.drawRect(Offset.zero & z, fill(l.ink.withValues(alpha: 0.22))), box: Rect.fromLTWH(_edge, top + i * each, _inner, 2)),
      s.drawing(
        (c, z, _) => counted(c, Offset.zero & z, value, what, poster(each * 0.9, l.accent), sans(40, l.ink, weight: FontWeight.w600), gap: 26),
        box: Rect.fromLTWH(_edge, top + i * each + 18, _inner, each - 34),
      ),
    ],
    if (t.words.isNotEmpty)
      s.text(
        t.words,
        s.at < 2 ? serif(52, l.accent, height: 1.2) : hand(72, l.accent),
        const Rect.fromLTWH(_edge, 1210, _inner, 150),
        lines: 2,
        stand: Alignment.center,
      ),
    s.text('Made with Saarthi', sans(26, l.soft, weight: FontWeight.w500), const Rect.fromLTWH(_edge, 1410, _inner, 46), stand: Alignment.center),
  ]);
}
