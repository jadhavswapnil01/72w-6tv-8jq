// lib/features/flex/templates/photo_ones.dart
//
// Templates that live from the photos: one large one, four in a grid, a strip of film, a pile of instant photos, a cover, a postcard.
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../look.dart';
import '../scene.dart';
import '../telling.dart';
import '../template.dart';

/// Darkness behind words on a photo.
Layer shade(Sheet s, {bool top = false, bool bottom = false, double strength = 0.72}) => s.drawing((c, size, _) {
  void band(Rect r, Alignment a, Alignment b) => c.drawRect(
    r,
    Paint()
      ..shader = LinearGradient(
        begin: a,
        end: b,
        colors: [
          for (final k in const [1.0, 0.72, 0.32, 0.0]) Colors.black.withValues(alpha: strength * k),
        ],
        stops: const [0, 0.35, 0.7, 1],
      ).createShader(r),
  );
  if (top) band(Rect.fromLTWH(0, 0, size.width, size.height * 0.46), Alignment.topCenter, Alignment.bottomCenter);
  if (bottom) band(Rect.fromLTWH(0, size.height * 0.48, size.width, size.height * 0.52), Alignment.bottomCenter, Alignment.topCenter);
});

/// "Ooty, Tamil Nadu" under a place's own name; empty when it would say the same twice.
String townOf(Telling t) => t.towns.length == 1 && t.towns.first != t.title ? t.towns.first : '';

String _under(Telling t) => [townOf(t), t.when].where((x) => x.isNotEmpty).join('   ');

const _light = Look(
  'Light',
  ground: Color(0xFFF7F3EA),
  paper: Color(0xFFFFFFFF),
  ink: Color(0xFF1E2226),
  soft: Color(0xFF6D6A62),
  accent: Color(0xFFD0603A),
);

// One photo ---------------------------------------------------------------------------------------------------------------------------

Scene _clean(Sheet s) {
  final t = s.telling, f = s.free;
  switch (s.at) {
    case 1: // in a frame of paper
      final below = s.story ? 330.0 : 270.0, photo = Rect.fromLTRB(f.left, f.top, f.right, f.bottom - below);
      return s.scene([
        s.picture(0, photo, motions: const [Motion.appear(0, seconds: 0.8)]),
        s.text(t.title, serif(100, s.look.ink), Rect.fromLTWH(f.left, photo.bottom + 34, f.width, 120), motions: const [Motion.rise(0.7)]),
        s.text(
          _under(t),
          sans(32, s.look.soft, weight: FontWeight.w500, spacing: 0.5),
          Rect.fromLTWH(f.left, photo.bottom + 158, f.width, 44),
          motions: const [Motion.rise(1.0)],
        ),
        if (t.words.isNotEmpty)
          s.text(
            t.words,
            hand(70, s.look.accent),
            Rect.fromLTWH(f.left, photo.bottom + 210, f.width, 100),
            lines: 2,
            motions: const [Motion.appear(1.4, seconds: 0.9)],
          ),
      ], seconds: 7);
    case 2: // one loud word
      return s.scene([
        s.picture(0, s.whole),
        shade(s, top: true, bottom: true, strength: 0.6),
        s.text(
          t.title.toUpperCase(),
          poster(460, Colors.white),
          Rect.fromLTWH(f.left, f.top, f.width, 440),
          least: 0.2,
          stand: Alignment.topLeft,
          motions: const [Motion.rise(0.3)],
        ),
        if (t.words.isNotEmpty)
          s.text(
            t.words,
            hand(84, s.look.accent),
            Rect.fromLTWH(f.left, f.bottom - 210, f.width, 120),
            lines: 2,
            stand: Alignment.bottomLeft,
            motions: const [Motion.appear(1.1)],
          ),
        s.drawing(
          (c, z, _) => c.drawRect(Offset.zero & z, fill(Colors.white)),
          box: Rect.fromLTWH(f.left, f.bottom - 70, f.width, 3),
          motions: const [Motion.appear(0.8)],
        ),
        s.text(
          _under(t),
          sans(32, Colors.white, weight: FontWeight.w600, spacing: 1),
          Rect.fromLTWH(f.left, f.bottom - 52, f.width, 48),
          motions: const [Motion.appear(0.9)],
        ),
      ], seconds: 7);
    default: // the photo, and its name
      return s.scene([
        s.picture(0, s.whole),
        shade(s, bottom: true),
        if (t.words.isNotEmpty)
          s.text(
            t.words,
            hand(80, s.look.accent),
            Rect.fromLTWH(f.left, f.bottom - 420, f.width, 170),
            lines: 2,
            stand: Alignment.bottomLeft,
            motions: const [Motion.appear(1.2, seconds: 0.9)],
          ),
        s.text(
          t.title,
          serif(132, Colors.white),
          Rect.fromLTWH(f.left, f.bottom - 240, f.width, 170),
          stand: Alignment.bottomLeft,
          motions: const [Motion.rise(0.4)],
        ),
        s.text(
          _under(t),
          sans(34, const Color(0xF2FFFFFF), weight: FontWeight.w600, spacing: 0.6),
          Rect.fromLTWH(f.left, f.bottom - 50, f.width, 48),
          motions: const [Motion.rise(0.7)],
        ),
      ], seconds: 7);
  }
}

