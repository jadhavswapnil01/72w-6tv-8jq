import 'package:flutter/widgets.dart';

/// The Saarthi mark (shield + check), geometry identical to the native splash vector
/// (`res/drawable/saarthi_mark.xml`) so the native → Flutter splash hand-off is invisible.
class SaarthiMark extends StatelessWidget {
  const SaarthiMark({
    super.key,
    this.size = 96,
    required this.color,
    required this.checkColor,
  });

  final double size;
  final Color color;
  final Color checkColor;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Saarthi',
    child: CustomPaint(
      size: Size.square(size),
      painter: SaarthiMarkPainter(color, checkColor),
    ),
  );
}

class SaarthiMarkPainter extends CustomPainter {
  SaarthiMarkPainter(this.color, this.checkColor);

  final Color color;
  final Color checkColor;

  /// Material "shield": M12,1 L3,5 v6 c0,5.55 3.84,10.74 9,12 5.16,-1.26 9,-6.45 9,-12 V5 Z.
  static Path shieldPath(double size) {
    final k = size / 24;
    return Path()
      ..moveTo(12 * k, 1 * k)
      ..lineTo(3 * k, 5 * k)
      ..lineTo(3 * k, 11 * k)
      ..cubicTo(3 * k, 16.55 * k, 6.84 * k, 21.74 * k, 12 * k, 23 * k)
      ..cubicTo(17.16 * k, 21.74 * k, 21 * k, 16.55 * k, 21 * k, 11 * k)
      ..lineTo(21 * k, 5 * k)
      ..close();
  }

  /// Check: M8.2,11.8 L10.8,14.4 L16,9.2, stroke 1.8, round caps and joins.
  static Path checkPath(double size) {
    final k = size / 24;
    return Path()
      ..moveTo(8.2 * k, 11.8 * k)
      ..lineTo(10.8 * k, 14.4 * k)
      ..lineTo(16 * k, 9.2 * k);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    canvas.drawPath(shieldPath(s), Paint()..color = color);
    canvas.drawPath(
      checkPath(s),
      Paint()
        ..color = checkColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 * s / 24
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(SaarthiMarkPainter old) =>
      old.color != color || old.checkColor != checkColor;
}

/// Vertical shift that puts the splash mark on the display centre (where Android draws the
/// native splash icon) when the Flutter view is shorter than the display (navigation bar).
double splashMarkOffset({
  required double displayHeight,
  required double viewHeight,
}) => (displayHeight - viewHeight) / 2;
