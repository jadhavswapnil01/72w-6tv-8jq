// lib/features/flex/templates/paper_ones.dart
//
// Templates made of paper: a boarding pass, a wall of tickets, a page of stamps, a scrapbook. They look good with few photos or none.
import 'dart:math' as math;

import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../trips/trip_plan.dart' show TravelMode;
import '../look.dart';
import '../map_layer.dart';
import '../scene.dart';
import '../telling.dart';
import '../template.dart';
import 'photo_ones.dart';

void icon(Canvas c, IconData i, Offset middle, double size, Color color, {double turn = 0}) {
  final p = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(i.codePoint),
      style: TextStyle(fontFamily: i.fontFamily, package: i.fontPackage, fontSize: size, color: color),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  c.save();
  c.translate(middle.dx, middle.dy);
  c.rotate(turn);
  p.paint(c, Offset(-p.width / 2, -p.height / 2));
  c.restore();
  p.dispose();
}

// Boarding pass -----------------------------------------------------------------------------------------------------------------------

/// The journey a pass is for: the first real one, else from their first town to the last.
Ride? rideOf(Telling t) {
  if (t.rides.isNotEmpty) return t.rides.first;
  final towns = t.towns;
  if (towns.length < 2) return null;
  return Ride(from: towns.first, to: towns.last, mode: t.halts.map((h) => h.by).nonNulls.firstOrNull ?? TravelMode.cab, start: t.from);
}

Scene _pass(Sheet s) {
  final t = s.telling, l = s.look, f = s.free, ride = rideOf(t)!, card = Rect.fromLTRB(70, f.top, 1010, f.bottom);
  final photo = Rect.fromLTWH(0, 0, card.width, s.story ? 560 : 430), bite = card.height - (s.story ? 330 : 290), y = photo.bottom;
  final a = Telling.code(ride.from, ride.fromCode);
  var b = Telling.code(ride.to, ride.toCode);
  if (a == b) b = '${b.substring(0, 2)}${ride.to.toUpperCase().replaceAll(RegExp('[^A-Z]'), '').split('').lastOrNull ?? 'X'}';
  final facts = [
    if (ride.start != null) ('DATE', DateFormat('d MMM').format(ride.start!).toUpperCase()),
    if (t.days > 0) ('DAYS', '${t.days}'),
    if (t.halts.isNotEmpty) ('PLACES', '${t.halts.length}'),
    if (t.nights > 0) ('NIGHTS', '${t.nights}'),
  ];
  final wide = card.width - 112, date = facts.isNotEmpty && facts.first.$1 == 'DATE' ? 1.45 : 1.0, each = wide / (facts.length - 1 + date);
  double from(int i) => 56 + (i == 0 ? 0 : each * (i - 1 + date));
  double room0(int i) => each * (i == 0 ? date : 1) - 12;
  final room = bite - y, codes = Rect.fromLTWH(56, y + room * 0.10, card.width - 112, room * 0.40), row = y + room * 0.66;
  return s.scene([
    s.drawing((c, z, _) => grain(c, z, l.onGround.withValues(alpha: 0.06), specks: 1800)),
    Tilted(card, 0, [
      DrawLayer(
        Offset.zero & card.size,
        (c, z, _) => sheet(c, ticket(Offset.zero & z, at: bite, bite: 34, radius: 34), l.paper, lift: 26),
        motions: const [Motion.rise(0)],
      ),
      ClipLayer(
        photo,
        Path()..addRRect(RRect.fromRectAndCorners(Offset.zero & photo.size, topLeft: const Radius.circular(34), topRight: const Radius.circular(34))),
        s.picture(0, photo),
        motions: const [Motion.rise(0)],
      ),
      DrawLayer(Rect.fromLTWH(0, y, card.width, 14), (c, z, _) => c.drawRect(Offset.zero & z, fill(l.accent)), motions: const [Motion.rise(0)]),
      s.text(
        a,
        poster(250, l.ink),
        Rect.fromLTWH(codes.left, codes.top, 330, codes.height * 0.72),
        stand: Alignment.bottomLeft,
        motions: const [Motion.rise(0.6)],
      ),
      s.text(
        b,
        poster(250, l.ink),
        Rect.fromLTWH(codes.right - 330, codes.top, 330, codes.height * 0.72),
        stand: Alignment.bottomRight,
        motions: const [Motion.rise(1.5)],
      ),
      s.text(ride.from, sans(32, l.soft), Rect.fromLTWH(codes.left, codes.top + codes.height * 0.76, 370, 46), motions: const [Motion.appear(0.8)]),
      s.text(
        ride.to,
        sans(32, l.soft),
        Rect.fromLTWH(codes.right - 370, codes.top + codes.height * 0.76, 370, 46),
        stand: Alignment.centerRight,
        motions: const [Motion.appear(1.7)],
      ),
      DrawLayer(Rect.fromLTWH(codes.center.dx - 130, codes.top + codes.height * 0.22, 260, 100), (c, z, time) {
        final k = s.film ? Curves.easeInOut.transform(((time - 0.8) / 1.2).clamp(0.0, 1.0)) : 0.5, x = 40 + (z.width - 80) * k;
        dashes(c, Offset(0, z.height / 2), Offset(z.width, z.height / 2), line(l.accent, 5), dash: 12, gap: 14);
        c.drawCircle(Offset(x, z.height / 2), 44, fill(l.paper));
        icon(c, ride.mode.icon, Offset(x, z.height / 2), 64, l.accent, turn: ride.mode == TravelMode.flight ? math.pi / 2 : 0);
      }, motions: const [Motion.appear(0.7)]),
      for (final (i, (name, value)) in facts.indexed) ...[
        s.text(name, typed(22, l.soft, spacing: 2), Rect.fromLTWH(from(i), row, room0(i), 30), motions: [Motion.rise(2.0 + i * 0.15)]),
        s.text(value, poster(84, l.ink), Rect.fromLTWH(from(i), row + 34, room0(i), 84), motions: [Motion.rise(2.05 + i * 0.15)]),
      ],
      DrawLayer(
        Rect.fromLTWH(44, bite - 2, card.width - 88, 4),
        (c, z, _) => dashes(c, const Offset(0, 2), Offset(z.width, 2), line(l.ink.withValues(alpha: 0.3), 4)),
      ),
      s.text(t.title, serif(68, l.ink), Rect.fromLTWH(56, bite + 40, card.width - 112, 78), motions: const [Motion.rise(2.6)]),
      DrawLayer(
        Rect.fromLTWH(56, bite + 138, card.width - 112, card.height - bite - 138 - 74),
        (c, z, _) => bars(c, Offset.zero & z, l.ink, t.title.hashCode & 0xff),
        motions: const [Motion.appear(2.8)],
      ),
      s.text(
        t.words.isNotEmpty ? t.words : 'A memory, not a ticket',
        t.words.isNotEmpty ? hand(46, l.accent) : typed(22, l.soft),
        Rect.fromLTWH(56, card.height - 64, card.width - 112, 48),
        motions: const [Motion.appear(3)],
      ),
    ]),
  ], seconds: 8);
}

