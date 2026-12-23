// A stand-in map: draws pins, lines and the camera the way the real one would place them, and a stand-in server.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeMaps extends GoogleMapsFlutterPlatform {
  final camera = ValueNotifier(const CameraPosition(target: LatLng(9.96, 76.24), zoom: 14));
  final padding = ValueNotifier(EdgeInsets.zero);
  final markers = ValueNotifier(<Marker>{});
  final lines = ValueNotifier(<Polyline>{});
  final events = StreamController<MapEvent<Object?>>.broadcast();
  int id = 0;
  Size size = const Size(360, 780);

  Offset at(LatLng p) {
    final c = camera.value, z = 256 * math.pow(2, c.zoom), pad = padding.value;
    double x(double lng) => (lng + 180) / 360;
    double y(double lat) {
      final s = math.sin(lat * math.pi / 180);
      return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
    }

    final mid = Offset(size.width / 2, (pad.top + size.height - pad.bottom) / 2);
    return mid + Offset((x(p.longitude) - x(c.target.longitude)) * z, (y(p.latitude) - y(c.target.latitude)) * z);
  }

  void _move(CameraUpdate u) {
    final j = u.toJson() as List;
    LatLng ll(Object? o) => LatLng(((o as List)[0] as num).toDouble(), (o[1] as num).toDouble());
    switch (j[0]) {
      case 'newCameraPosition':
        camera.value = CameraPosition.fromMap(j[1])!;
      case 'newLatLngZoom':
        camera.value = CameraPosition(target: ll(j[1]), zoom: (j[2] as num).toDouble());
    }
    events.add(CameraMoveEvent(id, camera.value));
    events.add(CameraIdleEvent(id));
  }

  void hold(LatLng p) => events.add(MapLongPressEvent(id, p));
  void tapMap() => events.add(MapTapEvent(id, camera.value.target));
  void tapName(String place) => events.add(PointOfInterestTapEvent(id, PointOfInterestId(place)));
  void tapPin(String marker) => events.add(MarkerTapEvent(id, MarkerId(marker)));

  @override
  Future<void> init(int mapId) async => id = mapId;
  @override
  Future<void> updateMapConfiguration(MapConfiguration c, {required int mapId}) async {
    if (c.padding != null) padding.value = c.padding!;
  }

  @override
  Future<void> updateMarkers(MarkerUpdates u, {required int mapId}) async {
    final by = {for (final m in markers.value) m.markerId: m};
    for (final i in u.markerIdsToRemove) by.remove(i);
    for (final m in [...u.markersToAdd, ...u.markersToChange]) by[m.markerId] = m;
    markers.value = by.values.toSet();
  }

  @override
  Future<void> updatePolylines(PolylineUpdates u, {required int mapId}) async {
    final by = {for (final m in lines.value) m.polylineId: m};
    for (final i in u.polylineIdsToRemove) by.remove(i);
    for (final m in [...u.polylinesToAdd, ...u.polylinesToChange]) by[m.polylineId] = m;
    lines.value = by.values.toSet();
  }

  @override
  Future<void> updatePolygons(PolygonUpdates u, {required int mapId}) async {}
  @override
  Future<void> updateCircles(CircleUpdates u, {required int mapId}) async {}
  @override
  Future<void> updateHeatmaps(HeatmapUpdates u, {required int mapId}) async {}
  @override
  Future<void> updateTileOverlays({required Set<TileOverlay> newTileOverlays, required int mapId}) async {}
  @override
  Future<void> updateClusterManagers(ClusterManagerUpdates u, {required int mapId}) async {}
  @override
  Future<void> updateGroundOverlays(GroundOverlayUpdates u, {required int mapId}) async {}
  @override
  Future<void> animateCamera(CameraUpdate u, {required int mapId}) async => _move(u);
  @override
  Future<void> animateCameraWithConfiguration(
    CameraUpdate u,
    CameraUpdateAnimationConfiguration c, {
    required int mapId,
  }) async => _move(u);
  @override
  Future<void> moveCamera(CameraUpdate u, {required int mapId}) async => _move(u);
  @override
  Future<LatLngBounds> getVisibleRegion({required int mapId}) async {
    final c = camera.value;
    final d = 180 / math.pow(2, c.zoom);
    return LatLngBounds(
      southwest: LatLng(c.target.latitude - d, c.target.longitude - d),
      northeast: LatLng(c.target.latitude + d, c.target.longitude + d),
    );
  }

  Stream<T> _on<T>() => events.stream.where((e) => e is T).cast<T>();
  @override
  Stream<CameraMoveStartedEvent> onCameraMoveStarted({required int mapId}) => _on();
  @override
  Stream<CameraMoveEvent> onCameraMove({required int mapId}) => _on();
  @override
  Stream<CameraIdleEvent> onCameraIdle({required int mapId}) => _on();
  @override
  Stream<MarkerTapEvent> onMarkerTap({required int mapId}) => _on();
  @override
  Stream<InfoWindowTapEvent> onInfoWindowTap({required int mapId}) => _on();
  @override
  Stream<MarkerDragStartEvent> onMarkerDragStart({required int mapId}) => _on();
  @override
  Stream<MarkerDragEvent> onMarkerDrag({required int mapId}) => _on();
  @override
  Stream<MarkerDragEndEvent> onMarkerDragEnd({required int mapId}) => _on();
  @override
  Stream<PolylineTapEvent> onPolylineTap({required int mapId}) => _on();
  @override
  Stream<PolygonTapEvent> onPolygonTap({required int mapId}) => _on();
  @override
  Stream<CircleTapEvent> onCircleTap({required int mapId}) => _on();
  @override
  Stream<PointOfInterestTapEvent> onPointOfInterestTap({required int mapId}) => _on();
  @override
  Stream<MapTapEvent> onTap({required int mapId}) => _on();
  @override
  Stream<MapLongPressEvent> onLongPress({required int mapId}) => _on();
  @override
  Stream<ClusterTapEvent> onClusterTap({required int mapId}) => _on();
  @override
  Stream<GroundOverlayTapEvent> onGroundOverlayTap({required int mapId}) => _on();
  @override
  void dispose({required int mapId}) {}
  @override
  Future<String?> getStyleError({required int mapId}) async => null;

  @override
  Widget buildViewWithConfiguration(
    int creationId,
    void Function(int) onPlatformViewCreated, {
    required MapWidgetConfiguration widgetConfiguration,
    MapConfiguration mapConfiguration = const MapConfiguration(),
    MapObjects mapObjects = const MapObjects(),
  }) => _View(this, () {
    camera.value = widgetConfiguration.initialCameraPosition;
    padding.value = mapConfiguration.padding ?? EdgeInsets.zero;
    markers.value = mapObjects.markers;
    lines.value = mapObjects.polylines;
    onPlatformViewCreated(creationId);
  });
}

