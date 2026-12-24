import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'trip_map_model.dart';
import 'trip_roads.dart';

/// The lines on the map: thin, dashed and rounded, without a border, so the map's own roads stay readable.
///
/// Android draws a line's width in dp but its dashes in raw pixels, so the dashes are multiplied by [dpr].
class MapLines {
  const MapLines(this.dpr);

  final double dpr;

  static const int width = 3;
  static const Color here = Color(0xFF1A73E8);

  List<PatternItem> _dash(double dash, double gap) => [PatternItem.dash(dash * dpr), PatternItem.gap(gap * dpr)];
  List<PatternItem> get _dots => [PatternItem.dot, PatternItem.gap(6 * dpr)];

  Polyline _line(String id, List<LatLng> points, Color color, {int z = 2, int wide = width, List<PatternItem>? pattern, Cap cap = Cap.roundCap}) =>
      Polyline(
        polylineId: PolylineId(id),
        points: points,
        color: color,
        width: wide,
        zIndex: z,
        startCap: cap,
        endCap: cap,
        jointType: JointType.round,
        patterns: pattern ?? _dash(9, 6),
      );

  /// The ways of the trip. The day that counts is strong, the others stand back, what is done is grey. On foot it is dotted, a
  /// railway has its sleepers, a flight long dashes.
  Set<Polyline> trip(List<DrawnWay> ways, {required Color color, required Color doneColor}) {
    final some = ways.any((w) => w.strong);
    Iterable<Polyline> lines(DrawnWay w) {
      final ink = w.strong
          ? color
          : w.when == LegWhen.done
          ? doneColor.withValues(alpha: 0.7)
          : color.withValues(alpha: some ? 0.42 : 0.8);
      final z = w.strong ? 3 : (w.when == LegWhen.done ? 1 : 2);
      return switch (w.kind) {
        WayKind.walk || WayKind.water => [_line(w.id, w.points, ink, z: z, pattern: _dots)],
        WayKind.air => [_line(w.id, w.points, ink, z: z, pattern: _dash(16, 9))],
        WayKind.rail || WayKind.metro => [
          _line(w.id, w.points, ink, z: z, wide: 2, pattern: const []),
          _line('${w.id}_s', w.points, ink, z: z, wide: 7, pattern: _dash(1.6, 9), cap: Cap.buttCap),
        ],
        WayKind.road => [_line(w.id, w.points, ink, z: z)],
      };
    }

    return {for (final w in ways) ...lines(w)};
  }

  /// The way from the traveller to the chosen stop; on foot it is dotted.
  Set<Polyline> way(RoadLeg? leg) =>
      leg == null || !leg.onRoad ? const {} : {_line('way', leg.line, here, z: 6, pattern: leg.mode == 'WALK' ? _dots : null)};

  /// The other ways to the same place, behind the chosen one.
  Set<Polyline> besides(Iterable<RoadLeg> legs) => {
    for (final (i, l) in legs.indexed) _line('beside_$i', l.line, here.withValues(alpha: 0.35), z: 4, pattern: const []),
  };

  /// The way they are on: what is behind them is grey, the rest is drawn through.
  Set<Polyline> live(List<LatLng> behind, List<LatLng> ahead) => {
    if (behind.length > 1) _line('live_done', behind, const Color(0xFF9AA5B1), z: 7, wide: 4, pattern: const []),
    if (ahead.length > 1) _line('live', ahead, here, z: 8, wide: 5, pattern: const []),
  };

  /// A way chosen in the chat.
  Set<Polyline> chosen(List<LatLng> line, Color color) => line.length < 2 ? const {} : {_line('shown_route', line, color, z: 5)};
}
