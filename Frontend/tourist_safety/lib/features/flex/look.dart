// lib/features/flex/look.dart
//
// The looks a picture comes in, its letters, and the small things of paper it is made of: cards, tape, stamps, tickets.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// The colours of one look. [wash] is laid over every photo in it, so that photos of different hours belong together.
@immutable
class Look {
  const Look(this.name, {required this.ground, required this.paper, required this.ink, required this.soft, required this.accent, this.wash});

  final String name;

  /// Behind everything, the cards on it, the words on them, quieter words, the one colour that stands out.
  final Color ground, paper, ink, soft, accent;
  final ColorFilter? wash;

  /// Words on the bare ground.
  Color get onGround => ground.computeLuminance() > 0.42 ? const Color(0xFF1E2226) : const Color(0xFFFDFBF6);
}

/// A little warmer and softer, as printed.
const warm = ColorFilter.matrix([1.04, 0.03, 0, 0, 6, 0.01, 1.0, 0, 0, 2, 0, 0.02, 0.92, 0, 0, 0, 0, 0, 1, 0]);

/// Bleached, like a photo from a drawer.
const faded = ColorFilter.matrix([0.86, 0.08, 0.02, 0, 22, 0.04, 0.86, 0.04, 0, 18, 0.04, 0.08, 0.78, 0, 24, 0, 0, 0, 1, 0]);

const greys = ColorFilter.matrix([0.30, 0.59, 0.11, 0, 0, 0.30, 0.59, 0.11, 0, 0, 0.30, 0.59, 0.11, 0, 0, 0, 0, 0, 1, 0]);

const _fallback = ['Inter', 'Noto Sans', 'Noto Sans Devanagari'];

TextStyle sans(double size, Color color, {FontWeight weight = FontWeight.w600, double spacing = 0, double height = 1.2}) => TextStyle(
  fontFamily: 'Inter',
  fontFamilyFallback: _fallback,
  fontSize: size,
  fontWeight: weight,
  color: color,
  letterSpacing: spacing,
  height: height,
);
TextStyle hand(double size, Color color, {double height = 1.0}) =>
    TextStyle(fontFamily: 'Caveat', fontFamilyFallback: _fallback, fontSize: size, fontWeight: FontWeight.w700, color: color, height: height);
TextStyle poster(double size, Color color, {double spacing = 0, double height = 0.95}) =>
    TextStyle(fontFamily: 'Bebas Neue', fontFamilyFallback: _fallback, fontSize: size, color: color, letterSpacing: spacing, height: height);
TextStyle serif(double size, Color color, {double height = 1.05}) =>
    TextStyle(fontFamily: 'DM Serif Display', fontFamilyFallback: _fallback, fontSize: size, color: color, height: height);
TextStyle typed(double size, Color color, {double spacing = 0, double height = 1.25}) => TextStyle(
  fontFamily: 'Space Mono',
  fontFamilyFallback: _fallback,
  fontSize: size,
  fontWeight: FontWeight.w700,
  color: color,
  letterSpacing: spacing,
  height: height,
);

Paint fill(Color c) => Paint()..color = c;
Paint line(Color c, double width, {StrokeCap cap = StrokeCap.round}) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = cap
  ..strokeJoin = StrokeJoin.round;

/// A sheet that lies on something.
void sheet(Canvas c, Path shape, Color color, {double lift = 14}) {
  c.drawPath(
    shape.shift(Offset(0, lift * 0.6)),
    Paint()
      ..color = const Color(0x40000000)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, lift),
  );
  c.drawPath(shape, fill(color));
}

Path rounded(Rect r, double radius) => Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(radius)));

/// A ticket: bites taken out of its edges at [at] (from the top when [across], else from the left).
Path ticket(Rect r, {required double at, bool across = true, double bite = 26, double radius = 22}) {
  final holes = Path();
  for (final o in across ? [Offset(r.left, r.top + at), Offset(r.right, r.top + at)] : [Offset(r.left + at, r.top), Offset(r.left + at, r.bottom)]) {
    holes.addOval(Rect.fromCircle(center: o, radius: bite));
  }
  return Path.combine(PathOperation.difference, rounded(r, radius), holes);
}

void dashes(Canvas c, Offset a, Offset b, Paint paint, {double dash = 14, double gap = 12}) {
  final d = b - a, n = d.distance / (dash + gap), step = d / d.distance;
  for (var i = 0; i < n.floor(); i++) {
    final from = a + step * (i * (dash + gap));
    c.drawLine(from, from + step * dash, paint);
  }
}

