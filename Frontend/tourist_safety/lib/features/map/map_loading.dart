import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/tour/tour.dart';
import '../../core/ui/loading_mark.dart';

/// Where the map is about to be: a sketch of one in its own colours, and what is going on.
class MapLoading extends StatelessWidget {
  const MapLoading({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(child: CustomPaint(painter: _MapSketch(dark: dark), isComplex: true)),
        // The tour says it itself, right on top of this.
        ValueListenableBuilder(
          valueListenable: Tour.showing,
          builder: (context, tour, mark) => tour ? const SizedBox.shrink() : mark!,
          child: const Center(child: LoadingMark(icon: Iconsax.map_1, words: 'Loading the map')),
        ),
      ],
    );
  }
}

/// A river, two parks and streets, as faint as the real map draws them. Drawn once.
class _MapSketch extends CustomPainter {
  const _MapSketch({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    // The colours of assets/map_style.json and map_style_dark.json.
    final land = dark ? const Color(0xFF242F3E) : const Color(0xFFFFFFFF);
    final road = dark ? const Color(0xFF323B48) : const Color(0xFFEEEEEE);
    final park = dark ? const Color(0xFF263C3F) : const Color(0xFFF2F7F2);
    final water = dark ? const Color(0xFF17263C) : const Color(0xFFE4F6E9);
    final w = size.width, h = size.height;
    canvas
      ..clipRect(Offset.zero & size)
      ..drawColor(land, BlendMode.src)
      ..drawPath(
        Path()
          ..moveTo(w * 1.1, h * 0.10)
          ..cubicTo(w * 0.62, h * 0.20, w * 0.86, h * 0.36, w * 0.50, h * 0.44)
          ..cubicTo(w * 0.18, h * 0.51, w * 0.30, h * 0.66, -w * 0.1, h * 0.74),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.11
          ..color = water,
      );

    void block(Rect r, double turn) {
      canvas
        ..save()
        ..translate(r.center.dx, r.center.dy)
        ..rotate(turn)
        ..drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: r.width, height: r.height), const Radius.circular(14)),
          Paint()..color = park,
        )
        ..restore();
    }

    block(Rect.fromLTWH(w * 0.07, h * 0.20, w * 0.34, h * 0.13), -0.18);
    block(Rect.fromLTWH(w * 0.56, h * 0.60, w * 0.36, h * 0.15), -0.12);

    void street(double width, List<Offset> at) {
      final path = Path()..moveTo(at.first.dx * w, at.first.dy * h);
      for (final p in at.skip(1)) {
        path.lineTo(p.dx * w, p.dy * h);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = road,
      );
    }

    for (final x in const [0.02, 0.24, 0.70, 0.94]) {
      street(5, [Offset(x + 0.10, -0.02), Offset(x - 0.02, 0.48), Offset(x + 0.04, 1.02)]);
    }
    for (final y in const [0.14, 0.40, 0.56, 0.80, 0.92]) {
      street(5, [Offset(-0.02, y + 0.03), Offset(0.45, y - 0.02), Offset(1.02, y - 0.06)]);
    }
    street(12, const [Offset(0.44, -0.02), Offset(0.40, 0.30), Offset(0.54, 0.62), Offset(0.48, 1.02)]);
    street(12, const [Offset(-0.02, 0.34), Offset(0.40, 0.30), Offset(1.02, 0.22)]);
    street(12, const [Offset(-0.02, 0.76), Offset(0.54, 0.62), Offset(1.02, 0.52)]);
  }

  @override
  bool shouldRepaint(_MapSketch old) => old.dark != dark;
}
