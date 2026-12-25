// lib/features/flex/templates/map_ones.dart
//
// Templates around the way and its numbers, and the two that only exist as films: photos cut to the beat, and the way drawing itself.
import 'dart:math' as math;

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../look.dart';
import '../map_layer.dart';
import '../map_piece.dart';
import '../scene.dart';
import '../telling.dart';
import '../template.dart';
import 'photo_ones.dart';

bool _way(Telling t) => MapWay.of(t).drawn;

// Route line --------------------------------------------------------------------------------------------------------------------------

const _inks = [MapInk.paper, MapInk.night, MapInk.sea, MapInk.clay, MapInk.plain];

Rect _routeRoom(SceneShape s) => s == SceneShape.story ? const Rect.fromLTRB(50, 470, 1030, 1330) : const Rect.fromLTRB(50, 250, 1030, 1000);

Scene _route(Sheet s) {
  final t = s.telling, l = s.look, f = s.free, ink = _inks[s.at], numbers = t.numbers.take(3).toList(), got = s.there.take(3).toList();
  final d = s.story ? 220.0 : 170.0, foot = f.bottom - (numbers.isEmpty ? 0 : 130);
  final map = s.map(s.whole, ink, room: _routeRoom(s.shape), draws: s.film ? (0.8, 4.6) : null);
  return s.scene(
    [
      ?map,
      s.drawing((c, z, _) {
        final r = Rect.fromLTWH(0, 0, z.width, f.top + 220);
        c.drawRect(
          r,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [ink.ground, ink.ground, ink.ground.withValues(alpha: 0)],
              stops: const [0, 0.72, 1],
            ).createShader(r),
        );
        final b = Rect.fromLTRB(0, foot - (got.isEmpty ? 60 : d + 110), z.width, z.height);
        c.drawRect(
          b,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [ink.ground.withValues(alpha: 0), ink.ground, ink.ground],
              stops: const [0, 0.35, 1],
            ).createShader(b),
        );
      }),
      s.text(t.title, serif(112, ink.name), Rect.fromLTWH(f.left, f.top, f.width - 40, 126), motions: const [Motion.rise(0.1)]),
      s.text(
        t.words.isNotEmpty ? t.words : t.when,
        t.words.isNotEmpty ? hand(58, ink.way) : sans(32, l.soft, weight: FontWeight.w600),
        Rect.fromLTWH(f.left, f.top + 128, f.width - 40, 58),
        motions: const [Motion.rise(0.3)],
      ),
      for (final (i, p) in got.indexed) ...[
        s.drawing(
          (c, z, _) => sheet(c, Path()..addOval(Offset.zero & z), Colors.white, lift: 14),
          box: Rect.fromCenter(center: Offset(s.shape.width * (i + 1) / (got.length + 1), foot - d / 2 - 30), width: d, height: d),
          motions: [Motion.drop(2 + i * 0.8)],
        ),
        s.frame(
          p,
          i,
          Rect.fromCenter(center: Offset(s.shape.width * (i + 1) / (got.length + 1), foot - d / 2 - 30), width: d - 18, height: d - 18),
          radius: d,
          motions: [Motion.drop(2 + i * 0.8)],
        ),
      ],
      for (final (i, (value, what)) in numbers.indexed) ...[
        s.text(
          value,
          poster(92, ink.way),
          Rect.fromLTWH(f.left + i * f.width / numbers.length, f.bottom - 116, f.width / numbers.length - 14, 84),
          stand: Alignment.center,
          motions: [Motion.rise(4.2 + i * 0.2)],
        ),
        s.text(
          what,
          sans(26, l.soft),
          Rect.fromLTWH(f.left + i * f.width / numbers.length, f.bottom - 34, f.width / numbers.length - 14, 34),
          stand: Alignment.center,
          motions: [Motion.rise(4.3 + i * 0.2)],
        ),
      ],
      if (map != null) s.credit(ink.name, ink.ground),
    ],
    ground: ink.ground,
    seconds: 8,
  );
}

// Numbers -----------------------------------------------------------------------------------------------------------------------------