/// Another layer seen through an opening.
class ClipLayer extends Layer {
  ClipLayer(super.box, this.opening, this.inner, {super.motions});

  final Path opening;
  final Layer inner;

  @override
  Iterable<(PhotoLayer, Offset)> get photos => [for (final (p, at) in inner.photos) (p, at + box.topLeft - inner.box.topLeft)];

  @override
  void draw(Canvas c, Size size, double t, SceneAssets a) {
    c.clipPath(opening);
    c.translate(-inner.box.left, -inner.box.top);
    inner.paint(c, t, a);
  }
}

// Wall of tickets ---------------------------------------------------------------------------------------------------------------------

Scene _wall(Sheet s) {
  final t = s.telling, l = s.look, f = s.free, halts = t.halts, most = 8, shown = halts.take(halts.length > most ? most - 1 : most).toList();
  final inks = [l.accent, l.paper, Color.lerp(l.accent, l.paper, 0.55)!, Color.lerp(l.accent, l.ink, 0.45)!];
  final top = f.top + 206, rows = (shown.length + (halts.length > shown.length ? 1 : 0) + 1) ~/ 2;
  final height = math.min(s.story ? 270.0 : 250.0, (f.bottom - top) / rows - 26), dice = math.Random(t.title.length);
  final first = top + (f.bottom - top - rows * (height + 26)) * 0.4;
  final all = <(String, String, String)>[
    for (final (i, h) in shown.indexed)
      (
        'NO. ${'${i + 1}'.padLeft(2, '0')}',
        h.name,
        h.at == null ? h.town ?? '' : DateFormat(hasTime(h.at!) ? 'd MMM  HH:mm' : 'd MMM').format(h.at!).toUpperCase(),
      ),
    if (halts.length > shown.length) ('AND', '${halts.length - shown.length} more places', t.month),
  ];
  return s.scene([
    s.drawing((c, z, _) => grain(c, z, l.onGround.withValues(alpha: 0.07), specks: 2200)),
    s.text(t.title, serif(120, l.onGround), Rect.fromLTWH(f.left, f.top, f.width, 130), motions: const [Motion.rise(0.1)]),
    s.text(
      t.words.isNotEmpty ? t.words : t.when,
      t.words.isNotEmpty ? hand(56, l.onGround.withValues(alpha: 0.85)) : typed(28, l.onGround.withValues(alpha: 0.8)),
      Rect.fromLTWH(f.left, f.top + 132, f.width, 56),
      motions: const [Motion.rise(0.3)],
    ),
    for (final (i, (no, name, date)) in all.indexed)
      () {
        final last = i == all.length - 1 && i.isEven, w = last ? 620.0 : 486.0;
        final box = Rect.fromLTWH(
          last ? (1080 - w) / 2 : (i.isEven ? 40 : 1040 - w),
          first + (i ~/ 2) * (height + 26) + (i.isOdd && !last ? 14 : 0),
          w,
          height,
        );
        final color = inks[i % inks.length], ink = color.computeLuminance() > 0.36 ? const Color(0xFF241C14) : const Color(0xFFFFF9EC);
        return Tilted(box, (dice.nextDouble() - 0.5) * 0.018, [
          DrawLayer(Offset.zero & box.size, (c, z, _) {
            sheet(c, ticket(Offset.zero & z, at: z.width - 96, across: false, bite: 16, radius: 14), color, lift: 14);
            dashes(c, Offset(z.width - 96, 26), Offset(z.width - 96, z.height - 26), line(ink.withValues(alpha: 0.45), 3), dash: 8, gap: 9);
            c.save();
            c.translate(z.width - 48, z.height / 2);
            c.rotate(-math.pi / 2);
            words(
              c,
              no,
              typed(26, ink),
              Rect.fromCenter(center: Offset.zero, width: z.height - 40, height: 40),
              stand: Alignment.center,
            );
            c.restore();
            c.drawRRect(
              RRect.fromRectAndRadius(Rect.fromLTWH(14, 14, z.width - 124, z.height - 28), const Radius.circular(8)),
              line(ink.withValues(alpha: 0.35), 2.5),
            );
          }, motions: [Motion.drop(0.4 + i * 0.3)]),
          s.text(name, poster(82, ink), Rect.fromLTWH(34, 30, w - 164, height - 92), lines: 2, least: 0.42, motions: [Motion.drop(0.4 + i * 0.3)]),
          s.text(date, typed(23, ink.withValues(alpha: 0.85)), Rect.fromLTWH(34, height - 58, w - 164, 32), motions: [Motion.drop(0.4 + i * 0.3)]),
        ]);
      }(),
  ], seconds: 4 + all.length * 0.3);
}

