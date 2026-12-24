import 'dart:async';
import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'marker_icon_cache.dart';
import 'stop_pins.dart';

/// A numbered place on a map; [behind] when it is over.
typedef MapStop = ({LatLng at, int number, bool behind});

/// The pins of [stops] as a map's markers, for a map that is zoomed to [zoom]. [open] is the one whose card is open: larger, and
/// in front of all.
Future<Set<Marker>> stopMarkers(
  List<MapStop> stops,
  PinLayout layout, {
  required double dpr,
  int? open,
  void Function(List<int> of)? onTap,
}) async {
  await PinArt.load([for (final s in stops) s.number], dpr);
  Future<Marker> marker(StopPin p, double side, int z) async {
    final of = p.of, s = stops[of.first];
    final box = pinBounds(side, lean: p.lean, stem: p.stem, more: p.more);
    return Marker(
      markerId: MarkerId('stop_${s.number}'),
      position: s.at,
      icon: await MarkerIconCache.instance.painted(
        'pin|${s.number}|$side|${p.lean.toStringAsFixed(2)}|${p.stem}|${p.more}|${s.behind}',
        box,
        dpr,
        (canvas) => paintPin(
          canvas,
          Offset.zero,
          side: side,
          sign: s.number,
          lean: p.lean,
          stem: p.stem,
          more: p.more,
          over: s.behind,
        ),
      ),
      anchor: Offset(-box.left / box.width, -box.top / box.height),
      zIndexInt: z,
      consumeTapEvents: onTap != null,
      onTap: onTap == null ? null : () => onTap(of),
    );
  }

  // Further south stands in front, and what is over behind all of it.
  final pins = layout.inOrder((i) => -stops[i].at.latitude);
  return {
    for (final (i, p) in pins.indexed) await marker(p, layout.side, (stops[p.of.first].behind ? 0 : 100) + i),
    if (open != null) await marker(StopPin([open], 0), math.max(layout.side + 8, 44), 400),
  };
}

/// The numbered places of the large map: laid out anew when the map is zoomed or turned, drawn anew only where that changes them.
class StopMarkers {
  StopMarkers({required this.dpr, required this.onTap, required this.onDrawn});

  final double Function() dpr;

  /// The places a tapped pin stands for, as their index in what is shown.
  final void Function(List<int> of) onTap;
  final VoidCallback onDrawn;

  List<MapStop> _stops = const [];
  int? _open;
  double _zoom = 14, _turned = 0;
  PinLayout? _layout;
  int _gen = 0, _drawing = 0;

  Set<Marker> markers = const {};

  void show(List<MapStop> stops, {int? open}) {
    _stops = stops;
    _open = open;
    _draw(anew: true);
  }

  void open(int? index) {
    if (index == _open) return;
    _open = index;
    _draw(anew: true);
  }

  /// The map looks from [at]. While it moves the pins follow in large steps, one at a time, and exactly once it is [still].
  void look(CameraPosition at, {bool still = false}) {
    final far = (at.zoom - _zoom).abs(), turned = (at.bearing - _turned).abs();
    if (still ? far < 0.02 && turned < 2 : far < 1 || _drawing > 0) return;
    _zoom = at.zoom;
    _turned = at.bearing;
    _draw();
  }

  void _draw({bool anew = false}) {
    final stops = _stops, open = _open;
    final rest = [
      for (var i = 0; i < stops.length; i++)
        if (i != open) i,
    ];
    final laid = PinLayout.of(
      screenSpots([for (final i in rest) stops[i].at], zoom: _zoom, bearing: _turned),
      behind: [for (final i in rest) stops[i].behind],
    );
    final layout = PinLayout(laid.side, [
      for (final p in laid.pins) StopPin([for (final i in p.of) rest[i]], p.lean, p.stem),
    ]);
    if (!anew && layout == _layout) return;
    _layout = layout;
    final gen = ++_gen;
    _drawing++;
    unawaited(
      stopMarkers(stops, layout, dpr: dpr(), open: open, onTap: onTap).then((m) {
        if (gen != _gen) return;
        markers = m;
        onDrawn();
      }).whenComplete(() => _drawing--),
    );
  }
}