Scene _numbers(Sheet s) {
  final t = s.telling, l = s.look, f = s.free, photo = s.photo(0) != null, all = t.numbers.take(s.story ? 5 : 4).toList();
  final text = photo && s.at != 1 ? Colors.white : l.onGround, top = f.top + 150, each = (f.bottom - 90 - top) / math.max(1, all.length);
  return s.scene([
    if (photo && s.at != 1) ...[
      s.picture(0, s.whole),
      s.drawing((c, z, _) => c.drawRect(Offset.zero & z, fill(l.ground.withValues(alpha: 0.72)))),
    ] else
      s.drawing((c, z, _) => grain(c, z, l.onGround.withValues(alpha: 0.05), specks: 1800)),
    s.text(t.title, hand(120, l.accent), Rect.fromLTWH(f.left, f.top, f.width, 124), motions: const [Motion.rise(0.1)]),
    for (final (i, (value, what)) in all.indexed) ...[
      s.drawing(
        (c, z, _) => c.drawRect(Offset.zero & z, fill(text.withValues(alpha: 0.35))),
        box: Rect.fromLTWH(f.left, top + i * each, f.width, 3),
        motions: [Motion.appear(0.4 + i * 0.4)],
      ),
      _Counting(
        Rect.fromLTWH(f.left, top + i * each + 14, f.width, each - 24),
        value,
        what,
        poster(math.min(280, each * 1.0), text),
        sans(46, text, weight: FontWeight.w600),
        at: 0.4 + i * 0.4,
        film: s.film,
      ),
    ],
    s.text(
      t.words.isNotEmpty ? t.words : t.when,
      t.words.isNotEmpty ? hand(58, l.accent) : typed(28, text.withValues(alpha: 0.85)),
      Rect.fromLTWH(f.left, f.bottom - 64, f.width, 64),
      motions: [Motion.appear(0.8 + all.length * 0.4)],
    ),
  ], seconds: 5 + all.length * 0.4);
}

/// A number that counts up to what it is.
class _Counting extends Layer {
  _Counting(super.box, this.value, this.what, this.large, this.small, {required this.at, required this.film})
    : super(motions: [Motion.appear(at, seconds: 0.2)]);

  final String value, what;
  final TextStyle large, small;
  final double at;
  final bool film;

  @override
  String get says => '$value $what';

  @override
  void draw(Canvas c, Size size, double t, SceneAssets a) {
    final n = int.tryParse(value.replaceAll(',', ''));
    final k = film ? Curves.easeOutCubic.transform(((t - at) / 0.9).clamp(0.0, 1.0)) : 1.0;
    counted(c, Offset.zero & size, n == null || k >= 1 ? value : '${(n * k).round()}', what, large, small, gap: 34);
  }
}

// Beat cut ----------------------------------------------------------------------------------------------------------------------------

/// How often two photos share a beat.
const _pairEvery = 5;

/// Beats after the opening: a single photo stands for one, every fourth for two, a pair for two.
int _beatsOf(int photos) {
  var n = 0;
  for (var i = 1; i < photos;) {
    final pair = i % _pairEvery == 0 && i + 1 < photos;
    n += (i % 4 == 1 ? 2 : 1) + (pair ? 1 : 0);
    i += pair ? 2 : 1;
  }
  return n;
}

/// Beats of the opening. With a song it is a whole bar, so that the first photo changes on the first beat of the next one.
int _opening(bool sung) => sung ? 4 : 3;

double _endOf(double beat) => math.max(2.4, beat * 4);

/// How many photos such a film of [length] seconds has time for.
int photosInTime(double length, {int most = 16, double beat = 0.6, bool sung = false}) {
  var n = most;
  while (n > 3 && _lasts(n, beat, sung) > length) {
    n--;
  }
  return n;
}

double _lasts(int photos, double beat, bool sung) => beat * (_opening(sung) + _beatsOf(photos)) + _endOf(beat);

/// How long a photo stands with a song: one of its beats, two or four, whichever brings the film closest to [length].
double sungBeat(double beat, double length, int photos) {
  var best = beat, off = double.infinity;
  for (var b = beat; b == beat || b <= 1.45; b *= 2) {
    final d = (_lasts(photosInTime(length, most: photos, beat: b, sung: true), b, true) - length).abs();
    // More photos are more fun: slower only when it makes a real difference.
    if (d < off - length * 0.25) {
      off = d;
      best = b;
    }
  }
  return best;
}

/// The beat at which [photos] of them last [length] seconds; never so quick or so slow that it is no pleasure.
double _beatFor(int photos, double length) {
  final beats = 3 + _beatsOf(photos), quick = length / (beats + 4);
  return (quick * 4 >= 2.4 ? quick : (length - 2.4) / beats).clamp(0.4, 1.4);
}

