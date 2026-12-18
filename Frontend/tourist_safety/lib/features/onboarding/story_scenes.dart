// lib/features/onboarding/story_scenes.dart
//
// Small animated scenes that show what Saarthi does instead of saying it: the welcome pages and the
// first-run permission steps use them. Each scene plays a short story on a loop (a walk into a risky
// zone, an SOS hopping from phone to phone, an answer written with no internet). Under reduced motion
// each stands still on the frame that tells the story best. Loops run only while their ticker is on
// (off-screen pages and covered routes stop them).
import 'dart:math' as math;

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../app/widgets/saarthi_mark.dart';

const _good = Color(0xFF10B981);
const _warn = Color(0xFFF59E0B);
const _violet = Color(0xFF8B5CF6);

/// Runs [builder] with a looping 0..1 value; still at [stillAt] under reduced motion.
class StoryLoop extends StatefulWidget {
  const StoryLoop({super.key, required this.duration, required this.builder, this.stillAt = 0.7});

  final Duration duration;
  final double stillAt;
  final Widget Function(BuildContext context, double t) builder;

  @override
  State<StoryLoop> createState() => _StoryLoopState();
}

class _StoryLoopState extends State<StoryLoop> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c
        ..stop()
        ..value = widget.stillAt;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AnimatedBuilder(animation: _c, builder: (context, _) => widget.builder(context, _c.value));
}

/// 0..1 over [a]..[b] of [t], eased.
double _span(double t, double a, double b, [Curve curve = Curves.easeInOutCubic]) =>
    curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

/// In over [a]..[a+0.08], out over [b-0.08]..[b].
double _window(double t, double a, double b) => math.min(_span(t, a, a + 0.08), 1 - _span(t, b - 0.08, b));

/// A soft round stage the scenes stand on.
class _Stage extends StatelessWidget {
  const _Stage({required this.child, this.tint});

  final Widget child;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final c = tint ?? Theme.of(context).colorScheme.primary;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [c.withValues(alpha: 0.20), c.withValues(alpha: 0.0)], stops: const [0.2, 1]),
        ),
        // A picture, not text to read: its labels keep their size so they cannot overflow it.
        child: MediaQuery.withNoTextScaling(child: child),
      ),
    );
  }
}

class StoryBubble extends StatelessWidget {
  const StoryBubble({super.key, required this.icon, required this.size, this.color, this.lit = 1});

  final IconData icon;
  final double size;
  final Color? color;

  /// 0..1: how strongly it is picked out (ring and lift).
  final double lit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    return Transform.scale(
      scale: 1 + 0.12 * lit,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Color.lerp(scheme.surface, c, 0.12 * lit),
          shape: BoxShape.circle,
          border: Border.all(color: c.withValues(alpha: 0.30 + 0.5 * lit), width: 1 + lit),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 12, offset: const Offset(0, 4)),
            if (lit > 0) BoxShadow(color: c.withValues(alpha: 0.30 * lit), blurRadius: 18),
          ],
        ),
        child: Icon(icon, size: size * 0.46, color: c),
      ),
    );
  }
}

class StoryChip extends StatelessWidget {
  const StoryChip({super.key, required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Scales down, never overflows, when its scene is drawn small (a short screen, large text).
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: AppRadii.pillAll,
        border: Border.all(color: color.withValues(alpha: 0.45)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
        ],
      ),
      ),
    );
  }
}

/// Pops in (scale and fade) with [v] 0..1.
Widget _pop(double v, Widget child) => Opacity(
      opacity: v.clamp(0.0, 1.0),
      child: Transform.scale(scale: 0.8 + 0.2 * Curves.easeOutBack.transform(v.clamp(0.0, 1.0)), child: child),
    );

// ------------------------------------------------------------------------------------------ the whole app

/// A phone with Saarthi open (the score filling in, the SOS button), and the four things it does coming out of
/// it one after another, each tied to the phone by a line: "all of this, in your pocket".
class AppScene extends StatelessWidget {
  const AppScene({super.key});