bool hasTime(DateTime d) => d.hour != 0 || d.minute != 0;

// Stamps ------------------------------------------------------------------------------------------------------------------------------

Scene _stamps(Sheet s) {
  final t = s.telling, l = s.look, f = s.free, page = s.story ? const Rect.fromLTRB(44, 210, 1036, 1710) : const Rect.fromLTRB(36, 36, 1044, 1314);
  final marks = t.halts.take(9).toList(), dice = math.Random(t.title.length * 7 + marks.length);
  final inks = [l.accent, l.ink, Color.lerp(l.accent, l.ink, 0.5)!, const Color(0xFF2C6E5B)];
  final head = f.top + 210, field = Rect.fromLTRB(page.left + 40, head, page.right - 40, page.bottom - 110);
  // Rows of two and three, so that no line stands straight.
  final rows = <int>[];
  for (var left = math.max(1, marks.length), two = marks.length != 3; left > 0;) {
    final n = math.min(
      left,
      marks.length <= 3
          ? 1
          : two
          ? 2
          : 3,
    );
    rows.add(n);
    left -= n;
    two = !two;
  }
  final tall = field.height / rows.length, out = <Layer>[];
  var i = 0;
  for (final (r, n) in rows.indexed) {
    for (var k = 0; k < n && i < marks.length; k++, i++) {
      final size = math.min(tall * 0.96, field.width / n * (n == 1 ? 0.6 : 0.92)), dx = n == 1 ? (r.isEven ? -110.0 : 110.0) : 0.0;
      final mid = Offset(
        field.left + field.width * (k + 0.5) / n + dx + (dice.nextDouble() - 0.5) * 40,
        field.top + tall * (r + 0.5) + (dice.nextDouble() - 0.5) * 30,
      );
      final ink = inks[i % inks.length],
          kind = i % 4,
          h = marks[i],
          date = h.at == null ? t.stamp : DateFormat('d MMM yy').format(h.at!).toUpperCase();
      out.add(
        s.drawing(
          (c, z, _) => _stamp(c, z, kind, ink.withValues(alpha: 0.86), h, date, l.paper),
          box: Rect.fromCenter(center: mid, width: size, height: size),
          angle: (dice.nextDouble() - 0.5) * 0.07,
          motions: [Motion.drop(0.5 + i * s.beat * 0.7)],
        ),
      );
    }
  }
  return s.scene([
    s.drawing((c, z, _) => sheet(c, rounded(Offset.zero & z, 26), l.paper, lift: 30), box: page, motions: const [Motion.appear(0)]),
    s.drawing(
      (c, z, _) {
        c.clipRRect(RRect.fromRectAndRadius(Offset.zero & z, const Radius.circular(26)));
        for (var k = 0; k < 17; k++) {
          final wave = Path()..moveTo(-40, z.height * (0.06 + k * 0.06));
          for (var x = -40.0; x < z.width + 80; x += 160) {
            wave.relativeQuadraticBezierTo(40, k.isEven ? -46 : 46, 80, 0);
            wave.relativeQuadraticBezierTo(40, k.isEven ? 46 : -46, 80, 0);
          }
          c.drawPath(wave, line(l.accent.withValues(alpha: 0.10), 2));
        }
      },
      box: page,
      motions: const [Motion.appear(0)],
    ),
    s.text(
      t.title,
      serif(104, l.ink),
      Rect.fromLTWH(page.left + 48, f.top + (s.story ? 14 : 10), page.width - 96, 116),
      motions: const [Motion.rise(0.1)],
    ),
    s.text(
      t.words.isNotEmpty ? t.words : t.when,
      t.words.isNotEmpty ? hand(52, l.accent) : typed(26, l.soft),
      Rect.fromLTWH(page.left + 50, f.top + (s.story ? 134 : 124), page.width - 100, 52),
      motions: const [Motion.rise(0.3)],
    ),
    ...out,
    s.text(
      t.halts.length > marks.length
          ? 'and ${t.halts.length - marks.length} more'
          : '${marks.length} ${marks.length == 1 ? 'place' : 'places'}, ${t.days} ${t.days == 1 ? 'day' : 'days'}',
      typed(26, l.soft),
      Rect.fromLTWH(page.left + 48, page.bottom - 74, page.width - 96, 36),
      stand: Alignment.center,
      motions: const [Motion.appear(1)],
    ),
  ], seconds: 4 + marks.length * s.beat * 0.7);
}

