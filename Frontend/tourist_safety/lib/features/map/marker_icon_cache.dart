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