/// The edge of a postage stamp.
Path toothed(Rect r, {double tooth = 13}) {
  final holes = Path(), nx = (r.width / (tooth * 2)).round(), ny = (r.height / (tooth * 2)).round();
  for (var i = 0; i <= nx; i++) {
    final x = r.left + r.width * i / nx;
    holes
      ..addOval(Rect.fromCircle(center: Offset(x, r.top), radius: tooth * 0.55))
      ..addOval(Rect.fromCircle(center: Offset(x, r.bottom), radius: tooth * 0.55));
  }
  for (var i = 0; i <= ny; i++) {
    final y = r.top + r.height * i / ny;
    holes
      ..addOval(Rect.fromCircle(center: Offset(r.left, y), radius: tooth * 0.55))
      ..addOval(Rect.fromCircle(center: Offset(r.right, y), radius: tooth * 0.55));
  }
  return Path.combine(PathOperation.difference, Path()..addRect(r), holes);
}

/// Torn paper: the same tear for the same [seed].
Path torn(Rect r, int seed, {double depth = 9, double step = 22}) {
  final dice = math.Random(seed), p = Path();
  double d() => dice.nextDouble() * depth;
  p.moveTo(r.left + d(), r.top + d());
  for (var x = r.left + step; x < r.right; x += step * (0.6 + dice.nextDouble() * 0.8)) {
    p.lineTo(x, r.top + d());
  }
  for (var y = r.top + step; y < r.bottom; y += step * (0.6 + dice.nextDouble() * 0.8)) {
    p.lineTo(r.right - d(), y);
  }
  for (var x = r.right - step; x > r.left; x -= step * (0.6 + dice.nextDouble() * 0.8)) {
    p.lineTo(x, r.bottom - d());
  }
  for (var y = r.bottom - step; y > r.top; y -= step * (0.6 + dice.nextDouble() * 0.8)) {
    p.lineTo(r.left + d(), y);
  }
  return p..close();
}

/// A strip of paper tape over a corner.
void tape(Canvas c, Offset middle, double angle, {Color color = const Color(0xB3F3E3B0), double width = 170, double height = 48}) {
  c.save();
  c.translate(middle.dx, middle.dy);
  c.rotate(angle);
  final r = Rect.fromCenter(center: Offset.zero, width: width, height: height), p = Path()..moveTo(r.left, r.top);
  p.lineTo(r.right, r.top);
  for (var i = 0; i < 6; i++) {
    p.lineTo(r.right + (i.isEven ? 6 : 0), r.top + r.height * (i + 1) / 6);
  }
  p.lineTo(r.left, r.bottom);
  for (var i = 0; i < 6; i++) {
    p.lineTo(r.left - (i.isEven ? 6 : 0), r.bottom - r.height * (i + 1) / 6);
  }
  c.drawPath(p..close(), fill(color));
  c.restore();
}

/// Black bars like those on a ticket. They say nothing.
void bars(Canvas c, Rect r, Color color, int seed) {
  final dice = math.Random(seed), p = fill(color);
  for (var x = r.left; x < r.right;) {
    final w = (1 + dice.nextInt(4)) * 3.0;
    c.drawRect(Rect.fromLTWH(x, r.top, math.min(w, r.right - x), r.height), p);
    x += w + (1 + dice.nextInt(3)) * 3.0;
  }
}

/// The grain of paper: fine specks that are the same on every frame.
void grain(Canvas c, Size size, Color color, {int seed = 7, int specks = 1400}) {
  final dice = math.Random(seed);
  final points = [for (var i = 0; i < specks; i++) Offset(dice.nextDouble() * size.width, dice.nextDouble() * size.height)];
  c.drawPoints(ui.PointMode.points, points, line(color, 2.4));
}

/// The waves and ring of a postmark with words in it.
void postmark(Canvas c, Offset at, double radius, Color color, String town, String date) {
  final p = line(color, 5);
  c.drawCircle(at, radius, p);
  c.drawCircle(at, radius * 0.68, line(color, 3));
  for (var i = 0; i < 4; i++) {
    final y = at.dy - radius * 0.45 + i * radius * 0.3, wave = Path()..moveTo(at.dx + radius * 1.05, y);
    for (var k = 0; k < 5; k++) {
      wave.relativeQuadraticBezierTo(radius * 0.16, k.isEven ? -18 : 18, radius * 0.32, 0);
    }
    c.drawPath(wave, p);
  }
  round(c, at, radius * 0.84, town.toUpperCase(), typed(radius * 0.17, color));
  words(
    c,
    date,
    typed(radius * 0.24, color),
    Rect.fromCenter(center: at, width: radius * 1.25, height: radius * 0.5),
    stand: Alignment.center,
  );
}