// Four frames -------------------------------------------------------------------------------------------------------------------------

Scene _four(Sheet s) {
  final t = s.telling, inset = s.at == 2;
  final field = inset ? Rect.fromLTRB(48, s.story ? 250 : 48, 1032, s.story ? 1670 : 1302) : s.whole;
  const gap = 14.0;
  final w = (field.width - gap) / 2, h = (field.height - gap) / 2, mid = field.center, r = s.story ? 178.0 : 160.0;
  return s.scene([
    for (var i = 0; i < 4; i++)
      s.picture(
        i,
        Rect.fromLTWH(field.left + (i.isOdd ? w + gap : 0), field.top + (i > 1 ? h + gap : 0), w, h),
        radius: inset ? 28 : 0,
        motions: [Motion.drop(i * s.beat)],
      ),
    s.drawing(
      (c, z, _) {
        sheet(c, Path()..addOval(Offset.zero & z), s.look.paper);
        c.drawCircle(z.center(Offset.zero), z.width / 2 - 14, line(s.look.accent, 3));
      },
      box: Rect.fromCircle(center: mid, radius: r),
      motions: [Motion.drop(4 * s.beat)],
    ),
    s.text(
      t.title,
      hand(92, s.look.ink, height: 0.82),
      Rect.fromCenter(center: mid.translate(0, -16), width: r * 1.5, height: r * 0.95),
      lines: 2,
      stand: Alignment.center,
      motions: [Motion.appear(4 * s.beat + 0.2)],
    ),
    s.text(
      t.stamp,
      typed(26, s.look.accent),
      Rect.fromCenter(center: mid.translate(0, r * 0.62), width: r * 1.2, height: 34),
      stand: Alignment.center,
      motions: [Motion.appear(4 * s.beat + 0.4)],
    ),
  ], seconds: 4 * s.beat + 4);
}

// Film strip --------------------------------------------------------------------------------------------------------------------------

