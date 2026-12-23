import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'trip_roads.dart';

/// How far along the trip a leg is.
enum LegWhen { done, today, coming }

/// When the leg that ends at [stop] is travelled, from the day the traveller gets there. Without a date: still coming.
LegWhen legWhen(Map<String, dynamic> stop, DateTime now) {
  final start = DateTime.tryParse('${stop['date_range_start'] ?? ''}');
  if (start == null) return LegWhen.coming;
  final day = DateUtils.dateOnly(start), today = DateUtils.dateOnly(now);
  if (day.isBefore(today)) return LegWhen.done;
  return day == today ? LegWhen.today : LegWhen.coming;
}

/// The lines on the map: thin, dashed and rounded, without a border, so the map's own roads stay readable.
///
/// Android draws a line's width in dp but its dashes in raw pixels, so the dashes are multiplied by [dpr].
class MapLines {
  const MapLines(this.dpr);

  final double dpr;

  static const int width = 3;
  static const Color here = Color(0xFF1A73E8);

  List<PatternItem> get _dashes => [PatternItem.dash(9 * dpr), PatternItem.gap(6 * dpr)];
  List<PatternItem> get _dots => [PatternItem.dot, PatternItem.gap(6 * dpr)];

  Polyline _line(String id, List<LatLng> points, Color color, {int z = 2, bool dots = false, bool arc = false}) => Polyline(
    polylineId: PolylineId(id),
    points: points,
    color: color,
    width: width,
    zIndex: z,
    geodesic: arc,
    startCap: Cap.roundCap,
    endCap: Cap.roundCap,
    jointType: JointType.round,
    patterns: dots ? _dots : _dashes,
  );

  /// The trip's legs, stop to stop: along the road where it is known, else an arc (a flight, a road not read yet).
  /// Today's leg is strong, later ones fainter, done ones grey.
  Set<Polyline> trip(
    List<LatLng> stops,
    List<RoadLeg?> legs, {
    required List<LegWhen> when,
    required Color color,
    required Color doneColor,
  }) => {
    for (var k = 0; k + 1 < stops.length; k++)
      _line(
        'leg_$k',
        switch (k < legs.length ? legs[k] : null) {
          final leg? when leg.onRoad => leg.line,
          _ => [stops[k], stops[k + 1]],
        },
        switch (when[k]) {
          LegWhen.done => doneColor.withValues(alpha: 0.7),
          LegWhen.today => color,
          LegWhen.coming => color.withValues(alpha: 0.7),
        },
        z: when[k] == LegWhen.today ? 3 : (when[k] == LegWhen.coming ? 2 : 1),
        arc: !(k < legs.length && (legs[k]?.onRoad ?? false)),
      ),
  };

  /// The way from the traveller to the chosen stop; on foot it is dotted.
  Set<Polyline> way(RoadLeg? leg) =>
      leg == null || !leg.onRoad ? const {} : {_line('way', leg.line, here, z: 6, dots: leg.mode == 'WALK')};

  /// A way chosen in the chat.
  Set<Polyline> chosen(List<LatLng> line, Color color) => line.length < 2 ? const {} : {_line('shown_route', line, color, z: 5)};
}