/// Words along the inside of a circle, their middle at the top (or at the bottom, read from the inside).
void round(Canvas c, Offset at, double radius, String text, TextStyle style, {bool bottom = false}) {
  final letters = [for (final g in text.characters) _laid(g, style)];
  final gap = style.fontSize! * 0.12, whole = letters.fold(0.0, (a, p) => a + p.width + gap) - gap;
  final squeeze = math.min(1.0, math.pi * 1.5 * radius / math.max(1, whole));
  var angle = -whole * squeeze / radius / 2;
  for (final p in letters) {
    final half = (p.width + gap) * squeeze / radius / 2;
    angle += half;
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(bottom ? -angle : angle);
    c.translate(0, bottom ? radius : -radius);
    c.scale(squeeze, 1);
    p.paint(c, Offset(-p.width / 2, -p.height / 2));
    c.restore();
    angle += half;
    p.dispose();
  }
}

TextPainter _laid(String text, TextStyle style) => TextPainter(
  text: TextSpan(text: text, style: style),
  textDirection: TextDirection.ltr,
)..layout();

/// One line inside [box], made smaller until it fits.
void words(Canvas c, String text, TextStyle style, Rect box, {Alignment stand = Alignment.centerLeft}) {
  if (text.isEmpty) return;
  final p = _laid(text, style), k = math.min(1.0, math.min(box.width / math.max(1, p.width), box.height / math.max(1, p.height)));
  final size = Size(p.width, p.height) * k, at = stand.inscribe(size, box);
  c.save();
  c.translate(at.left, at.top);
  c.scale(k);
  p.paint(c, Offset.zero);
  c.restore();
  p.dispose();
}

/// A drawing in the place of a photo that is not there: hills, water and a sun in the colours of the look.
void landscape(Canvas c, Size size, Look look, int seed) {
  final dice = math.Random(seed), w = size.width, h = size.height;
  final sky = Color.lerp(look.accent, Colors.white, 0.74)!,
      far = Color.lerp(look.accent, Colors.white, 0.42)!,
      near = Color.lerp(look.accent, Colors.black, 0.32)!;
  c.drawRect(Offset.zero & size, fill(sky));
  c.drawCircle(Offset(w * (0.28 + dice.nextDouble() * 0.44), h * 0.34), math.min(w, h) * 0.13, fill(const Color(0xE6FFFFFF)));
  for (final (i, color) in [far, Color.lerp(far, near, 0.5)!, near].indexed) {
    final base = h * (0.52 + i * 0.15), p = Path()..moveTo(0, h);
    p.lineTo(0, base);
    var x = 0.0;
    while (x < w) {
      final step = w * (0.22 + dice.nextDouble() * 0.2), up = h * (0.06 + dice.nextDouble() * 0.12);
      p.quadraticBezierTo(x + step / 2, base - up, x + step, base + (dice.nextDouble() - 0.5) * h * 0.04);
      x += step;
    }
    c.drawPath(
      p
        ..lineTo(w, h)
        ..close(),
      fill(color),
    );
  }
}

/// "7 places": the number large, what it counts right beside it, both on one line.
void counted(Canvas c, Rect box, String value, String what, TextStyle large, TextStyle small, {double gap = 22}) {
  final a = _laid(value, large), k = math.min(1.0, math.min(box.height / a.height, box.width * 0.62 / a.width)), left = a.width * k + gap;
  final b = TextPainter(
    text: TextSpan(text: what, style: small),
    textDirection: TextDirection.ltr,
    maxLines: 2,
  )..layout(maxWidth: math.max(40, box.width - left));
  final line = box.bottom - a.height * k + a.computeDistanceToActualBaseline(TextBaseline.alphabetic) * k;
  c.save();
  c.translate(box.left, box.bottom - a.height * k);
  c.scale(k);
  a.paint(c, Offset.zero);
  c.restore();
  final rows = b.computeLineMetrics();
  b.paint(c, Offset(box.left + left, line - rows.last.baseline));
  a.dispose();
  b.dispose();
}