void _stamp(Canvas c, Size z, int kind, Color ink, Halt h, String date, Color paper) {
  final m = z.center(Offset.zero),
      r = z.width / 2,
      name = h.name.toUpperCase(),
      thick = line(ink, z.width * 0.018),
      thin = line(ink, z.width * 0.008);
  final town = (h.town ?? '').toUpperCase(), by = h.by?.icon ?? Iconsax.location;
  switch (kind) {
    case 0: // a ring with the name around it
      c.drawCircle(m, r * 0.94, thick);
      c.drawCircle(m, r * 0.64, thin);
      round(c, m, r * 0.79, name, typed(r * 0.17, ink));
      if (town.isNotEmpty && town != name) round(c, m, r * 0.79, town, typed(r * 0.13, ink), bottom: true);
      icon(c, by, m.translate(0, -r * 0.26), r * 0.34, ink);
      words(
        c,
        date,
        typed(r * 0.24, ink),
        Rect.fromCenter(center: m.translate(0, r * 0.16), width: r * 1.1, height: r * 0.3),
        stand: Alignment.center,
      );
    case 1: // a box
      final box = Rect.fromCenter(center: m, width: z.width * 0.96, height: z.width * 0.58);
      c.drawRRect(RRect.fromRectAndRadius(box, Radius.circular(r * 0.09)), thick);
      c.drawRRect(RRect.fromRectAndRadius(box.deflate(z.width * 0.028), Radius.circular(r * 0.06)), thin);
      words(
        c,
        name,
        poster(r * 0.4, ink),
        Rect.fromLTWH(box.left + r * 0.14, box.top + r * 0.12, box.width - r * 0.28, box.height * 0.42),
        stand: Alignment.center,
      );
      c.drawLine(Offset(box.left + r * 0.1, box.center.dy + r * 0.06), Offset(box.right - r * 0.1, box.center.dy + r * 0.06), thin);
      icon(c, by, Offset(box.left + r * 0.36, box.bottom - r * 0.26), r * 0.3, ink);
      words(
        c,
        date,
        typed(r * 0.24, ink),
        Rect.fromLTWH(box.left + r * 0.62, box.bottom - r * 0.44, box.width - r * 0.78, r * 0.34),
        stand: Alignment.center,
      );
    case 2: // an oval
      final oval = Rect.fromCenter(center: m, width: z.width * 0.98, height: z.width * 0.66);
      c.drawOval(oval, thick);
      c.drawOval(oval.deflate(z.width * 0.035), thin);
      words(
        c,
        name,
        serif(r * 0.34, ink),
        Rect.fromCenter(center: m.translate(0, -r * 0.1), width: z.width * 0.74, height: r * 0.42),
        stand: Alignment.center,
      );
      words(
        c,
        date,
        typed(r * 0.19, ink),
        Rect.fromCenter(center: m.translate(0, r * 0.26), width: z.width * 0.6, height: r * 0.24),
        stand: Alignment.center,
      );
      icon(c, by, m.translate(0, -r * 0.44), r * 0.24, ink);
    default: // six corners
      final p = Path();
      for (var i = 0; i < 6; i++) {
        final a = math.pi / 3 * i, o = m + Offset(math.cos(a), math.sin(a)) * r * 0.96;
        i == 0 ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
      }
      c.drawPath(p..close(), thick);
      icon(c, by, m.translate(0, -r * 0.5), r * 0.34, ink);
      words(
        c,
        name,
        poster(r * 0.42, ink),
        Rect.fromCenter(center: m.translate(0, -r * 0.04), width: z.width * 0.8, height: r * 0.44),
        stand: Alignment.center,
      );
      words(
        c,
        date,
        typed(r * 0.2, ink),
        Rect.fromCenter(center: m.translate(0, r * 0.36), width: z.width * 0.6, height: r * 0.26),
        stand: Alignment.center,
      );
      c.drawLine(m.translate(-r * 0.6, r * 0.19), m.translate(r * 0.6, r * 0.19), thin);
  }
}

