// lib/features/map/marker_icon_cache.dart
//
// Marker bitmaps are decoded/painted once per (asset, size, pixel ratio) instead of for every
// marker on every rebuild. Failures are not cached.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

class MarkerIconCache {
  MarkerIconCache._();
  static final MarkerIconCache instance = MarkerIconCache._();

  final _cache = <String, Future<BitmapDescriptor>>{};

  void clear() => _cache.clear();

  Future<BitmapDescriptor> _once(String key, Future<BitmapDescriptor> Function() make) {
    return _cache.putIfAbsent(key, () {
      return make().catchError((Object e) {
        debugPrint('[markers] $key: $e');
        _cache.remove(key);
        return BitmapDescriptor.defaultMarker;
      });
    });
  }

  /// A PNG asset scaled to [logicalWidth] dp.
  Future<BitmapDescriptor> asset(String path, {required double logicalWidth, required double dpr}) {
    return _once('a|$path|$logicalWidth|$dpr', () async {
      final data = await rootBundle.load(path);
      final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(),
        targetWidth: (logicalWidth * dpr).round(),
      );
      final frame = await codec.getNextFrame();
      final bytes = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      // Drawn at device pixels: the ratio makes the map show it at its dp size, not 2-3x bigger.
      return BitmapDescriptor.bytes(bytes!.buffer.asUint8List(), imagePixelRatio: dpr);
    });
  }

  /// The drawn pin used past the 25 asset pins (and when an asset is missing).
  Future<BitmapDescriptor> numbered(int number, Color color, double dpr) {
    return _once('n|$number|${color.toARGB32()}|$dpr', () async {
      const size = Size(35, 48);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(dpr, dpr);
      final path = Path()
        ..moveTo(size.width / 2, size.height)
        ..quadraticBezierTo(0, size.height * 0.6, size.width / 2, 0)
        ..quadraticBezierTo(size.width, size.height * 0.6, size.width / 2, size.height);
      canvas.drawPath(path, Paint()..color = color);
      canvas.drawCircle(Offset(size.width / 2, size.width / 2 - 2), size.width * 0.3, Paint()..color = Colors.white);
      final tp = TextPainter(
        text: TextSpan(text: '$number', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color)),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width / 2 - tp.width / 2, size.width / 2 - tp.height / 2 - 2));
      final img = await recorder.endRecording().toImage((size.width * dpr).toInt(), (size.height * dpr).toInt());
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      return BitmapDescriptor.bytes(data!.buffer.asUint8List(), imagePixelRatio: dpr);
    });
  }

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
      final img = await recorder.endRecording().toImage((d * dpr).toInt(), (d * dpr).toInt());
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      return BitmapDescriptor.bytes(data!.buffer.asUint8List(), imagePixelRatio: dpr);
    });
  }
}
