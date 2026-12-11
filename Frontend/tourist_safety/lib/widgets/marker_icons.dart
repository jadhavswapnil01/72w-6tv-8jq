// NEW FILE  ->  lib/widgets/marker_icons.dart
//
// One implementation of the itinerary pin icons, replacing the copies in itenarary.dart and
// enhanced_map_view_screen.dart. Icons are cached, so rebuilding the map objects (done often:
// every geofence refresh) no longer re-decodes the PNGs.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../utils/app_colors.dart';
import '../utils/theme_manager.dart';

abstract final class MarkerIcons {
  static final _cache = <String, BitmapDescriptor>{};

  static void clear() => _cache.clear();

  /// Pin for stop [index] (0-based): the artwork for 1..25, a drawn pin after that.
  static Future<BitmapDescriptor> itinerary(BuildContext context, int index, {required bool hasDate}) =>
      index < 25
          ? asset(context, 'assets/icons/itinerary/${index + 1}.png', logicalWidth: 44)
          : numbered(context, index + 1, hasDate: hasDate);

  /// An asset image scaled to [logicalWidth] dp at the screen's density.
  static Future<BitmapDescriptor> asset(BuildContext context, String path, {required double logicalWidth}) async {
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 3.0; // read before any await
    final key = '$path@$logicalWidth@$ratio';
    final hit = _cache[key];
    if (hit != null) return hit;
    try {
      final data = await rootBundle.load(path);
      final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(),
        targetWidth: (logicalWidth * ratio).round(),
      );
      final frame = await codec.getNextFrame();
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      return _cache[key] = BitmapDescriptor.bytes(png!.buffer.asUint8List(), imagePixelRatio: ratio);
    } catch (e) {
      debugPrint('[markers] could not load $path: $e');
      return BitmapDescriptor.defaultMarker;
    }
  }

  /// A drawn numbered pin, for stops after the 25th. Coloured by whether the stop has dates.
  static Future<BitmapDescriptor> numbered(BuildContext context, int number, {required bool hasDate}) async {
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 3.0;
    final dark = ThemeManager().isDarkMode;
    final key = 'n$number@$hasDate@$ratio@$dark';
    final hit = _cache[key];
    if (hit != null) return hit;

    const size = Size(35, 48);
    final color = hasDate ? AppColors.primary : AppColors.warning;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio, ratio);

    final path = Path()
      ..moveTo(size.width / 2, size.height)
      ..quadraticBezierTo(0, size.height * 0.6, size.width / 2, 0)
      ..quadraticBezierTo(size.width, size.height * 0.6, size.width / 2, size.height);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawCircle(Offset(size.width / 2, size.width / 2 - 2), size.width * 0.3, Paint()..color = Colors.white);

    final text = TextPainter(
      text: TextSpan(
        text: '$number',
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    text.paint(canvas, Offset(size.width / 2 - text.width / 2, size.width / 2 - text.height / 2 - 2));

    final image = await recorder.endRecording().toImage((size.width * ratio).toInt(), (size.height * ratio).toInt());
    final Uint8List bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    image.dispose();
    return _cache[key] = BitmapDescriptor.bytes(bytes, imagePixelRatio: ratio);
  }
}
