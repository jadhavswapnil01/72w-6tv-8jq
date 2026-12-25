// lib/features/photo_ideas/frames.dart
//
// The small drawing of how a picture is built: one glance instead of a paragraph. The same shapes are the faint outline the camera
// shows over what it sees (outline: true).
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The colours of a drawing by its light. They belong to the picture, not to the app's theme.
@immutable
class FrameLight {
  const FrameLight(
    this.sky,
    this.low,
    this.far,
    this.mid,
    this.near,
    this.accent, {
    this.sun = const Color(0xFFFFF3C4),
    this.dark = false,
    this.rain = false,
  });

  /// By the server's icon of the light, and its words where they say more.
  factory FrameLight.of(String? icon, String? words) => switch ((icon, words)) {
    ('umbrella', _) => rainy,
    ('cloud', _) => soft,
    ('nights_stay', _) => night,
    (_, 'Blue light') => dusk,
    (_, 'First light') => dawn,
    ('wb_twilight', _) => golden,
    (_, 'Strong sun from above') => hard,
    _ => day,
  };

  static const golden = FrameLight(Color(0xFFFFC26B), Color(0xFFFF8F5E), Color(0xFFC96A54), Color(0xFF8F4550), Color(0xFF4C2A3F), Color(0xFF17A2A2));
  static const day = FrameLight(Color(0xFF8FD0EE), Color(0xFFDDF1F6), Color(0xFF8DB7AE), Color(0xFF5C9181), Color(0xFF2F5F57), Color(0xFFE2574C));
  static const hard = FrameLight(Color(0xFF5DB8E8), Color(0xFFBFE4F2), Color(0xFFE3C68E), Color(0xFFB98A50), Color(0xFF6B4A2E), Color(0xFFE2574C));
  static const soft = FrameLight(
    Color(0xFFC3CCD4),
    Color(0xFFE6EAEC),
    Color(0xFFA6B4B8),
    Color(0xFF768A8E),
    Color(0xFF43575B),
    Color(0xFFD9604F),
    sun: Color(0x00FFFFFF),
  );
  static const rainy = FrameLight(
    Color(0xFF8E9FAE),
    Color(0xFFBCC8D0),
    Color(0xFF7F93A0),
    Color(0xFF576C7B),
    Color(0xFF314453),
    Color(0xFFF0B429),
    sun: Color(0x00FFFFFF),
    rain: true,
  );
  static const dusk = FrameLight(
    Color(0xFF2B3A78),
    Color(0xFFD98CA5),
    Color(0xFF3F4A80),
    Color(0xFF2A3363),
    Color(0xFF171C3F),
    Color(0xFFFFCF70),
    sun: Color(0x00FFFFFF),
    dark: true,
  );
  static const dawn = FrameLight(
    Color(0xFF93A7D8),
    Color(0xFFFFC9BB),
    Color(0xFF8D86AE),
    Color(0xFF605E8C),
    Color(0xFF343559),
    Color(0xFFF0757A),
    sun: Color(0x00FFFFFF),
  );
  static const night = FrameLight(
    Color(0xFF0F1530),
    Color(0xFF263159),
    Color(0xFF2B3560),
    Color(0xFF1C2446),
    Color(0xFF0B0F22),
    Color(0xFFFFCF70),
    sun: Color(0x00FFFFFF),
    dark: true,
  );

  final Color sky, low, far, mid, near, accent, sun;
  final bool dark, rain;
}

const _skin = Color(0xFFE7B491), _hair = Color(0xFF2B2130), _paper = Color(0xFFFFFBF2);

class FrameArt extends StatelessWidget {
  const FrameArt(this.frame, {super.key, this.light = FrameLight.day, this.width = 84, this.radius = 14});

  final String frame;
  final FrameLight light;
  final double width, radius;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: RepaintBoundary(
        child: CustomPaint(
          painter: FramePainter(frame, light: light),
          size: Size(width, width * 4 / 3),
        ),
      ),
    ),
  );
}

class FramePainter extends CustomPainter {
  const FramePainter(this.frame, {this.light = FrameLight.day, this.outline = false});

  final String frame;
  final FrameLight light;

  /// Only the lines, to lay over a camera's picture.
  final bool outline;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(size.width / 90, size.height / 120);
    _Pen(canvas, light, outline).draw(frame);
    canvas.restore();
  }

  @override
  bool shouldRepaint(FramePainter old) => old.frame != frame || old.light != light || old.outline != outline;
}

/// Everything is drawn on 90 by 120.
class _Pen {
  _Pen(this.c, this.l, this.lines);

  final Canvas c;
  final FrameLight l;
  final bool lines;

  static const whole = Rect.fromLTWH(0, 0, 90, 120);