Scene _beat(Sheet s) {
  final t = s.telling, l = s.look, f = s.free, got = s.there, out = <Layer>[];
  final song = s.song, long = s.length;
  final beat = long == null ? s.beat : (song != null ? sungBeat(s.beat, long, got.length) : _beatFor(got.length, long));
  // When a beat falls: with a song where it was heard, so that a band may play as freely as it likes.
  double time(double n) => song == null ? n * beat : song.moment(n * beat / song.beat);
  var n = _opening(song != null).toDouble();
  var at = time(n);
  // Opening: the first photo with the name.
  out
    ..add(s.frame(got.firstOrNull, 0, s.whole, until: at, drift: const (1.12, 1.0)))
    ..add(s.drawing((c, z, _) => c.drawRect(Offset.zero & z, fill(const Color(0x59000000))), until: at))
    ..add(
      s.text(
        t.title.toUpperCase(),
        poster(300, Colors.white),
        Rect.fromCenter(center: s.whole.center, width: f.width, height: 280),
        stand: Alignment.center,
        until: at,
        motions: [Motion(0, beat * 0.5, zoom: const (1.5, 1), fade: const (0, 1))],
      ),
    )
    ..add(
      s.text(
        t.when,
        typed(34, Colors.white),
        Rect.fromCenter(center: s.whole.center.translate(0, 180), width: f.width, height: 50),
        stand: Alignment.center,
        until: at,
        motions: [Motion.appear(beat)],
      ),
    );
  for (var i = 1; i < got.length;) {
    final pair = i % _pairEvery == 0 && i + 1 < got.length,
        steps = i % 4 == 1 ? 2 : 1,
        end = time(n + steps),
        zoom = i.isEven ? const (1.16, 1.02) : const (1.0, 1.12);
    if (pair) {
      final h = (s.shape.height - 12) / 2;
      out
        ..add(s.frame(got[i], i, Rect.fromLTWH(0, 0, s.shape.width, h), from: at, until: time(n + steps + 1), drift: zoom))
        ..add(s.frame(got[i + 1], i + 1, Rect.fromLTWH(0, h + 12, s.shape.width, h), from: time(n + 0.5), until: time(n + steps + 1), drift: zoom));
      n += steps + 1;
      at = time(n);
      i += 2;
      continue;
    }
    out.add(s.frame(got[i], i, s.whole, from: at, until: end, drift: zoom));
    final caption = got[i].caption;
    if (caption.isNotEmpty && caption != (i > 1 ? got[i - 1].caption : '')) {
      out
        ..add(
          s.drawing(
            (c, z, _) {
              final r = Rect.fromLTRB(0, z.height * 0.3, z.width, z.height);
              c.drawRect(
                r,
                Paint()
                  ..shader = const LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xB3000000), Color(0x00000000)],
                  ).createShader(r),
              );
            },
            box: Rect.fromLTWH(0, f.bottom - 420, s.shape.width, s.shape.height - f.bottom + 420),
            from: at,
            until: end,
          ),
        )
        ..add(s.text(caption, hand(96, Colors.white), Rect.fromLTWH(f.left, f.bottom - 120, f.width, 110), from: at, until: end));
    }
    n += steps;
    at = end;
    i++;
  }
  // The end: name, places, on the look's ground.
  final names = {for (final h in t.halts) h.name}.take(6).toList(), end = at + _endOf(beat);
  out
    ..add(s.drawing((c, z, _) => c.drawRect(Offset.zero & z, fill(l.ground)), from: at))
    ..add(
      s.text(
        t.title,
        serif(130, l.onGround),
        Rect.fromLTWH(f.left, s.shape.height * 0.34, f.width, 140),
        stand: Alignment.center,
        from: at,
        motions: [Motion.rise(at)],
      ),
    )
    ..add(
      s.text(
        names.join('  ·  '),
        sans(34, l.onGround.withValues(alpha: 0.8), weight: FontWeight.w500, height: 1.5),
        Rect.fromLTWH(f.left, s.shape.height * 0.34 + 160, f.width, 220),
        lines: 4,
        stand: Alignment.topCenter,
        from: at,
        motions: [Motion.appear(at + 0.3)],
      ),
    )
    ..add(
      s.text(
        t.words,
        hand(66, l.accent),
        Rect.fromLTWH(f.left, s.shape.height * 0.34 + 400, f.width, 130),
        lines: 2,
        stand: Alignment.topCenter,
        from: at,
        motions: [Motion.appear(at + 0.6)],
      ),
    );
  return Scene(shape: s.shape, ground: l.ground, layers: out, seconds: end, still: beat * 2.4);
}

// Map film ----------------------------------------------------------------------------------------------------------------------------