  static const _items = [
    (Iconsax.discover, 'Good near you', Alignment(-1, -0.62)),
    (Iconsax.routing_2, 'Your trip plan', Alignment(1, -0.30)),
    (Iconsax.shield_tick, 'Safe, offline too', Alignment(-1, 0.42)),
    (Iconsax.message_question, 'Ask anything', Alignment(1, 0.74)),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _Stage(
      child: StoryLoop(
        duration: const Duration(milliseconds: 8000),
        stillAt: 0.8,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            final out = 1 - _span(t, 0.92, 1);
            final score = (86 * _span(t, 0.04, 0.3)).round();
            final phoneW = s * 0.40;
            final phoneH = s * 0.70;
            // The phone is drawn at one design size and scaled to fit, so a short screen or large text
            // shrinks the whole picture rather than squeezing what is on its screen.
            const d = 400.0;
            final phone = SizedBox(
              width: phoneW,
              height: phoneH,
              child: FittedBox(
                child: Container(
              width: d * 0.40,
              height: d * 0.70,
              padding: EdgeInsets.all(d * 0.018),
              decoration: BoxDecoration(
                color: scheme.onSurface.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(d * 0.07),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.16), blurRadius: 24, offset: const Offset(0, 10))],
              ),
              child: Container(
                padding: EdgeInsets.fromLTRB(d * 0.03, d * 0.035, d * 0.03, d * 0.03),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(d * 0.055),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        SaarthiMark(size: d * 0.05, color: scheme.primary, checkColor: scheme.onPrimary),
                        SizedBox(width: d * 0.012),
                        Expanded(
                          child: Container(
                            height: d * 0.016,
                            decoration: BoxDecoration(
                              color: scheme.outlineVariant,
                              borderRadius: AppRadii.pillAll,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    SizedBox.square(
                      dimension: d * 0.2,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.expand(
                            child: CircularProgressIndicator(
                              value: score / 100,
                              strokeWidth: d * 0.018,
                              strokeCap: StrokeCap.round,
                              color: _good,
                              backgroundColor: _good.withValues(alpha: 0.15),
                            ),
                          ),
                          Text(
                            '$score',
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontSize: d * 0.065),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: d * 0.012),
                    Text('Safe here', style: theme.textTheme.labelSmall?.copyWith(color: _good, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    Container(
                      height: d * 0.07,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: scheme.error, borderRadius: AppRadii.pillAll),
                      child: Text(
                        'SOS',
                        style: theme.textTheme.labelMedium?.copyWith(color: scheme.onError, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
                ),
              ),
            );
            return Opacity(
              opacity: out,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: Size.square(s),
                    painter: _Tethers(
                      color: scheme.primary.withValues(alpha: 0.35),
                      phone: Size(phoneW, phoneH),
                      ends: [
                        for (final (i, it) in _items.indexed) (it.$3, _span(t, 0.30 + i * 0.12, 0.38 + i * 0.12)),
                      ],
                    ),
                  ),
                  phone,
                  for (final (i, (icon, label, at)) in _items.indexed)
                    Align(
                      alignment: at,
                      child: _pop(
                        _span(t, 0.33 + i * 0.12, 0.43 + i * 0.12, Curves.linear),
                        // A small picture (short screen, large text) shrinks the chip rather than cutting it.
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: s * 0.46),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: StoryChip(icon: icon, label: label, color: i == 1 ? scheme.error : scheme.primary),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Lines from the phone's edge out to where each chip sits, drawn as far as [ends]' progress.
class _Tethers extends CustomPainter {
  _Tethers({required this.color, required this.phone, required this.ends});

  final Color color;
  final Size phone;
  final List<(Alignment, double)> ends;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final c = size.center(Offset.zero);
    for (final (at, v) in ends) {
      if (v <= 0) continue;
      final from = Offset(c.dx + at.x * phone.width / 2, c.dy + at.y * phone.height / 2 * 0.9);
      final to = Offset(c.dx + at.x * size.width * 0.36, from.dy);
      canvas.drawLine(from, Offset.lerp(from, to, v)!, paint);
      canvas.drawCircle(from, 2.5, paint..style = PaintingStyle.fill);
      paint.style = PaintingStyle.stroke;
    }
  }

  @override
  bool shouldRepaint(_Tethers old) => true;
}

// ------------------------------------------------------------------------------------------ safety score

/// A walk across a small map: the score follows the walker, and a warning comes up before the risky zone.
class ScoreScene extends StatelessWidget {
  const ScoreScene({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _Stage(
      tint: _good,
      child: StoryLoop(
        duration: const Duration(milliseconds: 7000),
        stillAt: 0.55,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            // Walk out 0..0.6, hold, walk back 0.7..0.95.
            final walk = t < 0.6 ? _span(t, 0.05, 0.6) : 1 - _span(t, 0.7, 0.95);
            final risk = _span(walk, 0.45, 0.85, Curves.easeInOut);
            final score = (88 - 46 * risk).round();
            final color = Color.lerp(_good, _warn, risk)!;
            final mapW = s * 0.80;
            final mapH = s * 0.56;
            final path = [Offset(mapW * 0.10, mapH * 0.78), Offset(mapW * 0.42, mapH * 0.62), Offset(mapW * 0.80, mapH * 0.28)];
            final walker = _along(path, walk);
            return Stack(
              alignment: Alignment.center,
              children: [
                Transform.translate(
                  offset: Offset(0, s * 0.10),
                  child: Container(
                    width: mapW,
                    height: mapH,
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(s * 0.08),
                      border: Border.all(color: scheme.outlineVariant),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 20, offset: const Offset(0, 8))],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(s * 0.08),
                      child: CustomPaint(
                        painter: _WalkPainter(
                          grid: scheme.outlineVariant,
                          route: scheme.primary,
                          zone: _warn,
                          path: path,
                          walked: walk,
                          walker: walker,
                          zonePulse: risk,
                        ),
                      ),
                    ),
                  ),
                ),
                // The score card.
                Transform.translate(
                  offset: Offset(-s * 0.26, -s * 0.26),
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: s * 0.04, vertical: s * 0.025),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: AppRadii.lgAll,
                      border: Border.all(color: color.withValues(alpha: 0.5)),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 14, offset: const Offset(0, 6))],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: s * 0.13,
                          child: CustomPaint(painter: _RingPainter(value: score / 100, color: color, track: scheme.outlineVariant)),
                        ),
                        SizedBox(width: s * 0.025),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('$score', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, height: 1)),
                            Text(risk > 0.5 ? 'Take care' : 'Safe area',
                                style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                Transform.translate(
                  offset: Offset(s * 0.20, -s * 0.30),
                  child: _pop(_span(walk, 0.35, 0.5), const StoryChip(icon: Iconsax.warning_2, label: 'Risky zone ahead', color: _warn)),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Offset _along(List<Offset> pts, double f) {
  var total = 0.0;
  for (var i = 1; i < pts.length; i++) {
    total += (pts[i] - pts[i - 1]).distance;
  }
  var d = total * f;
  for (var i = 1; i < pts.length; i++) {
    final seg = (pts[i] - pts[i - 1]).distance;
    if (d <= seg) return Offset.lerp(pts[i - 1], pts[i], seg == 0 ? 0 : d / seg)!;
    d -= seg;
  }
  return pts.last;
}

class _WalkPainter extends CustomPainter {
  _WalkPainter({
    required this.grid,
    required this.route,
    required this.zone,
    required this.path,
    required this.walked,
    required this.walker,
    required this.zonePulse,
  });

  final Color grid;
  final Color route;
  final Color zone;
  final List<Offset> path;
  final double walked;
  final Offset walker;
  final double zonePulse;

  @override
  void paint(Canvas canvas, Size size) {
    final g = Paint()
      ..color = grid.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    for (var x = size.width / 6; x < size.width; x += size.width / 6) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), g);
    }
    for (var y = size.height / 5; y < size.height; y += size.height / 5) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), g);
    }
    // The risky zone, brighter as the walker nears it.
    final zc = Offset(size.width * 0.82, size.height * 0.26);
    canvas.drawCircle(zc, size.width * 0.17, Paint()..color = zone.withValues(alpha: 0.14 + 0.16 * zonePulse));
    canvas.drawCircle(
      zc,
      size.width * 0.17,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = zone.withValues(alpha: 0.6),
    );
    final p = Path()..moveTo(path.first.dx, path.first.dy);
    for (final o in path.skip(1)) {
      p.lineTo(o.dx, o.dy);
    }
    final dash = Paint()
      ..color = route.withValues(alpha: 0.35)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final solid = Paint()
      ..color = route
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final m in p.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), dash);
      }
      canvas.drawPath(m.extractPath(0, m.length * walked), solid);
    }
    canvas.drawCircle(walker, 11, Paint()..color = route.withValues(alpha: 0.2));
    canvas.drawCircle(walker, 6.5, Paint()..color = Colors.white);
    canvas.drawCircle(walker, 4.5, Paint()..color = route);
  }

  @override
  bool shouldRepaint(_WalkPainter old) =>
      old.walked != walked || old.walker != walker || old.zonePulse != zonePulse || old.grid != grid || old.route != route;
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.color, required this.track});

  final double value;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width * 0.14;
    final r = Rect.fromLTWH(w / 2, w / 2, size.width - w, size.height - w);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, base..color = track.withValues(alpha: 0.5));
    canvas.drawArc(r, -math.pi / 2, math.pi * 2 * value, false, base..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color || old.track != track;
}

