import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'tour.dart';

/// A finger over the item in the light that shows what to do: tap it, hold it, or swipe across it.
class TourFinger extends StatefulWidget {
  const TourFinger({super.key, required this.hand, required this.light, this.once = false});

  final TourHand hand;

  /// One move, not again and again.
  final bool once;
  final ValueListenable<RRect?> light;

  /// On an item this low the finger comes from its lower corner and reaches [below] past it.
  static bool hangsOut(Rect item) => item.height < 72;
  static const double below = 44;

  static Duration _run(TourHand hand) => Duration(milliseconds: hand == TourHand.tap ? 1700 : 2400);

  /// How long one move takes to do its work: the tap is down, the ring full, the swipe across.
  static Duration works(TourHand hand) => switch (hand) {
    TourHand.none => Duration.zero,
    TourHand.tap => _run(hand) * 0.34,
    TourHand.hold => _run(hand) * 0.68,
    TourHand.swipe => _run(hand) * 0.72,
  };

  /// Where it points on an item. On a small one the finger comes from its lower corner, so the item can still be seen.
  static Offset tipOn(Rect item) => hangsOut(item)
      ? Offset(math.min(item.right - 12, item.center.dx + item.width * 0.22), item.bottom - math.min(10, item.height * 0.2))
      : item.center;

  @override
  State<TourFinger> createState() => _TourFingerState();
}

class _TourFingerState extends State<TourFinger> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: TourFinger._run(widget.hand));

  @override
  void initState() {
    super.initState();
    widget.once ? _c.forward() : _c.repeat();
  }

  late final TextPainter _hand = TextPainter(
    textDirection: TextDirection.ltr,
    text: TextSpan(
      text: String.fromCharCode(Icons.touch_app_rounded.codePoint),
      style: TextStyle(
        inherit: false,
        fontFamily: Icons.touch_app_rounded.fontFamily,
        package: Icons.touch_app_rounded.fontPackage,
        fontSize: _FingerPainter.size,
        color: Colors.white,
        shadows: const [Shadow(color: Color(0x99000000), blurRadius: 10, offset: Offset(0, 3))],
      ),
    ),
  )..layout();

  @override
  void dispose() {
    _c.dispose();
    _hand.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.infinite,
      painter: _FingerPainter(widget.hand, widget.light, _c, _hand, Theme.of(context).colorScheme.primary),
    ),
  );
}

class _FingerPainter extends CustomPainter {
  _FingerPainter(this.hand, this.light, this.time, this.icon, this.accent) : super(repaint: Listenable.merge([light, time]));

  final TourHand hand;
  final ValueListenable<RRect?> light;
  final Animation<double> time;
  final TextPainter icon;
  final Color accent;

  static const size = 46.0;

  /// Where the fingertip is in the icon.
  static const _tip = Offset(0.48, 0.27);

  /// [t] on its way from [a] to [b], 0 to 1.
  static double _part(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size _) {
    final at = light.value?.outerRect;
    if (at == null) return;
    switch (hand) {
      case TourHand.none:
        return;
      case TourHand.tap:
        _tap(canvas, at);
      case TourHand.hold:
        _hold(canvas, at);
      case TourHand.swipe:
        _swipe(canvas, at);
    }
  }

  void _finger(Canvas canvas, Offset tip, double opacity, {double press = 0}) {
    if (opacity <= 0) return;
    final scale = 1 - 0.1 * press;
    canvas
      ..saveLayer(null, Paint()..color = Colors.white.withValues(alpha: opacity))
      ..translate(tip.dx, tip.dy)
      ..scale(scale);
    icon.paint(canvas, Offset(-_tip.dx * size, -_tip.dy * size));
    canvas.restore();
  }

  void _ring(Canvas canvas, Offset c, double grown, {double from = 10, double to = 34}) {
    if (grown <= 0 || grown >= 1) return;
    canvas.drawCircle(
      c,
      ui.lerpDouble(from, to, Curves.easeOut.transform(grown))!,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = accent.withValues(alpha: 0.9 * (1 - grown)),
    );
  }

  void _tap(Canvas canvas, Rect at) {
    final t = time.value;
    final c = TourFinger.tipOn(at);
    final down = Curves.easeInOut.transform(_part(t, 0.12, 0.34)) - Curves.easeInOut.transform(_part(t, 0.44, 0.62));
    _ring(canvas, c, _part(t, 0.34, 0.8));
    _finger(canvas, c + Offset(8, 14) * (1 - down), _part(t, 0, 0.12) * (1 - _part(t, 0.88, 1)), press: down);
  }

  void _hold(Canvas canvas, Rect at) {
    final t = time.value;
    final c = TourFinger.tipOn(at);
    final down = Curves.easeInOut.transform(_part(t, 0.06, 0.18)) - Curves.easeInOut.transform(_part(t, 0.8, 0.9));
    final filled = _part(t, 0.2, 0.68);
    if (filled > 0 && t < 0.8) {
      final box = Rect.fromCircle(center: c, radius: 26);
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round;
      canvas
        ..drawCircle(c, 26, line..color = Colors.black.withValues(alpha: 0.35))
        ..drawArc(box, -math.pi / 2, 2 * math.pi * filled, false, line..color = accent);
    }
    _ring(canvas, c, _part(t, 0.68, 0.92), from: 26, to: 48);
    _finger(canvas, c + Offset(8, 14) * (1 - down), _part(t, 0, 0.08) * (1 - _part(t, 0.92, 1)), press: down);
  }

  void _swipe(Canvas canvas, Rect at) {
    final t = time.value;
    final along = Curves.easeInOutCubic.transform(_part(t, 0.16, 0.72));
    final y = at.top + at.height * 0.42;
    final from = Offset(at.left + at.width * 0.8, y), to = Offset(at.left + at.width * 0.2, y);
    // The finger moves on a slight arc, as a thumb does.
    final tip = Offset.lerp(from, to, along)! + Offset(0, 10 * math.pow(2 * along - 1, 2).toDouble());
    final seen = _part(t, 0, 0.12) * (1 - _part(t, 0.78, 0.94));
    if (along > 0 && seen > 0) {
      canvas.drawLine(
        from + const Offset(0, 10),
        tip,
        Paint()
          ..strokeWidth = 12
          ..strokeCap = StrokeCap.round
          ..shader = ui.Gradient.linear(from, tip, [accent.withValues(alpha: 0), accent.withValues(alpha: 0.75 * seen)]),
      );
    }
    _finger(canvas, tip, seen, press: _part(t, 0.08, 0.16) - _part(t, 0.72, 0.8));
  }

  @override
  bool shouldRepaint(_FingerPainter old) => old.hand != hand || old.light != light || old.accent != accent;
}