Scene _film(Sheet s) {
  final t = s.telling, f = s.free, ink = _inks[s.at], way = MapWay.of(t), legs = math.max(1, way.legs.length);
  // The whole way in 6 to 13 seconds, whatever its length: 40 places still fit a story.
  const start = 1.6;
  // A photo of the last place still has its time before the numbers come.
  final pause = s.there.any((p) => p.item != null && way.marks.indexWhere((m) => m.item == p.item) == way.marks.length - 1) ? 1.4 : 0.0;
  final ride = s.length == null ? (legs * 1.5).clamp(6.0, 13.0) : (s.length! - start - 3.4 - pause).clamp(2.0, 25.0);
  final stop = start + ride, close = stop + 0.5 + pause, end = close + 2.9;
  final room = s.story ? const Rect.fromLTRB(60, 860, 1020, 1640) : const Rect.fromLTRB(60, 600, 1020, 1270),
      map = s.map(s.whole, ink, room: room, draws: (start, stop));
  final size = s.story ? 500.0 : 400.0, got = s.there, numbers = t.numbers.take(3).toList();
  // A photo comes up when the way reaches its place; those without a place share the time that is left.
  final whens = <double>[];
  for (final (i, p) in got.indexed) {
    final mark = p.item == null ? -1 : way.marks.indexWhere((m) => m.item == p.item);
    whens.add(start + ride * (mark > 0 ? mark / legs : (i + 0.4) / got.length));
  }
  final order = [for (var i = 0; i < got.length; i++) i]..sort((a, b) => whens[a].compareTo(whens[b]));
  final shown = <Layer>[], hold = math.max(2.6, ride / math.max(1, got.length) * 1.1);
  var free = 0.0, last = stop - 1.2;
  for (final (n, i) in order.indexed) {
    final from = math.max(whens[i] - 0.2, free),
        until = n + 1 < order.length ? math.max(from + 1.1, math.min(from + hold, whens[order[n + 1]] - 0.2)) : from + hold;
    if (from > stop + 0.4) break;
    free = until;
    last = from;
    final mid = Offset(540 + (n.isEven ? -30 : 30), f.top + size * 0.62 + (s.story ? 30 : 10));
    shown.addAll([for (final x in instant(s, got[i], i, mid, size, n.isEven ? -0.012 : 0.012, at: from)) _Between(x, from, math.min(until, close))]);
  }
  return Scene(
    shape: s.shape,
    ground: ink.ground,
    seconds: end,
    still: math.min(last + 0.8, close - 0.4),
    layers: [
      ?map,
      if (map != null) s.credit(ink.name, ink.ground),
      s.text(
        t.title,
        serif(140, ink.name),
        Rect.fromLTWH(f.left, f.top + 60, f.width, 150),
        stand: Alignment.center,
        until: start + 0.3,
        motions: [const Motion.rise(0.1), const Motion.leave(start - 0.1)],
      ),
      s.text(
        t.when,
        sans(36, ink.name.withValues(alpha: 0.75)),
        Rect.fromLTWH(f.left, f.top + 216, f.width, 50),
        stand: Alignment.center,
        until: start + 0.3,
        motions: [const Motion.rise(0.3), const Motion.leave(start - 0.1)],
      ),
      ...shown,
      for (final (i, (value, what)) in numbers.indexed) ...[
        s.text(
          value,
          poster(150, ink.way),
          Rect.fromLTWH(f.left + i * f.width / numbers.length, f.top + 170, f.width / numbers.length - 14, 140),
          stand: Alignment.center,
          from: close,
          motions: [Motion.rise(close + i * 0.2)],
        ),
        s.text(
          what,
          sans(30, ink.name),
          Rect.fromLTWH(f.left + i * f.width / numbers.length, f.top + 316, f.width / numbers.length - 14, 42),
          stand: Alignment.center,
          from: close,
          motions: [Motion.rise(close + 0.1 + i * 0.2)],
        ),
      ],
      s.text(
        t.words.isNotEmpty ? t.words : t.title,
        hand(96, ink.name),
        Rect.fromLTWH(f.left, f.top + 40, f.width, 110),
        stand: Alignment.center,
        from: close,
        motions: [Motion.rise(close)],
      ),
    ],
  );
}

/// A layer that is there for a while and goes softly.
class _Between extends Layer {
  _Between(this.inner, double from, double until) : super(inner.box, from: from, until: until, motions: [Motion.leave(until - 0.3, seconds: 0.3)]);

  final Layer inner;

  @override
  Iterable<(PhotoLayer, Offset)> get photos => inner.photos;

  @override
  void draw(Canvas c, Size size, double t, SceneAssets a) {
    c.translate(-inner.box.left, -inner.box.top);
    inner.paint(c, t, a);
  }
}