// Scrapbook ---------------------------------------------------------------------------------------------------------------------------

Scene _scrap(Sheet s) {
  final t = s.telling, l = s.look, f = s.free, k = s.story ? 0.955 : 0.80;
  final names = {for (final h in t.halts) h.name}.toList(), withMap = s.piece != null && t.halts.where((h) => h.placed).length > 1;
  final list = names.take(5).toList(), o = Offset(0, f.top);
  Rect at(double x, double y, double w, double h) => Rect.fromLTWH(x, o.dy + y * k, w * (s.story ? 1 : 0.9), h * k);
  final a = at(70, 204, 560, 450), b = at(560, 470, 440, 540), c0 = at(80, 720, 430, 330), d = at(540, 1050, 450, 340), note = at(76, 1080, 420, 320);
  List<Layer> taped(int i, Rect box, double turn, double when, Alignment corner) => [
    Tilted(box, turn, [
      DrawLayer(
        Offset.zero & box.size,
        (c, z, _) => sheet(c, Path()..addRect(Offset.zero & z), const Color(0xFFFFFFFF), lift: 14),
        motions: [Motion.drop(when)],
      ),
      s.picture(i, (Offset.zero & box.size).deflate(14), motions: [Motion.drop(when)]),
      DrawLayer(
        Offset.zero & box.size,
        (c, z, _) => tape(c, corner.withinRect(Offset.zero & z), corner.x * corner.y > 0 ? -0.6 : 0.6),
        motions: [Motion.appear(when + 0.25)],
      ),
    ]),
  ];
  return s.scene([
    s.drawing((c, z, _) {
      grain(c, z, l.onGround.withValues(alpha: 0.08), specks: 2600);
      c.save();
      c.translate(z.width * 0.62, f.top - 60);
      c.rotate(0.05);
      c.drawPath(torn(const Rect.fromLTWH(0, 0, 620, 520), 11), fill(Color.lerp(l.ground, l.accent, 0.35)!));
      c.restore();
    }),
    s.text(t.title, hand(170, l.onGround), Rect.fromLTWH(f.left, o.dy, f.width * 0.92, 170 * k), angle: -0.007, motions: const [Motion.rise(0.1)]),
    s.drawing(
      (c, z, _) {
        final p = Path()..moveTo(0, z.height / 2);
        p.quadraticBezierTo(z.width * 0.3, 0, z.width * 0.55, z.height * 0.5);
        p.quadraticBezierTo(z.width * 0.8, z.height, z.width, z.height * 0.3);
        c.drawPath(p, line(l.accent, 9));
      },
      box: Rect.fromLTWH(f.left, o.dy + 158 * k, 420, 26),
      motions: const [Motion.appear(0.4)],
    ),
    ...taped(0, a, -0.010, 0.6, Alignment.topLeft),
    ...taped(1, b, 0.012, 0.6 + s.beat, Alignment.topRight),
    if (withMap)
      () {
        final map = s.map(Offset.zero & c0.size, l.ground.computeLuminance() < 0.3 ? MapInk.sea : MapInk.paper, names: false, size: 0.72);
        return Tilted(c0, -0.014, [
          DrawLayer(
            Offset.zero & c0.size,
            (c, z, _) => sheet(c, torn(Offset.zero & z, 5), const Color(0xFFFBF6EA), lift: 12),
            motions: [Motion.drop(0.6 + 2 * s.beat)],
          ),
          ClipLayer(
            (Offset.zero & c0.size).deflate(16),
            torn(Offset.zero & (Offset.zero & c0.size).deflate(16).size, 6),
            map!,
            motions: [Motion.drop(0.6 + 2 * s.beat)],
          ),
        ]);
      }()
    else
      ...taped(3, c0, -0.012, 0.6 + 2 * s.beat, Alignment.topLeft),
    if (withMap)
      s.credit(
        l.onGround,
        l.ground,
        at: Alignment.bottomRight,
        within: Rect.fromLTRB(f.left, f.top, f.right - 6, s.story ? f.bottom + 34 : f.bottom + 40),
      ),
    ...taped(2, d, 0.008, 0.6 + 3 * s.beat, Alignment.topRight),
    Tilted(note, -0.008, [
      DrawLayer(Offset.zero & note.size, (c, z, _) {
        sheet(c, torn(Offset.zero & z, 9), l.paper, lift: 12);
        for (var y = 74.0; y < z.height - 20; y += 52 * k) {
          c.drawLine(Offset(20, y), Offset(z.width - 20, y), line(l.accent.withValues(alpha: 0.20), 2));
        }
      }, motions: [Motion.drop(0.6 + 4 * s.beat)]),
      if (t.words.isNotEmpty)
        s.text(
          t.words,
          hand(60 * k, l.ink, height: 1.06),
          Rect.fromLTWH(34, 26, note.width - 68, note.height - 52),
          lines: 5,
          stand: Alignment.topLeft,
          motions: [Motion.appear(0.9 + 4 * s.beat)],
        )
      else
        for (final (i, n) in list.indexed)
          s.text(
            n,
            hand(52 * k, l.ink),
            Rect.fromLTWH(34, 22 + i * 54 * k, note.width - 68, 52 * k),
            motions: [Motion.appear(0.9 + 4 * s.beat + i * 0.12)],
          ),
    ]),
    s.text(
      t.when,
      typed(26, l.onGround.withValues(alpha: 0.75)),
      Rect.fromLTWH(f.left, f.bottom - 34, f.width, 34),
      stand: Alignment.center,
      motions: const [Motion.appear(1)],
    ),
  ], seconds: 5 * s.beat + 5);
}