  void fill(Path p, Color color, {bool shown = true}) {
    if (!lines) return c.drawPath(p, Paint()..color = color);
    if (shown) {
      c.drawPath(
        p,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xCCFFFFFF),
      );
    }
  }

  void stroke(Path p, Color color, double width) => c.drawPath(
    p,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = lines ? 0.9 : width
      ..color = lines ? const Color(0xCCFFFFFF) : color,
  );

  /// A thin guide: where the middle or the third is.
  void guide(Offset a, Offset b) {
    final d = (b - a) / (b - a).distance;
    for (var at = 0.0; at < (b - a).distance; at += 6) {
      c.drawLine(
        a + d * at,
        a + d * math.min(at + 3, (b - a).distance),
        Paint()
          ..strokeWidth = 0.7
          ..color = lines ? const Color(0x99FFFFFF) : const Color(0xB3FFFFFF),
      );
    }
  }

  void sky([Rect box = whole]) {
    if (lines) return;
    c.drawRect(
      box,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [l.sky, l.low]).createShader(box),
    );
  }

  void sun(Offset at, double r) {
    if (l.sun.a == 0) return;
    if (!lines) c.drawCircle(at, r * 2.1, Paint()..color = l.sun.withValues(alpha: 0.28));
    fill(circle(at, r), l.sun);
  }

  Path circle(Offset at, double r) => Path()..addOval(Rect.fromCircle(center: at, radius: r));
  Path box(double x, double y, double w, double h, [double r = 0]) => Path()..addRRect(RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(r)));
  Path poly(List<Offset> p) => Path()..addPolygon(p, true);

  Path hills(double y, double high, double shift) {
    final p = Path()..moveTo(-2, 122);
    for (var x = -2.0; x <= 98; x += 4) {
      p.lineTo(x, y - high * (0.55 * math.sin((x + shift) / 13) + 0.45 * math.sin((x + shift * 1.7) / 7.3)));
    }
    return p
      ..lineTo(98, 122)
      ..close();
  }

  /// What stands in the picture: a building, unless the place is something else.
  String _scene = '';
  Path sight(double x, double base, double w) => switch (_scene) {
    'view' => poly([
      Offset(x - w * 0.06, base),
      Offset(x + w * 0.24, base - w * 0.52),
      Offset(x + w * 0.36, base - w * 0.38),
      Offset(x + w * 0.62, base - w * 0.88),
      Offset(x + w * 0.8, base - w * 0.44),
      Offset(x + w * 0.88, base - w * 0.5),
      Offset(x + w * 1.08, base),
    ]),
    'falls' => poly([
      Offset(x - w * 0.2, base),
      Offset(x - w * 0.2, base - w * 0.7),
      Offset(x + w * 0.1, base - w * 0.98),
      Offset(x + w * 0.62, base - w * 0.92),
      Offset(x + w * 0.86, base - w * 0.72),
      Offset(x + w * 1.2, base - w * 0.66),
      Offset(x + w * 1.2, base),
    ]),
    'town' => () {
      final p = Path();
      for (final (a, b, h) in const [(0.0, 0.2, 0.5), (0.2, 0.36, 0.72), (0.38, 0.62, 0.44), (0.62, 0.78, 0.86), (0.8, 1.0, 0.56)]) {
        p.addRect(Rect.fromLTRB(x + w * a, base - w * h, x + w * b, base));
      }
      return p;
    }(),
    _ => building(x, base, w),
  };

  /// The water of a waterfall, over [sight].
  void water(double x, double base, double w) {
    if (_scene != 'falls') return;
    fill(
      poly([Offset(x + w * 0.26, base - w * 0.95), Offset(x + w * 0.44, base - w * 0.94), Offset(x + w * 0.5, base), Offset(x + w * 0.18, base)]),
      const Color(0xF2FFFFFF),
    );
    if (!lines)
      c.drawOval(Rect.fromCenter(center: Offset(x + w * 0.34, base), width: w * 0.56, height: w * 0.13), Paint()..color = const Color(0xD9FFFFFF));
  }

  /// A dome between two small towers over a wall with an arch: any fort, temple or palace.
  Path building(double x, double base, double w, [bool door = true]) {
    final h = w * 0.62, u = w / 20;
    var p = Path()
      ..addRect(Rect.fromLTRB(x, base - h * 0.62, x + w, base))
      ..addRect(Rect.fromLTRB(x + u * 5, base - h * 0.86, x + u * 15, base - h * 0.6))
      ..addArc(Rect.fromLTRB(x + u * 6, base - h * 1.36, x + u * 14, base - h * 0.4), math.pi, math.pi)
      ..addRect(Rect.fromLTRB(x + u * 9.7, base - h * 1.52, x + u * 10.3, base - h * 1.3));
    for (final tx in [x, x + w - u * 2.6]) {
      p
        ..addRect(Rect.fromLTRB(tx, base - h * 0.95, tx + u * 2.6, base))
        ..addArc(Rect.fromLTRB(tx - u * 0.3, base - h * 1.2, tx + u * 2.9, base - h * 0.72), math.pi, math.pi);
    }
    if (door) p = Path.combine(PathOperation.difference, p, arch(x + u * 7.6, base - h * 0.44, u * 4.8, h * 0.45));
    return p;
  }

  Path arch(double x, double y, double w, double h) => Path()
    ..moveTo(x, y + h)
    ..lineTo(x, y + h * 0.42)
    ..quadraticBezierTo(x + w * 0.06, y + h * 0.1, x + w / 2, y)
    ..quadraticBezierTo(x + w * 0.94, y + h * 0.1, x + w, y + h * 0.42)
    ..lineTo(x + w, y + h)
    ..close();

  /// Somebody of the height [h], seen from behind, the feet at ([x], [y]).
  void person(double x, double y, double h, {Color? shirt, Color? all, bool arms = false}) {
    final head = circle(Offset(x, y - h * 0.9), h * 0.085);
    final body = Path()
      ..moveTo(x - h * 0.115, y - h * 0.74)
      ..quadraticBezierTo(x, y - h * 0.84, x + h * 0.115, y - h * 0.74)
      ..lineTo(x + h * 0.13, y - h * 0.38)
      ..lineTo(x - h * 0.13, y - h * 0.38)
      ..close();
    final legs = Path()
      ..moveTo(x - h * 0.1, y - h * 0.4)
      ..lineTo(x + h * 0.1, y - h * 0.4)
      ..lineTo(x + h * 0.13, y)
      ..lineTo(x + h * 0.05, y)
      ..lineTo(x, y - h * 0.3)
      ..lineTo(x - h * 0.05, y)
      ..lineTo(x - h * 0.13, y)
      ..close();
    if (lines) return fill(Path.combine(PathOperation.union, Path.combine(PathOperation.union, head, body), legs), l.near);
    if (arms) {
      stroke(
        Path()
          ..moveTo(x - h * 0.1, y - h * 0.7)
          ..lineTo(x - h * 0.27, y - h * 0.5)
          ..moveTo(x + h * 0.1, y - h * 0.7)
          ..lineTo(x + h * 0.27, y - h * 0.5),
        all ?? shirt ?? l.accent,
        h * 0.055,
      );
    }
    fill(legs, all ?? l.near);
    fill(body, all ?? shirt ?? l.accent);
    fill(head, all ?? _hair);
  }

  void rain() {
    if (!l.rain || lines) return;
    final p = Paint()
      ..strokeWidth = 0.8
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x8CFFFFFF);
    for (var i = 0; i < 26; i++) {
      final x = (i * 37.0) % 96, y = (i * 53.0) % 122;
      c.drawLine(Offset(x, y), Offset(x - 2, y + 7), p);
    }
  }

  void draw(String wanted) {
    final [frame, ...more] = wanted.split(':');
    _scene = more.firstOrNull ?? '';
    switch (frame) {
      case 'side_light':
        sky();
        sun(const Offset(79, 34), 7);
        fill(hills(92, 3, 0), l.mid, shown: false);
        final b = sight(12, 94, 66);
        fill(b, l.far);
        if (!lines) {
          c
            ..save()
            ..clipPath(b)
            ..drawRect(const Rect.fromLTWH(0, 20, 40, 80), Paint()..color = l.near.withValues(alpha: 0.55))
            ..restore();
        }
        fill(box(-2, 94, 94, 30), l.near, shown: false);
        fill(
          poly(const [Offset(12, 94), Offset(78, 94), Offset(48, 118), Offset(-14, 118)]),
          l.near.withValues(alpha: lines ? 0 : 0.9),
          shown: false,
        );
      case 'symmetry':
        sky();
        fill(box(-2, 92, 94, 30), l.mid, shown: false);
        fill(poly(const [Offset(38, 92), Offset(52, 92), Offset(74, 122), Offset(16, 122)]), l.low.withValues(alpha: 0.7));
        fill(sight(9, 92, 72), l.near);
        if (l.dark && !lines) {
          for (final x in const [20.0, 31.0, 57.0, 68.0]) {
            c.drawCircle(Offset(x, 84), 6, Paint()..color = l.accent.withValues(alpha: 0.25));
            c.drawCircle(Offset(x, 84), 1.8, Paint()..color = l.accent);
          }
        }
        guide(const Offset(45, 6), const Offset(45, 116));
      case 'through':
        sky();
        sun(const Offset(58, 36), 6);
        fill(hills(88, 6, 6), l.far, shown: false);
        fill(sight(26, 92, 38), l.mid);
        fill(box(-2, 92, 94, 30), l.mid, shown: false);
        fill(Path.combine(PathOperation.difference, box(-3, -3, 96, 126), arch(15, 13, 60, 100)), l.near);
      case 'layers':
        sky();
        sun(const Offset(64, 26), 6);
        fill(hills(52, 8, 0), Color.lerp(l.low, l.far, 0.45)!);
        fill(hills(68, 8, 22), l.far);
        fill(hills(84, 8, 47), l.mid);
        fill(hills(103, 6, 71), l.near);
      case 'low_horizon':
        sky();
        sun(const Offset(45, 74), 11);
        fill(box(-2, 80, 94, 42), l.mid);
        if (!lines && l.sun.a > 0) {
          for (final (i, w) in const [22.0, 16.0, 11.0, 7.0].indexed) {
            c.drawRRect(
              RRect.fromLTRBR(45 - w / 2, 84 + i * 6, 45 + w / 2, 86 + i * 6, const Radius.circular(1)),
              Paint()..color = l.sun.withValues(alpha: 0.75 - i * 0.14),
            );
          }
        }
        fill(poly(const [Offset(-2, 80), Offset(12, 74), Offset(30, 80)]), l.near, shown: false);
        guide(const Offset(0, 80), const Offset(90, 80));
      case 'reflection':
        sky(const Rect.fromLTWH(0, 0, 90, 62));
        if (!lines)
          c.drawRect(
            const Rect.fromLTWH(0, 62, 90, 58),
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [l.low, l.sky],
              ).createShader(const Rect.fromLTWH(0, 62, 90, 58)),
          );
        final b = sight(18, 62, 54);
        fill(b, l.near);
        fill(
          b.transform(
            (Matrix4.identity()
                  ..translateByDouble(0, 124, 0, 1)
                  ..scaleByDouble(1, -1, 1, 1))
                .storage,
          ),
          l.near.withValues(alpha: 0.5),
        );
        for (final (i, y) in const [72.0, 84.0, 97.0, 108.0].indexed) {
          if (!lines)
            c.drawLine(
              Offset(10.0 + i * 5, y),
              Offset(78.0 - i * 4, y),
              Paint()
                ..strokeWidth = 0.9
                ..color = Colors.white.withValues(alpha: 0.4),
            );
        }
      case 'leading':
        sky();
        sun(const Offset(24, 28), 6);
        fill(hills(60, 5, 10), l.far, shown: false);
        fill(box(-2, 62, 94, 60), l.mid, shown: false);
        fill(poly(const [Offset(-6, 122), Offset(46, 62), Offset(50, 62), Offset(70, 122)]), l.low);
        for (final (x, y, s) in const [(12.0, 78.0, 1.5), (30.0, 68.0, 0.9), (76.0, 80.0, 1.6), (62.0, 68.0, 0.9)]) {
          fill(box(x - s, y, s * 2, 9 * s), l.near, shown: false);
          fill(circle(Offset(x, y - 4 * s), 8 * s), l.near);
        }
      case 'near_far':
        sky();
        sun(const Offset(66, 24), 6);
        fill(hills(58, 9, 30), l.far);
        fill(hills(78, 5, 5), l.mid);
        for (var i = 0; i < 7; i++) {
          final a = i * math.pi * 2 / 7;
          fill(circle(Offset(25 + 13 * math.cos(a), 88 + 13 * math.sin(a)), 9), i.isEven ? l.accent : Color.lerp(l.accent, Colors.white, 0.18)!);
        }
        fill(circle(const Offset(25, 88), 7), l.sun.a > 0 ? l.sun : _paper);
        stroke(
          Path()
            ..moveTo(30, 108)
            ..quadraticBezierTo(34, 116, 32, 124),
          l.near,
          3,
        );
      case 'small_person':
        sky();
        sun(const Offset(20, 26), 6);
        fill(sight(4, 88, 74), l.far);
        fill(box(-2, 88, 94, 34), l.mid, shown: false);
        water(4, 88, 74);
        person(66, 106, 26);
        guide(const Offset(60, 4), const Offset(60, 116));
      case 'from_behind':
        sky();
        sun(const Offset(68, 28), 6);
        fill(hills(62, 5, 10), l.far, shown: false);
        fill(box(-2, 64, 94, 58), l.mid, shown: false);
        fill(poly(const [Offset(10, 122), Offset(42, 64), Offset(48, 64), Offset(80, 122)]), l.low);
        person(45, 112, 62);
      case 'silhouette':
        sky();
        sun(const Offset(45, 62), 21);
        fill(box(-2, 100, 94, 24), l.near);
        person(45, 101, 58, all: l.near, arms: true);
      case 'portrait':
        sky();
        fill(hills(78, 5, 40), l.far, shown: false);
        if (!lines) c.drawRect(whole, Paint()..color = l.low.withValues(alpha: 0.25));
        fill(
          Path()
            ..moveTo(12, 122)
            ..quadraticBezierTo(14, 88, 42, 86)
            ..quadraticBezierTo(70, 88, 72, 122)
            ..close(),
          l.accent,
        );
        fill(box(36, 74, 12, 18, 5), _skin, shown: false);
        fill(Path()..addOval(const Rect.fromLTWH(26, 40, 32, 38)), _hair);
        final face = Path()..addOval(const Rect.fromLTWH(29, 45, 26, 33));
        fill(face, _skin);
        if (!lines) {
          c
            ..save()
            ..clipPath(face)
            ..drawRect(const Rect.fromLTWH(26, 40, 13, 42), Paint()..color = const Color(0x2E3B1D2A))
            ..restore();
          c.drawArc(
            const Rect.fromLTWH(37, 62, 10, 8),
            0.3,
            2.5,
            false,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.3
              ..strokeCap = StrokeCap.round
              ..color = const Color(0xFF8C3B3B),
          );
          for (final x in const [37.0, 47.0]) {
            c.drawCircle(Offset(x, 59), 1.4, Paint()..color = _hair);
          }
        }
        guide(const Offset(0, 58), const Offset(90, 58));
      case 'umbrella':
        sky();
        fill(sight(8, 86, 74), l.far, shown: false);
        fill(box(-2, 86, 94, 36), l.mid, shown: false);
        stroke(
          Path()
            ..moveTo(45, 44)
            ..lineTo(45, 82),
          l.near,
          1.6,
        );
        person(45, 112, 50, shirt: l.near);
        final top = Path()
          ..moveTo(17, 62)
          ..quadraticBezierTo(20, 36, 45, 34)
          ..quadraticBezierTo(70, 36, 73, 62)
          ..quadraticBezierTo(66, 56, 59, 62)
          ..quadraticBezierTo(52, 56, 45, 62)
          ..quadraticBezierTo(38, 56, 31, 62)
          ..quadraticBezierTo(24, 56, 17, 62)
          ..close();
        fill(top, l.accent);
        rain();
      case 'close_side':
        if (!lines) c.drawRect(whole, Paint()..color = l.far);
        for (final (r, n, tone) in [(38.0, 12, l.mid), (24.0, 8, l.far), (11.0, 6, l.low)]) {
          final p = Path();
          for (var i = 0; i < n; i++) {
            final a = i * math.pi * 2 / n;
            p.addOval(Rect.fromCenter(center: Offset(45 + r * 0.72 * math.cos(a), 60 + r * 0.72 * math.sin(a)), width: r * 0.62, height: r * 0.62));
          }
          if (!lines) c.drawPath(p.shift(const Offset(-2.2, 1.6)), Paint()..color = l.near.withValues(alpha: 0.55));
          fill(p, Color.lerp(tone, Colors.white, 0.18)!);
        }
        fill(circle(const Offset(45, 60), 6), l.sun.a > 0 ? l.sun : _paper);
        if (!lines)
          c.drawRect(
            whole,
            Paint()..shader = LinearGradient(colors: [l.near.withValues(alpha: 0.42), l.near.withValues(alpha: 0)]).createShader(whole),
          );
      case 'pattern':
        if (!lines) c.drawRect(whole, Paint()..color = l.low);
        for (var y = 0; y < 5; y++) {
          for (var x = 0; x < 4; x++) {
            final at = Offset(11.5 + x * 22.5, 12 + y * 24);
            fill(
              poly([at + const Offset(0, -10.5), at + const Offset(10, 0), at + const Offset(0, 10.5), at + const Offset(-10, 0)]),
              [l.accent, l.mid, l.far, l.near][(x + y * 3) % 4],
            );
            if (!lines) c.drawCircle(at, 3, Paint()..color = l.low);
          }
        }
      case 'close':
        if (!lines) c.drawRect(whole, Paint()..color = Color.lerp(l.far, l.mid, 0.4)!);
        fill(
          Path()
            ..moveTo(12, 104)
            ..quadraticBezierTo(6, 40, 78, 16)
            ..quadraticBezierTo(88, 86, 12, 104)
            ..close(),
          const Color(0xFF4C9A62),
        );
        stroke(
          Path()
            ..moveTo(12, 104)
            ..quadraticBezierTo(40, 70, 78, 16),
          const Color(0xFF9BD3A2),
          1.6,
        );
        for (final (x, y, r) in const [(38.0, 58.0, 7.0), (56.0, 60.0, 4.5), (30.0, 80.0, 4.0), (60.0, 38.0, 3.4)]) {
          fill(circle(Offset(x, y), r), Colors.white.withValues(alpha: 0.72));
          if (!lines) c.drawCircle(Offset(x - r * 0.3, y - r * 0.3), r * 0.28, Paint()..color = Colors.white);
        }
      case 'in_hand':
        sky();
        fill(sight(10, 84, 70), l.far.withValues(alpha: lines ? 1 : 0.65));
        fill(box(-2, 84, 94, 38), l.mid.withValues(alpha: lines ? 0 : 0.8), shown: false);
        fill(poly(const [Offset(24, 128), Offset(33, 92), Offset(57, 92), Offset(66, 128)]), _skin);
        c
          ..save()
          ..translate(45, 72)
          ..rotate(-0.12);
        fill(box(-17, -26, 34, 48, 3), _paper);
        if (!lines) {
          c.drawRRect(RRect.fromLTRBR(-13, -21, 13, -4, const Radius.circular(2)), Paint()..color = l.accent);
          for (final (i, w) in const [22.0, 16.0, 19.0].indexed) {
            c.drawRRect(
              RRect.fromLTRBR(-13, 2 + i * 5.5, -13 + w, 4.4 + i * 5.5, const Radius.circular(1.2)),
              Paint()..color = l.near.withValues(alpha: 0.45),
            );
          }
        }
        c.restore();
        fill(box(29, 86, 11, 17, 5.5), _skin);
      case 'bite':
        if (!lines) c.drawRect(whole, Paint()..color = Color.lerp(l.low, const Color(0xFFE8D3B4), 0.6)!);
        fill(Path()..addOval(const Rect.fromLTWH(4, 74, 82, 38)), Colors.white);
        fill(Path()..addOval(const Rect.fromLTWH(13, 78, 64, 28)), const Color(0xFFE3E7EA), shown: false);
        fill(Path()..addOval(const Rect.fromLTWH(20, 82, 24, 14)), const Color(0xFF4C9A62));
        fill(poly(const [Offset(50, 97), Offset(62, 80), Offset(73, 95)]), const Color(0xFFD08B3E));
        stroke(
          Path()
            ..moveTo(98, 20)
            ..quadraticBezierTo(76, 26, 60, 42),
          _skin,
          17,
        );
        fill(poly(const [Offset(24, 62), Offset(41, 30), Offset(58, 58)]), const Color(0xFFE09B47));
        if (!lines) c.drawPath(poly(const [Offset(24, 62), Offset(41, 30), Offset(38, 60)]), Paint()..color = const Color(0x33FFFFFF));
        for (final d in const [0.0, 7.0]) {
          stroke(
            Path()
              ..moveTo(62, 40 + d)
              ..lineTo(48, 46 + d),
            _skin,
            6.4,
          );
        }
      case 'window':
        if (!lines) c.drawRect(whole, Paint()..color = l.near);
        final pane = box(12, 14, 66, 74, 9);
        if (!lines) {
          c
            ..save()
            ..clipPath(pane);
          sky(const Rect.fromLTWH(12, 14, 66, 74));
          sun(const Offset(62, 32), 6);
          c.drawPath(hills(60, 7, 12), Paint()..color = l.far);
          c.drawPath(hills(76, 5, 44), Paint()..color = l.mid);
          c.restore();
        }
        fill(pane, Colors.transparent);
        // Somebody at the pane, looking out.
        fill(
          Path()
            ..moveTo(-4, 124)
            ..quadraticBezierTo(-2, 88, 20, 84)
            ..quadraticBezierTo(42, 88, 46, 124)
            ..close(),
          l.accent,
        );
        fill(Path()..addOval(const Rect.fromLTWH(9, 46, 28, 32)), _hair);
        fill(Path()..addOval(const Rect.fromLTWH(20, 52, 18, 26)), _skin);
      case 'board':
        sky();
        sun(const Offset(76, 18), 5);
        fill(hills(78, 5, 20), l.far, shown: false);
        for (final x in const [16.0, 70.0]) {
          fill(box(x, 58, 4, 38), l.near);
        }
        fill(box(7, 26, 76, 34, 3), const Color(0xFFFFCB2E));
        if (!lines) {
          for (final (y, w, h) in const [(32.0, 50.0, 6.0), (42.0, 38.0, 4.5), (50.0, 44.0, 4.5)]) {
            c.drawRRect(RRect.fromLTRBR(45 - w / 2, y, 45 + w / 2, y + h, const Radius.circular(1.5)), Paint()..color = const Color(0xFF2A2321));
          }
        }
        fill(box(-2, 94, 94, 28), l.mid, shown: false);
        if (!lines) c.drawRect(const Rect.fromLTWH(0, 112, 90, 3), Paint()..color = const Color(0xFFFFCB2E));
        person(30, 109, 50);
      case 'wing':
        sky();
        for (final (x, y, r) in const [
          (8.0, 98.0, 16.0),
          (28.0, 104.0, 18.0),
          (50.0, 99.0, 15.0),
          (70.0, 106.0, 19.0),
          (88.0, 98.0, 14.0),
          (20.0, 62.0, 7.0),
          (29.0, 60.0, 9.0),
          (39.0, 63.0, 6.0),
        ]) {
          if (!lines) c.drawCircle(Offset(x, y), r, Paint()..color = Colors.white.withValues(alpha: 0.88));
        }
        sun(const Offset(62, 26), 6);
        fill(poly(const [Offset(96, 98), Offset(96, 74), Offset(30, 50), Offset(22, 51)]), Color.lerp(l.far, Colors.white, 0.55)!);
        fill(poly(const [Offset(30, 50), Offset(22, 51), Offset(20, 36), Offset(25, 36)]), l.accent);
      case 'above':
        if (!lines) c.drawRect(whole, Paint()..color = const Color(0xFF9C6B45));
        for (final x in const [30.0, 60.0]) {
          if (!lines)
            c.drawLine(
              Offset(x, 0),
              Offset(x, 120),
              Paint()
                ..strokeWidth = 0.8
                ..color = const Color(0x33000000),
            );
        }
        fill(circle(const Offset(45, 60), 41), const Color(0xFFE9EDF0));
        fill(circle(const Offset(45, 60), 36), const Color(0xFFD5DBE0), shown: false);
        for (final (x, y, r, col) in const [
          (29.0, 42.0, 10.0, Color(0xFFE08A2E)),
          (52.0, 34.0, 10.0, Color(0xFF6BA24A)),
          (68.0, 53.0, 9.5, Color(0xFFC4452F)),
          (66.0, 77.0, 9.0, Color(0xFFF3E3B2)),
        ]) {
          fill(circle(Offset(x, y), r), Colors.white);
          fill(circle(Offset(x, y), r - 2), col, shown: false);
        }
        fill(circle(const Offset(37, 74), 17), const Color(0xFFE5B878));
        if (!lines) {
          for (final (x, y) in const [(31.0, 70.0), (41.0, 66.0), (38.0, 80.0), (45.0, 77.0), (30.0, 80.0)]) {
            c.drawCircle(Offset(x, y), 1.7, Paint()..color = const Color(0xFFA8672F));
          }
        }
      case 'steam':
        if (!lines)
          c.drawRect(
            whole,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [const Color(0xFF14141F), l.near],
              ).createShader(whole),
          );
        for (final (x, w) in const [(34.0, 4.0), (45.0, 5.5), (56.0, 4.0)]) {
          stroke(
            Path()
              ..moveTo(x, 66)
              ..cubicTo(x - 9, 52, x + 9, 42, x - 2, 26),
            Colors.white.withValues(alpha: 0.5),
            w,
          );
        }
        fill(box(-2, 102, 94, 22), const Color(0xFF6E4A33), shown: false);
        fill(
          Path()
            ..moveTo(23, 70)
            ..lineTo(67, 70)
            ..quadraticBezierTo(66, 100, 52, 103)
            ..lineTo(38, 103)
            ..quadraticBezierTo(24, 100, 23, 70)
            ..close(),
          const Color(0xFFE8D9C0),
        );
        fill(Path()..addOval(const Rect.fromLTWH(23, 65, 44, 10)), const Color(0xFFB97A43));
      case 'hands':
        if (!lines) c.drawRect(whole, Paint()..color = Color.lerp(l.low, l.far, 0.5)!);
        fill(
          Path()
            ..moveTo(28, 62)
            ..quadraticBezierTo(18, 84, 32, 98)
            ..lineTo(58, 98)
            ..quadraticBezierTo(72, 84, 62, 62)
            ..close(),
          const Color(0xFFB5603C),
        );
        fill(Path()..addOval(const Rect.fromLTWH(27, 57, 36, 11)), const Color(0xFF7D3B25));
        for (final s in const [1.0, -1.0]) {
          c
            ..save()
            ..translate(45, 0)
            ..scale(s, 1);
          stroke(
            Path()
              ..moveTo(-50, 34)
              ..quadraticBezierTo(-34, 46, -22, 72),
            l.accent,
            15,
          );
          stroke(
            Path()
              ..moveTo(-25, 66)
              ..quadraticBezierTo(-21, 76, -15, 84),
            const Color(0xFFC98C66),
            10,
          );
          for (final d in const [0.0, 4.6, 9.2]) {
            stroke(
              Path()
                ..moveTo(-17, 78 + d)
                ..lineTo(-6, 79 + d * 0.9),
              const Color(0xFFC98C66),
              4,
            );
          }
          c.restore();
        }
      case 'eye_level':
        if (!lines) c.drawRect(whole, Paint()..color = Color.lerp(l.far, l.mid, 0.5)!);
        for (final x in const [23.0, 67.0]) {
          fill(circle(Offset(x, 40), 11), const Color(0xFFE28A2B));
          fill(circle(Offset(x, 41), 6), const Color(0xFF3A2320), shown: false);
        }
        fill(Path()..addOval(const Rect.fromLTWH(12, 34, 66, 62)), const Color(0xFFEF9F3C));
        fill(Path()..addOval(const Rect.fromLTWH(26, 66, 38, 28)), const Color(0xFFFFF1DD));
        if (!lines) {
          final s = Paint()
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xFF3A2320);
          for (final (a, b) in const [
            (Offset(45, 37), Offset(45, 47)),
            (Offset(37, 38), Offset(39, 46)),
            (Offset(53, 38), Offset(51, 46)),
            (Offset(14, 62), Offset(22, 64)),
            (Offset(15, 72), Offset(23, 72)),
            (Offset(76, 62), Offset(68, 64)),
            (Offset(75, 72), Offset(67, 72)),
          ]) {
            c.drawLine(a, b, s);
          }
        }
        for (final x in const [33.0, 57.0]) {
          fill(circle(Offset(x, 60), 4.6), const Color(0xFF2B1A17));
          if (!lines) c.drawCircle(Offset(x + 1.4, 58.4), 1.4, Paint()..color = Colors.white);
        }
        fill(poly(const [Offset(40, 73), Offset(50, 73), Offset(45, 79)]), const Color(0xFF7C3B34));
        guide(const Offset(0, 60), const Offset(90, 60));
      case 'lights':
        sky();
        fill(hills(70, 5, 12), l.far, shown: false);
        final town = Path();
        for (final (x, w, h) in const [
          (0.0, 14.0, 30.0),
          (14.0, 10.0, 44.0),
          (25.0, 15.0, 26.0),
          (41.0, 11.0, 52.0),
          (53.0, 16.0, 34.0),
          (70.0, 9.0, 47.0),
          (80.0, 12.0, 28.0),
        ]) {
          town.addRect(Rect.fromLTRB(x, 98 - h, x + w, 100));
        }
        fill(town, l.near);
        fill(box(-2, 98, 94, 24), l.mid, shown: false);
        for (final (x, y) in const [
          (4.0, 74.0),
          (9.0, 82.0),
          (17.0, 60.0),
          (20.0, 72.0),
          (17.0, 84.0),
          (30.0, 78.0),
          (35.0, 86.0),
          (45.0, 53.0),
          (48.0, 64.0),
          (44.0, 77.0),
          (57.0, 70.0),
          (63.0, 78.0),
          (59.0, 87.0),
          (73.0, 58.0),
          (75.0, 71.0),
          (84.0, 78.0),
        ]) {
          if (!lines) {
            c.drawRect(Rect.fromLTWH(x, y, 2.6, 3.4), Paint()..color = l.accent);
            c.drawLine(
              Offset(x + 1.3, 101 + (98 - y) * 0.12),
              Offset(x + 1.3, 104 + (98 - y) * 0.3),
              Paint()
                ..strokeWidth = 1.6
                ..strokeCap = StrokeCap.round
                ..color = l.accent.withValues(alpha: 0.35),
            );
          }
        }
      case 'trails':
        sky();
        fill(hills(52, 4, 30), l.far);
        fill(poly(const [Offset(-8, 122), Offset(40, 54), Offset(52, 54), Offset(98, 122)]), l.near);
        for (final (x, col) in const [(14.0, Color(0xFFFF6B4A)), (24.0, Color(0xFFFF8E5E)), (62.0, Color(0xFFFFE3A0)), (74.0, Color(0xFFFFF6DA))]) {
          stroke(
            Path()
              ..moveTo(x, 122)
              ..quadraticBezierTo(x + (45 - x) * 0.45, 86, 45 + (x - 45) * 0.08, 55),
            col,
            2.4,
          );
        }
      case 'lamp':
        if (!lines) {
          c.drawRect(whole, Paint()..color = const Color(0xFF1A1220));
          c.drawRect(
            whole,
            Paint()
              ..shader = const RadialGradient(
                center: Alignment(0, 0.05),
                radius: 0.75,
                colors: [Color(0xB3FFB347), Color(0x00FFB347)],
              ).createShader(whole),
          );
        }
        fill(
          Path()
            ..moveTo(45, 40)
            ..quadraticBezierTo(60, 60, 45, 74)
            ..quadraticBezierTo(30, 60, 45, 40)
            ..close(),
          const Color(0xFFFFC24A),
        );
        fill(
          Path()
            ..moveTo(45, 53)
            ..quadraticBezierTo(52, 64, 45, 73)
            ..quadraticBezierTo(38, 64, 45, 53)
            ..close(),
          const Color(0xFFFFF3C4),
          shown: false,
        );
        fill(
          Path()
            ..moveTo(17, 74)
            ..quadraticBezierTo(45, 82, 73, 74)
            ..quadraticBezierTo(66, 98, 45, 98)
            ..quadraticBezierTo(24, 98, 17, 74)
            ..close(),
          const Color(0xFFB5603C),
        );
      case 'curve':
        sky();
        sun(const Offset(18, 24), 6);
        fill(hills(50, 8, 18), l.far);
        fill(hills(74, 6, 50), l.mid, shown: false);
        final way = Path()
          ..moveTo(104, 112)
          ..quadraticBezierTo(38, 112, 26, 66);
        stroke(way, l.near, 21);
        if (!lines) {
          stroke(way, l.accent, 17);
          final m = way.computeMetrics().first;
          for (var at = 6.0; at < m.length; at += 9) {
            final t = m.getTangentForOffset(at)!;
            c
              ..save()
              ..translate(t.position.dx, t.position.dy)
              ..rotate(-t.angle)
              ..drawRRect(RRect.fromLTRBR(-2.6, -4.5, 2.6, 1.5, const Radius.circular(1)), Paint()..color = _paper)
              ..restore();
          }
        }
        fill(circle(const Offset(26, 66), 8.6), l.accent, shown: false);
      default:
        sky();
        sun(const Offset(62, 30), 7);
        fill(hills(72, 7, 12), l.far);
        fill(hills(94, 6, 40), l.near);
    }
    if (!const {'umbrella', 'window', 'bite'}.contains(frame) && l.rain) rain();
  }
}