Scene _strip(Sheet s) {
  final t = s.telling, n = s.story ? 3 : 2, tall = s.story ? 520.0 : 540.0;
  const wide = 780.0, side = 92.0, gap = 34.0;
  const orange = Color(0xFFF2A03D);
  final film = s.at == 1 ? const Color(0xFF5B2A17) : const Color(0xFF121110);
  final top = (s.shape.height - n * tall - (n - 1) * gap) / 2, left = (s.shape.width - wide) / 2;
  final mark = [t.title.toUpperCase(), t.stamp].where((x) => x.isNotEmpty).join('  ');
  // One layer, so that the strip lies askew as a whole.
  return s.scene([
    if (s.at == 2 && s.photo(0) != null) ...[
      s.picture(0, s.whole),
      s.drawing((c, z, _) => c.drawRect(Offset.zero & z, fill(const Color(0xB3101214)))),
    ] else
      s.drawing((c, z, _) => grain(c, z, s.look.ink.withValues(alpha: 0.05))),
    Tilted(s.whole, -0.012, [
      s.drawing((c, z, _) {
        final strip = Rect.fromLTRB(left, -200, left + wide, s.shape.height + 200);
        sheet(c, Path()..addRect(strip), film, lift: 26);
        for (var y = -190.0; y < s.shape.height + 200; y += 62) {
          for (final x in [strip.left + 22, strip.right - 22 - 40]) {
            c.drawRRect(
              RRect.fromRectAndRadius(Rect.fromLTWH(x, y, 40, 30), const Radius.circular(7)),
              fill(s.at == 2 ? const Color(0xFF2B2D30) : s.look.ground),
            );
          }
        }
      }),
      for (var i = 0; i < n; i++) ...[
        s.picture(
          i,
          Rect.fromLTWH(left + side, top + i * (tall + gap), wide - side * 2, tall),
          radius: 8,
          motions: [Motion.appear(0.3 + i * s.beat)],
        ),
        s.text(
          '$mark   ${18 + i}A',
          typed(19, orange, spacing: 1),
          Rect.fromLTWH(left + side, top + i * (tall + gap) + tall + 3, wide - side * 2, 28),
        ),
      ],
    ]),
    if (t.words.isNotEmpty) ...[
      s.drawing(
        (c, z, _) => sheet(c, torn(Offset.zero & z, 4), s.look.paper),
        box: Rect.fromLTWH(s.free.left - 10, s.free.bottom - 150, 700, 150),
        angle: -0.008,
        motions: [Motion.drop(0.6 + n * s.beat)],
      ),
      s.text(
        t.words,
        hand(66, s.look.ink),
        Rect.fromLTWH(s.free.left + 26, s.free.bottom - 136, 630, 122),
        lines: 2,
        angle: -0.008,
        motions: [Motion.appear(0.8 + n * s.beat)],
      ),
    ],
  ], seconds: n * s.beat + 5);
}

/// Several layers turned together.
class Tilted extends Layer {
  Tilted(super.box, double turn, this.layers) : super(angle: turn);

  final List<Layer> layers;

  @override
  Iterable<(PhotoLayer, Offset)> get photos => [
    for (final l in layers)
      for (final (p, at) in l.photos) (p, at + box.topLeft),
  ];

  @override
  String? get says => [for (final l in layers) ?l.says].firstOrNull;

  @override
  void draw(Canvas c, Size size, double t, SceneAssets a) {
    for (final l in layers) {
      l.paint(c, t, a);
    }
  }
}

// Instant photos ----------------------------------------------------------------------------------------------------------------------

/// Where each photo of a pile lies: its middle as parts of the sheet, its turn, its width.
const _pile = <int, List<(double, double, double, double)>>{
  1: [(0.5, 0.54, -0.008, 800)],
  2: [(0.40, 0.42, -0.018, 640), (0.60, 0.68, 0.014, 640)],
  3: [(0.36, 0.37, -0.02, 560), (0.66, 0.54, 0.016, 560), (0.38, 0.73, -0.01, 560)],
  4: [(0.33, 0.36, -0.022, 520), (0.68, 0.44, 0.014, 520), (0.32, 0.63, 0.012, 520), (0.67, 0.72, -0.016, 520)],
  5: [(0.31, 0.34, -0.022, 480), (0.70, 0.38, 0.016, 480), (0.50, 0.55, -0.006, 500), (0.29, 0.73, 0.014, 480), (0.71, 0.75, -0.014, 480)],
};

