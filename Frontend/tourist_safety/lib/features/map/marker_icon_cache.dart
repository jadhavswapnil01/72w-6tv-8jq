// lib/features/map/marker_icon_cache.dart
//
// Marker bitmaps are painted once per look, size and pixel ratio instead of for every marker on every rebuild. Failures are
// not cached.
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

class MarkerIconCache {
  MarkerIconCache._();
  static final MarkerIconCache instance = MarkerIconCache._();

  final _cache = <String, Future<BitmapDescriptor>>{};

  /// Numbered pins lean and stand in many ways; the ones used last are worth keeping.
  static const _most = 240;

  void clear() => _cache.clear();

  Future<BitmapDescriptor> _once(String key, Future<BitmapDescriptor> Function() make) {
    if (_cache.remove(key) case final had?) return _cache[key] = had;
    if (_cache.length >= _most) _cache.remove(_cache.keys.first);
    return _cache[key] = make().catchError((Object e) {
      debugPrint('[markers] $key: $e');
      _cache.remove(key);
      return BitmapDescriptor.defaultMarker;
    });
  }

  /// What [paint] draws around the point it marks, which is the origin; [box] is how far that reaches, in dp.
  Future<BitmapDescriptor> painted(String key, Rect box, double dpr, void Function(Canvas canvas) paint) =>
      _once('p|$key|$dpr', () {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)
          ..scale(dpr, dpr)
          ..translate(-box.left, -box.top);
        paint(canvas);
        return _done(recorder, box.width, box.height, dpr);
      });

  /// The pin of a point somebody holds or taps: a drop with a white eye, larger than the trip's own pins.
  Future<BitmapDescriptor> drop(Color color, double dpr) => _once('d|${color.toARGB32()}|$dpr', () async {
    const w = 38.0, h = 50.0, r = 16.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr, dpr);
    const c = Offset(w / 2, r + 2);
    final shape = Path()
      ..moveTo(w / 2, h - 2)
      ..cubicTo(w / 2 - 4, h - 14, w / 2 - r, r + 14, w / 2 - r, r + 2)
      ..arcToPoint(const Offset(w / 2 + r, r + 2), radius: const Radius.circular(r))
      ..cubicTo(w / 2 + r, r + 14, w / 2 + 4, h - 14, w / 2, h - 2)
      ..close();
    canvas
      ..drawPath(shape, Paint()..color = color)
      ..drawPath(
        shape,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      )
      ..drawCircle(c, 6.5, Paint()..color = Colors.white);
    return _done(recorder, w, h, dpr);
  });

  /// The traveller, as Google draws it: a blue dot with a white ring. [live]: the phone finds it now; else it is the last place
  /// that is known, and says so with a small clock.
  Future<BitmapDescriptor> me(double dpr, {required bool live}) {
    final r = live ? 8.5 : 12.0;
    return painted('me|$live', Rect.fromCircle(center: Offset.zero, radius: r + 4), dpr, (canvas) {
      canvas
        ..drawCircle(
          const Offset(0, 1),
          r + 0.5,
          Paint()
            ..color = const Color(0x59000000)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
        )
        ..drawCircle(Offset.zero, r, Paint()..color = Colors.white)
        ..drawCircle(Offset.zero, r - 2.5, Paint()..color = const Color(0xFF1A73E8));
      if (live) return;
      const icon = Icons.schedule_rounded;
      final sign = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(fontSize: 14, height: 1, fontFamily: icon.fontFamily, package: icon.fontPackage, color: Colors.white),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      sign
        ..paint(canvas, -Offset(sign.width / 2, sign.height / 2))
        ..dispose();
    });
  }

  /// A place found near the traveller: the sign of its kind in a coloured disc, [d] wide.
  Future<BitmapDescriptor> disc(IconData icon, Color color, double dpr, {double d = 34}) =>
      _once('k|${icon.codePoint}|${color.toARGB32()}|$dpr|$d', () async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)..scale(dpr, dpr);
        final c = Offset(d / 2, d / 2);
        canvas
          ..drawCircle(c, d / 2 - 1, Paint()..color = Colors.white)
          ..drawCircle(c, d / 2 - 3, Paint()..color = color);
        final sign = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(fontSize: d / 2, fontFamily: icon.fontFamily, package: icon.fontPackage, color: Colors.white),
          ),
          textDirection: ui.TextDirection.ltr,
        )..layout();
        sign.paint(canvas, c - Offset(sign.width / 2, sign.height / 2));
        return _done(recorder, d, d, dpr);
      });

  Future<BitmapDescriptor> _done(ui.PictureRecorder recorder, double w, double h, double dpr) async {
    final img = await recorder.endRecording().toImage((w * dpr).ceil(), (h * dpr).ceil());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return BitmapDescriptor.bytes(data!.buffer.asUint8List(), imagePixelRatio: dpr);
  }

  /// A round pin with initials, for people on the live map.
  Future<BitmapDescriptor> initials(String text, Color color, double dpr) {
    final label = text.trim().isEmpty ? '?' : text.trim().substring(0, text.trim().length >= 2 ? 2 : 1).toUpperCase();
    return _once('i|$label|${color.toARGB32()}|$dpr', () async {
      const d = 44.0;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(dpr, dpr);
      canvas.drawCircle(const Offset(d / 2, d / 2), d / 2, Paint()..color = Colors.white);
      canvas.drawCircle(const Offset(d / 2, d / 2), d / 2 - 3, Paint()..color = color);
      final tp = TextPainter(
        text: TextSpan(text: label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(d / 2 - tp.width / 2, d / 2 - tp.height / 2));
      return _done(recorder, d, d, dpr);
    });
  }
}