// ------------------------------------------------------------------------------------------ SOS

/// SOS is held until its ring fills, then the alert hops from phone to phone to a contact, with no signal.
class SosScene extends StatelessWidget {
  const SosScene({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sos = scheme.error;
    return _Stage(
      tint: sos,
      child: StoryLoop(
        duration: const Duration(milliseconds: 6400),
        stillAt: 0.8,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            final hold = _span(t, 0.05, 0.32, Curves.linear);
            final sent = t > 0.32;
            // Hops: SOS -> phone A -> phone B -> contact.
            final hops = [
              Offset(-s * 0.34, -s * 0.20),
              Offset(s * 0.02, -s * 0.38),
              Offset(s * 0.34, -s * 0.16),
            ];
            final reached = [for (var i = 0; i < 3; i++) _span(t, 0.36 + i * 0.12, 0.46 + i * 0.12)];
            final press = sent ? 1.0 : 0.94 + 0.06 * (1 - hold);
            return Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.square(
                  dimension: s,
                  child: CustomPaint(
                    painter: _HopPainter(
                      from: Offset(0, s * 0.12),
                      hops: hops,
                      reached: reached,
                      color: scheme.primary,
                    ),
                  ),
                ),
                // Waves out of the button once it is sent.
                if (sent)
                  for (final k in [0.0, 0.33, 0.66])
                    Transform.translate(
                      offset: Offset(0, s * 0.12),
                      child: Builder(builder: (context) {
                        final w = ((t - 0.32) * 2.2 + k) % 1;
                        return Container(
                          width: s * (0.3 + 0.5 * w),
                          height: s * (0.3 + 0.5 * w),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: sos.withValues(alpha: 0.4 * (1 - w)), width: 2),
                          ),
                        );
                      }),
                    ),
                Transform.translate(
                  offset: Offset(0, s * 0.12),
                  child: Transform.scale(
                    scale: press,
                    child: SizedBox.square(
                      dimension: s * 0.32,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: s * 0.28,
                            height: s * 0.28,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: sos,
                              shape: BoxShape.circle,
                              boxShadow: [BoxShadow(color: sos.withValues(alpha: 0.4), blurRadius: 24, offset: const Offset(0, 8))],
                            ),
                            child: Text(
                              'SOS',
                              style: theme.textTheme.titleLarge?.copyWith(color: scheme.onError, fontWeight: FontWeight.w900, letterSpacing: 1),
                            ),
                          ),
                          SizedBox.expand(
                            child: CircularProgressIndicator(
                              value: sent ? 1 : hold,
                              strokeWidth: 4,
                              color: sos,
                              backgroundColor: sos.withValues(alpha: 0.15),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                for (final (i, o) in hops.indexed)
                  Transform.translate(
                    offset: o,
                    child: StoryBubble(
                      icon: i == 2 ? Iconsax.profile_tick : Iconsax.mobile,
                      size: s * 0.15,
                      color: i == 2 && reached[2] >= 1 ? _good : scheme.primary,
                      lit: reached[i] >= 1 ? 1 - _span(t, 0.9, 1) : 0,
                    ),
                  ),
                Positioned(
                  bottom: s * 0.03,
                  child: AnimatedSwitcher(
                    duration: AppMotion.medium,
                    child: !sent
                        ? StoryChip(key: const ValueKey('hold'), icon: Iconsax.finger_cricle, label: 'Hold SOS', color: sos)
                        : reached[2] >= 1
                            ? const StoryChip(key: ValueKey('ok'), icon: Iconsax.tick_circle, label: 'Help is alerted', color: _good)
                            : StoryChip(key: const ValueKey('bt'), icon: Iconsax.bluetooth, label: 'No signal needed', color: scheme.primary),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HopPainter extends CustomPainter {
  _HopPainter({required this.from, required this.hops, required this.reached, required this.color});

  final Offset from;
  final List<Offset> hops;
  final List<double> reached;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    var a = c + from;
    for (var i = 0; i < hops.length; i++) {
      final b = c + hops[i];
      final line = Paint()
        ..color = color.withValues(alpha: 0.18)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(a, b, line);
      if (reached[i] > 0) {
        canvas.drawLine(a, Offset.lerp(a, b, reached[i])!, line..color = color.withValues(alpha: 0.8));
        if (reached[i] < 1) canvas.drawCircle(Offset.lerp(a, b, reached[i])!, 4, Paint()..color = color);
      }
      a = b;
    }
  }

  @override
  bool shouldRepaint(_HopPainter old) => true;
}

// ------------------------------------------------------------------------------------------ group

/// Three friends on a map, moving a little; a message goes round even with no network.
class GroupScene extends StatelessWidget {
  const GroupScene({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    return _Stage(
      child: StoryLoop(
        duration: const Duration(seconds: 8),
        stillAt: 0.45,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            final w = t * math.pi * 2;
            final people = [
              (Offset(-s * 0.22 + math.sin(w) * s * 0.03, -s * 0.08 + math.cos(w) * s * 0.02), 'A', scheme.primary),
              (Offset(s * 0.20 + math.cos(w) * s * 0.025, -s * 0.18 + math.sin(w * 2) * s * 0.015), 'R', _violet),
              (Offset(s * 0.04 + math.sin(w + 1) * s * 0.03, s * 0.16 + math.cos(w) * s * 0.02), 'S', _warn),
            ];
            final msg = _window(t, 0.2, 0.75);
            final reply = _window(t, 0.45, 0.9);
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: s * 0.80,
                  height: s * 0.62,
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(s * 0.10),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 20, offset: const Offset(0, 8))],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(s * 0.10),
                    child: CustomPaint(
                      painter: _GridPainter(line: scheme.outlineVariant),
                    ),
                  ),
                ),
                for (final (o, letter, c) in people)
                  Transform.translate(
                    offset: o,
                    child: Container(
                      width: s * 0.14,
                      height: s * 0.14,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.surface, width: 3),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 10, offset: const Offset(0, 4))],
                      ),
                      child: Text(letter, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
                    ),
                  ),
                Transform.translate(
                  offset: people[0].$1 + Offset(s * 0.02, -s * 0.15),
                  child: _pop(msg, _Speech(text: 'Meet at the gate?', color: scheme.primary, theme: theme)),
                ),
                Transform.translate(
                  offset: people[1].$1 + Offset(-s * 0.04, s * 0.16),
                  child: _pop(reply, _Speech(text: 'On my way', color: _violet, theme: theme)),
                ),
                Positioned(
                  bottom: s * 0.03,
                  child: StoryChip(icon: Iconsax.bluetooth, label: 'Works with no network', color: scheme.primary),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Speech extends StatelessWidget {
  const _Speech({required this.text, required this.color, required this.theme});

  final String text;
  final Color color;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 10, offset: const Offset(0, 4))],
        ),
        child: Text(text, style: theme.textTheme.labelMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
      );
}

class _GridPainter extends CustomPainter {
  _GridPainter({required this.line});

  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final g = Paint()
      ..color = line.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    for (var x = size.width / 6; x < size.width; x += size.width / 6) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), g);
    }
    for (var y = size.height / 5; y < size.height; y += size.height / 5) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), g);
    }
    final road = Paint()
      ..color = line
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, size.height * 0.55), Offset(size.width, size.height * 0.40), road);
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.line != line;
}