/// An instant photo with its place written under it.
List<Layer> instant(
  Sheet s,
  Placed? p,
  int i,
  Offset mid,
  double width,
  double turn, {
  double at = 0,
  Color paper = const Color(0xFFFDFCF8),
  Color ink = const Color(0xFF2B2B2B),
}) {
  final height = width * 1.18, box = Rect.fromCenter(center: mid, width: width, height: height), edge = width * 0.055;
  return [
    Tilted(box, turn, [
      DrawLayer(Offset.zero & box.size, (c, z, _) => sheet(c, rounded(Offset.zero & z, 6), paper, lift: 18), motions: [Motion.drop(at)]),
      s.frame(p, i, Rect.fromLTWH(edge, edge, width - edge * 2, height * 0.77), motions: [Motion.drop(at)]),
      if ((p?.caption ?? '').isNotEmpty)
        s.text(
          p!.caption,
          hand(width * 0.105, ink),
          Rect.fromLTWH(edge, height * 0.835, width - edge * 2, height * 0.13),
          stand: Alignment.center,
          motions: [Motion.appear(at + 0.3)],
        ),
    ]),
  ];
}

Scene _pileOf(Sheet s) {
  final t = s.telling, got = s.there, n = got.length.clamp(1, 5), k = s.story ? 1.0 : 0.76;
  final area = s.story ? const Rect.fromLTWH(0, 150, 1080, 1540) : const Rect.fromLTWH(0, 40, 1080, 1290);
  final f = s.free;
  return s.scene([
    s.drawing((c, z, _) => grain(c, z, s.look.onGround.withValues(alpha: 0.06), specks: 2200)),
    s.text(
      t.title,
      hand(150, s.look.onGround),
      Rect.fromLTWH(f.left, f.top - (s.story ? 34 : 20), f.width, s.story ? 156 : 120),
      stand: Alignment.center,
      angle: -0.006,
      motions: const [Motion.rise(0.1)],
    ),
    for (final (i, (x, y, turn, w)) in _pile[n]!.indexed)
      ...instant(s, got.elementAtOrNull(i), i, Offset(area.left + area.width * x, area.top + area.height * y), w * k, turn, at: 0.5 + i * s.beat),
    s.text(
      t.words.isNotEmpty ? t.words : t.when,
      t.words.isNotEmpty ? hand(62, s.look.accent) : typed(30, s.look.onGround.withValues(alpha: 0.75)),
      Rect.fromLTWH(f.left, f.bottom - 72, f.width, 72),
      stand: Alignment.bottomCenter,
      motions: [Motion.appear(0.8 + n * s.beat)],
    ),
  ], seconds: n * s.beat + 5);
}

// Cover of a magazine -----------------------------------------------------------------------------------------------------------------