final paperOnes = <Template>[
  Template(
    id: 'pass',
    name: 'Boarding pass',
    icon: Iconsax.airplane,
    looks: const [
      Look('Sea', ground: Color(0xFF2F6F73), paper: Color(0xFFFBF8F1), ink: Color(0xFF1E2A2E), soft: Color(0xFF6D7A7D), accent: Color(0xFFE2673F)),
      Look('Night', ground: Color(0xFF0E1420), paper: Color(0xFF1C2536), ink: Color(0xFFF7F3EA), soft: Color(0xFF9AA8BD), accent: Color(0xFFFFC24B)),
      Look(
        'Coral',
        ground: Color(0xFFF0A58C),
        paper: Color(0xFFFFFDF8),
        ink: Color(0xFF3A2220),
        soft: Color(0xFF8A6A64),
        accent: Color(0xFF9B2F4F),
        wash: warm,
      ),
    ],
    slots: (t, s) => [Slot(Role.wide, s == SceneShape.story ? 1.68 : 2.18)],
    build: _pass,
    fits: (t) => rideOf(t) != null,
  ),
  Template(
    id: 'stamps',
    name: 'Stamps',
    icon: Iconsax.verify,
    looks: const [
      Look('Page', ground: Color(0xFF7A2E2A), paper: Color(0xFFF8F1E0), ink: Color(0xFF24375A), soft: Color(0xFF7B7161), accent: Color(0xFFB03A2E)),
      Look('Blue', ground: Color(0xFF1F3657), paper: Color(0xFFEFF3F1), ink: Color(0xFF7A2747), soft: Color(0xFF6C7884), accent: Color(0xFF1F5C9A)),
      Look('Green', ground: Color(0xFFDCD3BC), paper: Color(0xFFFFFCF2), ink: Color(0xFF3B3A34), soft: Color(0xFF7E7A6C), accent: Color(0xFF2C6E5B)),
    ],
    slots: (t, s) => const [],
    build: _stamps,
    fits: (t) => t.halts.length > 1,
  ),
  Template(
    id: 'tickets',
    name: 'Ticket wall',
    icon: Iconsax.ticket,
    looks: const [
      Look('Brick', ground: Color(0xFFF3E7D3), paper: Color(0xFFF7C873), ink: Color(0xFF3A2116), soft: Color(0xFF7C6650), accent: Color(0xFFBF4A2B)),
      Look('Ink', ground: Color(0xFF17202E), paper: Color(0xFFE9E2D0), ink: Color(0xFF0E1420), soft: Color(0xFF9AA8BD), accent: Color(0xFF3F8F8A)),
      Look('Mint', ground: Color(0xFFDCEBE3), paper: Color(0xFFFFFFFF), ink: Color(0xFF143B35), soft: Color(0xFF5C7B74), accent: Color(0xFF2C7A6B)),
    ],
    slots: (t, s) => const [],
    build: _wall,
    fits: (t) => t.halts.length > 1,
  ),
  Template(
    id: 'scrap',
    name: 'Scrapbook',
    icon: Iconsax.scissor,
    looks: const [
      Look(
        'Kraft',
        ground: Color(0xFFD9BE97),
        paper: Color(0xFFFFFBF0),
        ink: Color(0xFF3A2C1B),
        soft: Color(0xFF7C6A50),
        accent: Color(0xFFB4532A),
        wash: warm,
      ),
      Look('Slate', ground: Color(0xFF2B3440), paper: Color(0xFFFBF7EC), ink: Color(0xFF26303B), soft: Color(0xFFA9B4C0), accent: Color(0xFFE0A63F)),
      Look(
        'Blush',
        ground: Color(0xFFF3D9D0),
        paper: Color(0xFFFFFFFF),
        ink: Color(0xFF45303A),
        soft: Color(0xFF8B727B),
        accent: Color(0xFFC2566A),
        wash: faded,
      ),
    ],
    slots: (t, s) => [
      const Slot(Role.wide, 1.24),
      const Slot(Role.person, 0.8),
      const Slot(Role.food, 1.34, optional: true),
      const Slot(Role.detail, 1.32, optional: true),
    ],
    build: _scrap,
    view: (t, s) => Sheet.viewOf(t, s == SceneShape.story ? const Size(430, 330) : const Size(387, 264)),
  ),
];