// ------------------------------------------------------------------------------------------ offline AI

/// A question, three typing dots, then an answer, all with the phone offline.
class AiScene extends StatelessWidget {
  const AiScene({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _Stage(
      tint: _violet,
      child: StoryLoop(
        duration: const Duration(milliseconds: 7500),
        stillAt: 0.8,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            final ask = _span(t, 0.06, 0.16);
            final typing = t > 0.2 && t < 0.42;
            final answerLines = [for (var i = 0; i < 3; i++) _span(t, 0.42 + i * 0.08, 0.50 + i * 0.08)];
            final out = 1 - _span(t, 0.92, 1);
            return Opacity(
              opacity: out,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: s * 0.74,
                    height: s * 0.74,
                    padding: EdgeInsets.all(s * 0.045),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(s * 0.09),
                      border: Border.all(color: scheme.outlineVariant),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 20, offset: const Offset(0, 8))],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            SaarthiMark(size: s * 0.07, color: scheme.primary, checkColor: scheme.onPrimary),
                            SizedBox(width: s * 0.02),
                            Flexible(
                              child: Text(
                                'Saarthi',
                                maxLines: 1,
                                overflow: TextOverflow.clip,
                                style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ),
                            const Spacer(),
                            Icon(Iconsax.wifi_square, size: s * 0.055, color: scheme.onSurfaceVariant),
                            const SizedBox(width: 2),
                            Text('Offline', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                          ],
                        ),
                        SizedBox(height: s * 0.04),
                        Align(
                          alignment: Alignment.centerRight,
                          child: _pop(
                            ask,
                            Container(
                              padding: EdgeInsets.symmetric(horizontal: s * 0.035, vertical: s * 0.022),
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                'Is this street safe at night?',
                                style: theme.textTheme.labelMedium?.copyWith(color: scheme.onPrimary, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: s * 0.03),
                        if (typing)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < 3; i++)
                                  Container(
                                    margin: const EdgeInsets.only(right: 4),
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: scheme.onSurfaceVariant.withValues(
                                        alpha: 0.3 + 0.6 * math.max(0.0, math.sin((t * 18 - i * 0.6) * math.pi)),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          )
                        else
                          for (final (i, f) in [0.92, 0.80, 0.55].indexed)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                margin: EdgeInsets.only(bottom: s * 0.018),
                                height: s * 0.035,
                                width: s * 0.62 * f * answerLines[i],
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerHighest,
                                  borderRadius: AppRadii.pillAll,
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                  Positioned(
                    bottom: s * 0.02,
                    child: _pop(answerLines[2], const StoryChip(icon: Iconsax.cpu, label: 'Answered on this phone', color: _violet)),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------ alerts

/// A bell rings and an alert slides down: what notifications are for.
class AlertScene extends StatelessWidget {
  const AlertScene({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _Stage(
      tint: _warn,
      child: StoryLoop(
        duration: const Duration(milliseconds: 5200),
        stillAt: 0.5,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            final ring = t < 0.3 ? math.sin(t * 60) * (1 - t / 0.3) * 0.35 : 0.0;
            final card = _window(t, 0.15, 0.9);
            return Stack(
              alignment: Alignment.center,
              children: [
                Transform.translate(
                  offset: Offset(0, s * 0.12),
                  child: Transform.rotate(
                    angle: ring,
                    alignment: Alignment.topCenter,
                    child: StoryBubble(icon: Iconsax.notification_bing, size: s * 0.32, color: _warn, lit: t < 0.3 ? 1 : 0),
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, -s * 0.24 - (1 - card) * s * 0.12),
                  child: Opacity(
                    opacity: card,
                    child: Container(
                      width: s * 0.82,
                      padding: EdgeInsets.all(s * 0.035),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: AppRadii.lgAll,
                        border: Border.all(color: scheme.error.withValues(alpha: 0.4)),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 18, offset: const Offset(0, 8))],
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: s * 0.11,
                            height: s * 0.11,
                            decoration: BoxDecoration(color: scheme.error, shape: BoxShape.circle),
                            child: Icon(Iconsax.danger, color: scheme.onError, size: s * 0.06),
                          ),
                          SizedBox(width: s * 0.03),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Riya needs help', style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
                                Text('SOS from your group, 300 m away',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------ battery

/// A shield over a battery with a steady pulse line: protection keeps running, using little power.
class BatteryScene extends StatelessWidget {
  const BatteryScene({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _Stage(
      tint: _good,
      child: StoryLoop(
        duration: const Duration(milliseconds: 3600),
        stillAt: 0.4,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: s * 0.36,
                  height: s * 0.58,
                  padding: EdgeInsets.all(s * 0.025),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(s * 0.06),
                    border: Border.all(color: scheme.outlineVariant, width: 3),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      for (var i = 0; i < 4; i++)
                        Container(
                          height: s * 0.1,
                          margin: EdgeInsets.only(top: s * 0.02),
                          decoration: BoxDecoration(
                            color: _good.withValues(alpha: i == 0 ? 0.25 + 0.5 * math.sin(t * math.pi).abs() : 0.85),
                            borderRadius: BorderRadius.circular(s * 0.02),
                          ),
                        ),
                    ],
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, -s * 0.31),
                  child: Container(
                    width: s * 0.12,
                    height: s * 0.04,
                    decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(4)),
                  ),
                ),
                SizedBox(
                  width: s * 0.86,
                  height: s * 0.2,
                  child: CustomPaint(painter: _PulsePainter(t: t, color: scheme.primary)),
                ),
                Transform.translate(
                  offset: Offset(s * 0.24, s * 0.22),
                  child: StoryBubble(icon: Iconsax.shield_tick, size: s * 0.18, color: scheme.primary, lit: 0.5 + 0.5 * math.sin(t * math.pi * 2)),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _PulsePainter extends CustomPainter {
  _PulsePainter({required this.t, required this.color});

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Path();
    final mid = size.height / 2;
    for (var x = 0.0; x <= size.width; x += 2) {
      final f = x / size.width;
      final d = ((f - t) % 1 + 1) % 1; // distance behind the beat
      final beat = d < 0.08 ? math.sin(d / 0.08 * math.pi * 2) * mid * 0.8 : 0.0;
      final y = mid - beat;
      if (x == 0) {
        p.moveTo(x, y);
      } else {
        p.lineTo(x, y);
      }
    }
    canvas.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(_PulsePainter old) => old.t != t || old.color != color;
}

// ------------------------------------------------------------------------------------------ explore

/// A card of places that are good right now pops in one by one (each with how far it is), then a
/// "Listen" chip: the story of the place, read aloud when you get there.
class ExploreScene extends StatelessWidget {
  const ExploreScene({super.key});

  static const _orange = Color(0xFFF97316);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const places = [
      (Iconsax.sun_1, 'Sunrise point', '2.1 km', _warn),
      (Iconsax.tree, 'Botanical garden', '900 m', _good),
      (Iconsax.coffee, 'Tea factory', '1.4 km', _orange),
    ];
    return _Stage(
      tint: _orange,
      child: StoryLoop(
        duration: const Duration(milliseconds: 7000),
        stillAt: 0.85,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            final out = 1 - _span(t, 0.92, 1);
            return Opacity(
              opacity: out,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: s * 0.74,
                    padding: EdgeInsets.all(s * 0.045),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(s * 0.09),
                      border: Border.all(color: scheme.outlineVariant),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 20, offset: const Offset(0, 8)),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(Iconsax.discover, size: s * 0.06, color: _orange),
                            SizedBox(width: s * 0.02),
                            Text('Good now', style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
                          ],
                        ),
                        SizedBox(height: s * 0.03),
                        for (final (i, (icon, name, far, c)) in places.indexed)
                          _pop(
                            _span(t, 0.08 + i * 0.12, 0.2 + i * 0.12),
                            Container(
                              margin: EdgeInsets.only(bottom: s * 0.02),
                              padding: EdgeInsets.all(s * 0.025),
                              decoration: BoxDecoration(
                                color: c.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(s * 0.04),
                              ),
                              child: Row(
                                children: [
                                  Icon(icon, size: s * 0.06, color: c),
                                  SizedBox(width: s * 0.025),
                                  Expanded(
                                    child: Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.clip,
                                      style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                  Text(far, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Positioned(
                    bottom: s * 0.04,
                    child: _pop(
                      _span(t, 0.5, 0.6),
                      const StoryChip(icon: Iconsax.sound, label: 'Listen: its story, 2 min', color: _orange),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------ trip

/// A ticket slides in and becomes a day plan: the journey, the stay, a place, each with its time.
class TripScene extends StatelessWidget {
  const TripScene({super.key});

  static const _blue = Color(0xFF3B82F6);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const rows = [
      (Iconsax.bus, 'Train to Ooty', '06:10', _blue),
      (Iconsax.home_2, 'Check in', '14:00', _violet),
      (Iconsax.tree, 'Rose garden', '16:30', _good),
    ];
    return _Stage(
      tint: _blue,
      child: StoryLoop(
        duration: const Duration(milliseconds: 7000),
        stillAt: 0.85,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            final ticket = _span(t, 0.04, 0.18);
            final fold = _span(t, 0.22, 0.32);
            final out = 1 - _span(t, 0.92, 1);
            return Opacity(
              opacity: out,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // The ticket: slides in, then shrinks away into the plan.
                  Opacity(
                    opacity: (ticket * (1 - fold)).clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset((1 - ticket) * -s * 0.4, -fold * s * 0.15),
                      child: Transform.scale(
                        scale: 1 - 0.4 * fold,
                        child: Container(
                          width: s * 0.62,
                          padding: EdgeInsets.all(s * 0.04),
                          decoration: BoxDecoration(
                            color: _blue,
                            borderRadius: BorderRadius.circular(s * 0.05),
                          ),
                          child: Row(
                            children: [
                              Icon(Iconsax.ticket, color: Colors.white, size: s * 0.08),
                              SizedBox(width: s * 0.03),
                              Expanded(
                                child: Text(
                                  'Train ticket\nChennai to Ooty',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  // The plan it became.
                  Opacity(
                    opacity: fold,
                    child: Container(
                      width: s * 0.74,
                      padding: EdgeInsets.all(s * 0.045),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(s * 0.09),
                        border: Border.all(color: scheme.outlineVariant),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 20, offset: const Offset(0, 8)),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('Saturday', style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
                          SizedBox(height: s * 0.03),
                          for (final (i, (icon, name, at, c)) in rows.indexed)
                            _pop(
                              _span(t, 0.3 + i * 0.1, 0.4 + i * 0.1),
                              Padding(
                                padding: EdgeInsets.only(bottom: s * 0.025),
                                child: Row(
                                  children: [
                                    Text(
                                      at,
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                    SizedBox(width: s * 0.03),
                                    Container(
                                      width: s * 0.075,
                                      height: s * 0.075,
                                      decoration: BoxDecoration(
                                        color: c.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(s * 0.025),
                                      ),
                                      child: Icon(icon, size: s * 0.045, color: c),
                                    ),
                                    SizedBox(width: s * 0.025),
                                    Expanded(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.clip,
                                        style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: s * 0.06,
                    child: _pop(
                      _span(t, 0.62, 0.72),
                      const StoryChip(icon: Iconsax.calendar_tick, label: 'Planned from your ticket', color: _blue),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------ fair price

/// A quote comes in ("Auto to the peak, 300?"), a bar fills from fair to too high, a pin drops at the
/// quote, and the verdict pops up with the fair range.
class FareScene extends StatelessWidget {
  const FareScene({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const red = Color(0xFFEF4444);
    return _Stage(
      tint: _violet,
      child: StoryLoop(
        duration: const Duration(milliseconds: 7000),
        stillAt: 0.8,
        builder: (context, t) => LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth;
            final ask = _span(t, 0.06, 0.16);
            final bar = _span(t, 0.22, 0.45);
            final pin = _span(t, 0.48, 0.58, Curves.easeOutBack);
            final out = 1 - _span(t, 0.92, 1);
            final w = s * 0.62;
            return Opacity(
              opacity: out,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: s * 0.74,
                    padding: EdgeInsets.all(s * 0.045),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(s * 0.09),
                      border: Border.all(color: scheme.outlineVariant),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 20, offset: const Offset(0, 8)),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerRight,
                          child: _pop(
                            ask,
                            Container(
                              padding: EdgeInsets.symmetric(horizontal: s * 0.035, vertical: s * 0.022),
                              decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(14)),
                              child: Text(
                                'Auto to the peak for \u20B9300?',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: scheme.onPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: s * 0.06),
                        Opacity(
                          opacity: bar,
                          child: Text(
                            'Fair \u20B9140 to 180',
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                        SizedBox(height: s * 0.04),
                        SizedBox(
                          height: s * 0.09,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: 0,
                                top: s * 0.03,
                                width: w * bar,
                                height: s * 0.03,
                                child: ClipRRect(
                                  borderRadius: AppRadii.pillAll,
                                  child: Row(
                                    children: [
                                      Expanded(flex: 4, child: Container(color: _good)),
                                      Expanded(flex: 2, child: Container(color: _warn)),
                                      Expanded(flex: 3, child: Container(color: red)),
                                    ],
                                  ),
                                ),
                              ),
                              Positioned(
                                left: w * 0.82 - 2,
                                top: 0,
                                width: 4,
                                height: s * 0.09 * pin,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: scheme.onSurface,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    bottom: s * 0.06,
                    child: _pop(
                      _span(t, 0.6, 0.7),
                      const StoryChip(icon: Iconsax.warning_2, label: 'Too high: offer \u20B9180', color: red),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