Scene _cover(Sheet s) {
  final t = s.telling, f = s.free, numbers = t.numbers.take(3).toList();
  final head = s.at == 1 ? s.look.accent : Colors.white,
      issue = [t.month, if (t.days > 0) '${t.days} ${t.days == 1 ? 'DAY' : 'DAYS'}'].where((x) => x.isNotEmpty).toList();
  return s.scene([
    s.picture(0, s.whole),
    shade(s, top: true, bottom: true, strength: 0.55),
    s.text(
      (t.towns.length == 1 ? t.towns.first : t.title).toUpperCase(),
      s.at == 2 ? serif(330, head, height: 0.95) : poster(420, head),
      Rect.fromLTWH(f.left - 6, f.top + (s.at == 2 ? 40 : 76), f.width + 12, s.story ? 330 : 290),
      least: 0.18,
      stand: Alignment.center,
      motions: const [Motion.rise(0.2)],
    ),
    s.text(
      issue.firstOrNull ?? '',
      sans(26, Colors.white, weight: FontWeight.w700, spacing: 4),
      Rect.fromLTWH(f.left, f.top - 6, 600, 36),
      motions: const [Motion.appear(0.6)],
    ),
    if (issue.length > 1)
      s.text(
        issue[1],
        sans(26, Colors.white, weight: FontWeight.w700, spacing: 4),
        Rect.fromLTWH(f.right - 300, f.top - 6, 300, 36),
        stand: Alignment.centerRight,
        motions: const [Motion.appear(0.6)],
      ),
    for (final (i, (value, what)) in numbers.indexed) ...[
      s.drawing(
        (c, z, _) => counted(c, Offset.zero & z, value, what, poster(124, s.look.accent), sans(40, Colors.white, weight: FontWeight.w700)),
        box: Rect.fromLTWH(f.left, f.bottom - 136 * (numbers.length - i) + 12, f.width - 250, 116),
        motions: [Motion.rise(0.9 + i * 0.25)],
      ),
    ],
    if (t.words.isNotEmpty)
      s.text(
        '"${t.words}"',
        serif(64, Colors.white),
        Rect.fromLTWH(f.left, f.bottom - 136 * numbers.length - 216, f.width * 0.8, 200),
        lines: 3,
        stand: Alignment.bottomLeft,
        motions: const [Motion.rise(1.4)],
      ),
    s.drawing(
      (c, z, _) {
        c.drawRect(Offset.zero & z, fill(Colors.white));
        bars(c, Rect.fromLTWH(14, 14, z.width - 28, z.height - 50), const Color(0xFF111111), t.title.length + t.days);
        words(c, t.stamp, typed(22, const Color(0xFF111111)), Rect.fromLTWH(14, z.height - 34, z.width - 28, 28), stand: Alignment.center);
      },
      box: Rect.fromLTWH(f.right - 210, f.bottom - 150, 210, 150),
      motions: const [Motion.appear(1.6)],
    ),
  ], seconds: 8);
}

// Postcard ----------------------------------------------------------------------------------------------------------------------------

Scene _postcard(Sheet s) {
  final t = s.telling, l = s.look, f = s.free;
  final front = s.story ? Rect.fromLTWH(70, f.top, 940, 690) : const Rect.fromLTWH(70, 60, 940, 640);
  final back = s.story ? Rect.fromLTWH(60, f.bottom - 660, 960, 640) : const Rect.fromLTWH(60, 690, 960, 600);
  final places = {for (final h in t.halts) h.name}.toList();
  final letter = t.words.isNotEmpty
      ? t.words
      : places.length > 1
      ? 'We saw ${places.take(3).join(', ')}${places.length > 3 ? ' and more' : ''}'
      : 'Wish you were here';
  return s.scene([
    s.drawing((c, z, _) => grain(c, z, l.onGround.withValues(alpha: 0.07), specks: 2000)),
    Tilted(front, -0.007, [
      DrawLayer(Offset.zero & front.size, (c, z, _) => sheet(c, rounded(Offset.zero & z, 10), l.paper, lift: 22), motions: const [Motion.drop(0)]),
      s.picture(0, Rect.fromLTWH(26, 26, front.width - 52, front.height - 52), motions: const [Motion.drop(0)]),
      s.text('Greetings from', hand(74, Colors.white), Rect.fromLTWH(64, front.height - 268, 700, 80), motions: const [Motion.appear(0.7)]),
      s.text(
        // From one place, as on a real one: where the picture was taken.
        (t.towns.length == 1 ? t.towns.first : (t.plain ? s.photo(0)?.town : null) ?? t.title).toUpperCase(),
        poster(170, Colors.white, spacing: 2),
        Rect.fromLTWH(62, front.height - 200, front.width - 130, 160),
        motions: const [Motion.rise(0.9)],
      ),
    ]),
    Tilted(back, 0.009, [
      DrawLayer(Offset.zero & back.size, (c, z, _) {
        sheet(c, rounded(Offset.zero & z, 10), l.paper, lift: 22);
        grain(c, z, l.ink.withValues(alpha: 0.05), seed: 3, specks: 700);
        c.drawLine(Offset(z.width * 0.58, 50), Offset(z.width * 0.58, z.height - 50), line(l.ink.withValues(alpha: 0.25), 3));
        for (var i = 0; i < 3; i++) {
          c.drawLine(
            Offset(z.width * 0.63, z.height * (0.60 + i * 0.13)),
            Offset(z.width - 50, z.height * (0.60 + i * 0.13)),
            line(l.ink.withValues(alpha: 0.25), 3),
          );
        }
      }, motions: const [Motion.drop(1.4)]),
      s.text(
        letter,
        hand(68, l.ink, height: 1.08),
        Rect.fromLTWH(46, 56, back.width * 0.58 - 90, back.height - 180),
        lines: 6,
        stand: Alignment.topLeft,
        least: 0.5,
        motions: const [Motion.appear(1.9, seconds: 1)],
      ),
      s.text(t.when, typed(24, l.soft), Rect.fromLTWH(46, back.height - 84, back.width * 0.58 - 90, 40), motions: const [Motion.appear(2.1)]),
      DrawLayer(
        Rect.fromLTWH(back.width - 226, 44, 180, 220),
        (c, z, _) => c.drawPath(toothed(Offset.zero & z), fill(Color.lerp(l.paper, l.accent, 0.12)!)),
        motions: const [Motion.drop(2)],
      ),
      s.frame(s.photo(1) ?? s.photo(0), 1, Rect.fromLTWH(back.width - 210, 60, 148, 188), motions: const [Motion.drop(2)]),
      DrawLayer(
        Offset.zero & back.size,
        (c, z, _) => postmark(c, Offset(z.width * 0.655, 170), 84, l.accent.withValues(alpha: 0.75), t.towns.firstOrNull ?? t.title, t.stamp),
        motions: const [Motion.drop(2.5)],
      ),
      s.text(
        'To everyone at home',
        hand(56, l.ink),
        Rect.fromLTWH(back.width * 0.63, back.height * 0.49, back.width * 0.37 - 50, 62),
        motions: const [Motion.appear(2.2)],
      ),
    ]),
  ], seconds: 8);
}