const _mapLooks = [
  Look('Paper', ground: Color(0xFFF6F0E3), paper: Color(0xFFFFFFFF), ink: Color(0xFF33291C), soft: Color(0xFF7A6C55), accent: Color(0xFFC4472B)),
  Look('Night', ground: Color(0xFF141C2B), paper: Color(0xFFFFFFFF), ink: Color(0xFFF4F1E8), soft: Color(0xFFA7B4C8), accent: Color(0xFFFFC24B)),
  Look('Sea', ground: Color(0xFFF4F7F5), paper: Color(0xFFFFFFFF), ink: Color(0xFF123A44), soft: Color(0xFF5A7A80), accent: Color(0xFFE2673F)),
  Look('Clay', ground: Color(0xFFE9A77F), paper: Color(0xFFFFFFFF), ink: Color(0xFF43161F), soft: Color(0xFF6E3A36), accent: Color(0xFF5A1F2B)),
  Look('Plain', ground: Color(0xFFFFFFFF), paper: Color(0xFFFFFFFF), ink: Color(0xFF15181C), soft: Color(0xFF6B727A), accent: Color(0xFF15181C)),
];

final mapOnes = <Template>[
  Template(
    id: 'route',
    name: 'Route',
    icon: Iconsax.routing_2,
    looks: _mapLooks,
    slots: (t, s) => [
      for (final r in const [Role.wide, Role.person, Role.food]) Slot(r, 1, optional: true),
    ],
    build: _route,
    fits: _way,
    view: (t, s) => Sheet.viewOf(t, s.size, room: _routeRoom(s)),
  ),
  Template(
    id: 'numbers',
    name: 'Numbers',
    icon: Iconsax.chart_2,
    looks: const [
      Look('Forest', ground: Color(0xFF17342E), paper: Color(0xFFFFFFFF), ink: Color(0xFFFFFFFF), soft: Color(0xFFB9CCC6), accent: Color(0xFFFFC24B)),
      Look('Cream', ground: Color(0xFFF5EBD8), paper: Color(0xFFFFFFFF), ink: Color(0xFF2A211A), soft: Color(0xFF7C6A50), accent: Color(0xFFC4472B)),
      Look('Plum', ground: Color(0xFF43203A), paper: Color(0xFFFFFFFF), ink: Color(0xFFFFFFFF), soft: Color(0xFFD5BCCB), accent: Color(0xFFFF9E7A)),
    ],
    slots: (t, s) => [Slot(Role.wide, s.size.aspectRatio, optional: true)],
    build: _numbers,
    fits: (t) => t.numbers.length > 1,
  ),
  Template(
    id: 'film',
    name: 'Map film',
    icon: Iconsax.map_1,
    looks: _mapLooks,
    slots: (t, s) => [
      for (var i = 0; i < math.min(8, math.max(3, t.halts.length)); i++) Slot(Role.any, 0.98, optional: true, item: t.halts.elementAtOrNull(i)?.item),
    ],
    build: _film,
    fits: _way,
    view: (t, s) =>
        Sheet.viewOf(t, s.size, room: s == SceneShape.story ? const Rect.fromLTRB(60, 860, 1020, 1640) : const Rect.fromLTRB(60, 600, 1020, 1270)),
    film: true,
  ),
  Template(
    id: 'beat',
    name: 'Beat cut',
    icon: Iconsax.musicnote,
    looks: const [
      Look('Ink', ground: Color(0xFF111316), paper: Color(0xFFFFFFFF), ink: Color(0xFFFFFFFF), soft: Color(0xFFB4B7BC), accent: Color(0xFFFFC24B)),
      Look(
        'Warm',
        ground: Color(0xFFF5EBD8),
        paper: Color(0xFFFFFFFF),
        ink: Color(0xFF2A211A),
        soft: Color(0xFF7C6A50),
        accent: Color(0xFFC4472B),
        wash: warm,
      ),
      Look(
        'Old',
        ground: Color(0xFF3B2A20),
        paper: Color(0xFFFFFFFF),
        ink: Color(0xFFFFFFFF),
        soft: Color(0xFFD9C7B4),
        accent: Color(0xFFF2A03D),
        wash: faded,
      ),
    ],
    slots: (t, s) => [
      for (var i = 0; i < 16; i++)
        Slot(const [Role.wide, Role.person, Role.any, Role.food, Role.detail, Role.road][i % 6], s.size.aspectRatio, optional: i > 3),
    ],
    build: _beat,
    film: true,
  ),
];