class _View extends StatefulWidget {
  const _View(this.maps, this.ready);
  final FakeMaps maps;
  final VoidCallback ready;
  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  @override
  void initState() {
    super.initState();
    scheduleMicrotask(widget.ready);
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _Painter(widget.maps), size: Size.infinite);
}

class _Painter extends CustomPainter {
  _Painter(this.m) : super(repaint: Listenable.merge([m.camera, m.padding, m.markers, m.lines]));
  final FakeMaps m;
  @override
  void paint(Canvas canvas, Size size) {
    m.size = size;
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFE3E8DF));
    for (final l in m.lines.value) {
      final p = Paint()
        ..color = l.color
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke;
      for (var i = 0; i + 1 < l.points.length; i++) canvas.drawLine(m.at(l.points[i]), m.at(l.points[i + 1]), p);
    }
    for (final k in m.markers.value.toList()..sort((a, b) => a.zIndex.compareTo(b.zIndex))) {
      final o = m.at(k.position), name = k.markerId.value;
      final c = name.startsWith('dest')
          ? const Color(0xFF0F766E)
          : name == 'spot'
          ? const Color(0xFFD93A3A)
          : const Color(0xFF6B57C8);
      canvas.drawCircle(o, name == 'spot' ? 13 : 10, Paint()..color = c.withValues(alpha: k.alpha));
      final t = TextPainter(
        text: TextSpan(
          text: name.startsWith('dest')
              ? '${int.parse(name.substring(5)) + 1}'
              : name == 'spot'
              ? '+'
              : '',
          style: const TextStyle(fontSize: 12, color: Color(0xFFFFFFFF)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(canvas, o - Offset(t.width / 2, t.height / 2));
    }
  }

  @override
  bool shouldRepaint(_Painter o) => true;
}

/// The server: a plan with a revision, its stops, roads, near places, and Google's place search.
class FakeServer {
  FakeServer(this.plan);
  Map<String, Object?> plan;
  int rev = 1;
  final asked = <String>[];

  List<Map<String, Object?>> get stops => [
    for (final it in (plan['items'] as List).cast<Map>())
      if (((it['kind'] == 'travel' ? it['to'] : it['place']) as Map?)?['lat'] != null)
        () {
          final s = (it['kind'] == 'travel' ? it['to'] : it['place']) as Map;
          final travel = it['kind'] == 'travel';
          return <String, Object?>{
            'id': it['id'],
            'name': s['name'],
            'latitude': s['lat'],
            'longitude': s['lng'],
            'city': s['city'],
            'date_range_start': travel ? it['end'] ?? it['start'] : it['start'],
            'date_range_end': it['end'] ?? it['start'],
            'place_id': s['gplace'],
            'kind': travel ? 'arrive' : it['kind'],
            'plan_item': it['id'],
            'safety_score': 84,
          };
        }(),
  ];

  Map<String, Object?> get view => {
    'plan': {...plan, 'rev': rev},
    'summary': const {},
    'suggestions': const [],
  };

  Future<http.Response> call(http.Request r) async {
    final path = r.url.path;
    asked.add('${r.method} $path');
    http.Response ok(Object? j) =>
        http.Response(jsonEncode(j), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    if (r.url.host == 'places.googleapis.com') {
      if (path.endsWith(':searchNearby'))
        return ok({
          'places': [
            {
              'id': 'g_held',
              'displayName': {'text': 'Seaside Lighthouse'},
              'formattedAddress': 'Beach Road, Fort Kochi',
              'location': {'latitude': 9.9702, 'longitude': 76.2301},
            },
          ],
        });
      return ok({
        'id': 'g_x',
        'displayName': {'text': 'Paradesi Synagogue'},
        'formattedAddress': 'Jew Town, Mattancherry, Kochi',
        'location': {'latitude': 9.9573, 'longitude': 76.2594},
      });
    }
    if (path == '/v2/trip' && r.method == 'GET') return ok(view);
    if (path == '/v2/trip' && r.method == 'PUT') {
      final j = jsonDecode(r.body) as Map;
      if (j['rev'] != rev) return http.Response(jsonEncode({'detail': 'The trip was changed on another device'}), 409);
      plan = (j['plan'] as Map).cast<String, Object?>();
      rev++;
      return ok(view);
    }
    if (path.endsWith('/itinerary/destinations')) return ok({'success': true, 'destinations': stops});
    if (path == '/v2/trip/roads') {
      final legs = ((jsonDecode(r.body) as Map)['legs'] as List).cast<Map>();
      return ok({
        'legs': [
          for (final l in legs)
            {
              'line': [l['from'], l['to']],
              'metres': 2600,
              'seconds': l['mode'] == 'WALK' ? 1900 : 540,
              'mode': l['mode'] ?? 'DRIVE',
              ...l,
            },
        ],
      });
    }
    if (path == '/v2/near')
      return ok({
        'credit': 'Google Maps',
        'places': [
          for (var i = 0; i < 9; i++)
            {
              'name': ['City Medicals', 'Station Road Pharmacy', 'Night Medicals'][i % 3] + (i > 2 ? ' $i' : ''),
              'lat': 9.9658 + 0.002 * math.sin(i * 1.7) * (i + 1) / 2,
              'lng': 76.2421 + 0.002 * math.cos(i * 1.7) * (i + 1) / 2,
              'distance_m': 180 + 140 * i,
              'walk_min': 3 + 2 * i,
              'open_now': i != 3,
              'closes': '2030-12-23T22:30:00',
              'rating': 4.4 - i / 10,
              'ratings': 120,
              'phone': i.isEven ? '+91 484 000 000$i' : null,
              'gid': 'n$i',
            },
        ],
      });
    return ok({'success': false});
  }

  http.Client client() => MockClient(call);
}