List<Slot> _one(Telling t, SceneShape s) => [Slot(Role.wide, s.size.aspectRatio)];

final photoOnes = <Template>[
  Template(
    id: 'clean',
    name: 'One photo',
    icon: Iconsax.image,
    looks: const [
      Look('Golden', ground: Color(0xFF101214), paper: Color(0xFFFFFFFF), ink: Color(0xFFFFFFFF), soft: Color(0xFFD8D8D8), accent: Color(0xFFFFD27A)),
      _light,
      Look(
        'Loud',
        ground: Color(0xFF101214),
        paper: Color(0xFFFFFFFF),
        ink: Color(0xFFFFFFFF),
        soft: Color(0xFFD8D8D8),
        accent: Color(0xFFFFE14D),
        wash: warm,
      ),
    ],
    slots: _one,
    build: _clean,
  ),
  Template(
    id: 'four',
    name: 'Four frames',
    icon: Iconsax.element_3,
    looks: const [
      _light,
      Look('Dark', ground: Color(0xFF111316), paper: Color(0xFF111316), ink: Color(0xFFFDFBF6), soft: Color(0xFFB4B7BC), accent: Color(0xFFFFC24B)),
      Look(
        'Sand',
        ground: Color(0xFFE9DCC5),
        paper: Color(0xFFFBF6EA),
        ink: Color(0xFF3A2C1B),
        soft: Color(0xFF7C6A50),
        accent: Color(0xFFB4532A),
        wash: warm,
      ),
    ],
    slots: (t, s) => [
      for (final r in const [Role.wide, Role.person, Role.food, Role.detail]) Slot(r, s == SceneShape.story ? 0.56 : 0.8),
    ],
    build: _four,
  ),
  Template(
    id: 'pile',
    name: 'Instant photos',
    icon: Iconsax.gallery,
    looks: const [
      Look(
        'Kraft',
        ground: Color(0xFFCDAE86),
        paper: Color(0xFFFDFCF8),
        ink: Color(0xFF2B2B2B),
        soft: Color(0xFF6B5638),
        accent: Color(0xFF8A2F1B),
        wash: warm,
      ),
      Look(
        'Linen',
        ground: Color(0xFFEDE8DF),
        paper: Color(0xFFFDFCF8),
        ink: Color(0xFF2B2B2B),
        soft: Color(0xFF77716A),
        accent: Color(0xFF2F6F73),
        wash: faded,
      ),
      Look('Night', ground: Color(0xFF1D2A3A), paper: Color(0xFFFDFCF8), ink: Color(0xFF2B2B2B), soft: Color(0xFFB6C2D0), accent: Color(0xFFFFC24B)),
    ],
    slots: (t, s) => [
      for (final (i, r) in const [Role.wide, Role.person, Role.any, Role.food, Role.detail].indexed) Slot(r, 0.98, optional: i > 0),
    ],
    build: _pileOf,
  ),
  Template(
    id: 'strip',
    name: 'Film strip',
    icon: Iconsax.video_vertical,
    looks: const [
      Look(
        'Black',
        ground: Color(0xFFEFE7D8),
        paper: Color(0xFFFFFDF7),
        ink: Color(0xFF231F1A),
        soft: Color(0xFF6D6353),
        accent: Color(0xFFB4532A),
        wash: warm,
      ),
      Look(
        'Brown',
        ground: Color(0xFFF0C98B),
        paper: Color(0xFFFFFDF7),
        ink: Color(0xFF3B1D10),
        soft: Color(0xFF7D4B2A),
        accent: Color(0xFF8A2F1B),
        wash: faded,
      ),
      Look('Night', ground: Color(0xFF16181B), paper: Color(0xFFFFFDF7), ink: Color(0xFF231F1A), soft: Color(0xFFB4B7BC), accent: Color(0xFFF2A03D)),
    ],
    slots: (t, s) => [
      for (final r in s == SceneShape.story ? const [Role.wide, Role.person, Role.detail] : const [Role.wide, Role.person]) Slot(r, 1.14),
    ],
    build: _strip,
  ),
  Template(
    id: 'cover',
    name: 'Cover',
    icon: Iconsax.book_1,
    looks: const [
      Look('White', ground: Color(0xFF101214), paper: Color(0xFFFFFFFF), ink: Color(0xFFFFFFFF), soft: Color(0xFFE2E2E2), accent: Color(0xFFFFD84D)),
      Look('Red', ground: Color(0xFF101214), paper: Color(0xFFFFFFFF), ink: Color(0xFFFFFFFF), soft: Color(0xFFE2E2E2), accent: Color(0xFFFF5A3C)),
      Look(
        'Classic',
        ground: Color(0xFF101214),
        paper: Color(0xFFFFFFFF),
        ink: Color(0xFFFFFFFF),
        soft: Color(0xFFE2E2E2),
        accent: Color(0xFFF4E3C1),
        wash: greys,
      ),
    ],
    slots: (t, s) => [Slot(Role.person, s.size.aspectRatio, or: Role.wide)],
    build: _cover,
  ),
  Template(
    id: 'postcard',
    name: 'Postcard',
    icon: Iconsax.sms,
    looks: const [
      Look(
        'Teal',
        ground: Color(0xFF2F6F73),
        paper: Color(0xFFFBF6EA),
        ink: Color(0xFF26343A),
        soft: Color(0xFF6C7A7D),
        accent: Color(0xFFB4532A),
        wash: warm,
      ),
      Look(
        'Wood',
        ground: Color(0xFF8C5A3C),
        paper: Color(0xFFFFFAF0),
        ink: Color(0xFF38261A),
        soft: Color(0xFF84705E),
        accent: Color(0xFF1F5C7A),
        wash: faded,
      ),
      Look('Rose', ground: Color(0xFFF1C9BE), paper: Color(0xFFFFFFFF), ink: Color(0xFF3A2630), soft: Color(0xFF8B727B), accent: Color(0xFF9B2F4F)),
    ],
    slots: (t, s) => const [Slot(Role.wide, 1.42), Slot(Role.any, 0.79, optional: true)],
    build: _postcard,
  ),
];
