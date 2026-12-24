// lib/features/plans/day_map.dart
//
// The way through a day as a small map: its places as numbers in their order, dotted where they walk. The app draws it
// itself, so it stands at once, moves with every change and works without internet; the streets come under it when Google's
// picture of them is there.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_theme.dart' show kAppFontFamily;
import '../../app/theme/tokens.dart';
import '../../core/net/connectivity_service.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../map/map_loading.dart';
import '../map/map_style.dart';
import 'day_plan.dart';

class DayMap extends StatefulWidget {
  const DayMap({
    super.key,
    required this.day,
    this.height = 160,
    this.signs = const [],
    this.fresh = false,
    this.done = (over: 0, begun: 0),
  });

  final PlannedDay day;

  /// How far the day is: what is behind them is pale.
  final ({int over, int begun}) done;
  final double height;

  /// What stands on the map's corners, as (corner, size): no number goes under it.
  final List<(Alignment, Size)> signs;

  /// How far those are from the edge.
  static const inset = 8.0;

  /// The day has just come: its way draws itself.
  final bool fresh;

  @override
  State<DayMap> createState() => _DayMapState();
}

class _DayMapState extends State<DayMap> with SingleTickerProviderStateMixin {
  late final _drawn = AnimationController(vsync: this, value: widget.fresh ? 0 : 1);
  GoogleMapController? _map;
  Timer? _soon;
  StreamSubscription<void>? _online;
  _Frame? _frame;

  /// The one Google's map was made with: its places may have changed before it was there.
  _Frame? _made;
  String? _style;

  /// Google's own name on its map stays readable.
  static const _google = (Alignment.bottomLeft, Size(62, 18));

  /// Google's picture is asked for, and there.
  bool _wanted = false, _streets = false;
  bool _begun = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) {
      if (_wanted) unawaited(_restyle());
      return;
    }
    _begun = true;
    _draw(when: widget.fresh);
    // Who scrolls past does not load a map.
    _soon = Timer(widget.fresh ? const Duration(milliseconds: 1500) : AppMotion.long, _want);
  }

  @override
  void didUpdateWidget(DayMap old) {
    super.didUpdateWidget(old);
    String way(PlannedDay d) => [
      for (final s in d.steps)
        if (s.at != null) s.key,
    ].join('>');
    if (way(old.day) != way(widget.day)) _draw();
  }

  @override
  void dispose() {
    _soon?.cancel();
    unawaited(_online?.cancel());
    _drawn.dispose();
    super.dispose();
  }

  void _draw({bool when = true}) {
    if (!when || MediaQuery.disableAnimationsOf(context)) {
      _drawn.value = 1;
      return;
    }
    _drawn
      ..duration = Duration(milliseconds: math.min(500 + 110 * widget.day.places, 1300))
      ..forward(from: 0);
  }

  Future<void> _want() async {
    if (!mounted) return;
    if (ConnectivityService.instance.current.offline) {
      _online ??= ConnectivityService.instance.restored.listen((_) => _want());
      return;
    }
    unawaited(_online?.cancel());
    _online = null;
    await _restyle();
    if (mounted) setState(() => _wanted = true);
  }

  Future<void> _restyle() async {
    final style = await mapStyle();
    if (mounted && style != _style) setState(() => _style = style);
  }

  /// The picture of the streets is there a moment after the map is; the sketch stands until then.
  void _show() {
    _soon?.cancel();
    if (_streets) setState(() => _streets = false);
    _soon = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _streets = true);
    });
  }

  void _follow(_Frame frame) {
    if (_frame == frame) return;
    final moved = _frame != null && _map != null;
    _frame = frame;
    if (!moved) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _moveTo(frame);
    });
  }

  void _moveTo(_Frame frame) {
    unawaited(_map?.moveCamera(CameraUpdate.newCameraPosition(frame.camera)).catchError((_) {}));
    _show();
  }

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final places = [
      for (final (i, (n, s)) in day.numbered.indexed)
        if (s.at case final at?) (i: i, n: n, step: s, at: at),
    ];
    final from = day.from, done = widget.done;
    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = Size(box.maxWidth, widget.height);
          final points = [?from, for (final p in places) p.at];
          final inside = (Offset.zero & size).deflate(DayMap.inset);
          final frame = _Frame.around(points, size, [
            for (final (corner, sign) in [_google, ...widget.signs]) corner.inscribe(sign, inside),
          ]);
          _follow(frame);
          _made = _wanted && points.isNotEmpty ? _made ?? frame : null;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (_wanted && points.isNotEmpty)
                GoogleMap(
                  initialCameraPosition: frame.camera,
                  liteModeEnabled: true, // a picture of the map, light enough for a list
                  style: _style,
                  mapToolbarEnabled: false,
                  zoomControlsEnabled: false,
                  myLocationButtonEnabled: false,
                  onMapCreated: (map) {
                    _map = map;
                    _made == _frame ? _show() : _moveTo(_frame!);
                  },
                ),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _streets ? 0 : 1,
                  duration: AppMotion.long,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: MapSketch(dark: Theme.of(context).brightness == Brightness.dark),
                      isComplex: true,
                    ),
                  ),
                ),
              ),
              RepaintBoundary(
                child: Semantics(
                  image: true,
                  label: 'The way through the day: ${[for (final p in places) p.step.name].join(', ')}',
                  child: CustomPaint(
                    painter: _WayPainter(
                      drawn: _drawn,
                      spots: _apart([for (final p in points) frame.at(p)], size),
                      signs: [if (from != null) Iconsax.home_2, for (final p in places) p.n ?? cardIcon(p.step.raw['icon'])],
                      onFoot: [for (final p in places.skip(from == null ? 1 : 0)) p.step.onFoot],
                      left: [if (from != null) done.begun > 0, for (final p in places) p.i < done.over],
                      gone: [for (final p in places.skip(from == null ? 1 : 0)) p.i < done.begun],
                      ink: AppColors.primary,
                      onInk: AppColors.onPrimary,
                      paper: AppColors.surface,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Numbers that would lie on each other, moved apart a little; all of them inside.
List<Offset> _apart(List<Offset> spots, Size size) {
  const gap = 23.0, edge = 14.0;
  final out = [...spots];
  for (var round = 0; round < 16; round++) {
    var moved = false;
    for (var i = 0; i < out.length; i++) {
      for (var j = i + 1; j < out.length; j++) {
        var way = out[j] - out[i];
        if (way.distance >= gap) continue;
        if (way.distance < 0.5) way = Offset.fromDirection(j * 2.4);
        final by = way / way.distance * ((gap - way.distance) / 2 + 0.1);
        out[i] -= by;
        out[j] += by;
        moved = true;
      }
    }
    if (!moved) break;
  }
  return [
    for (final o in out)
      Offset(
        o.dx.clamp(edge, math.max(edge, size.width - edge)).toDouble(),
        o.dy.clamp(edge, math.max(edge, size.height - edge)).toDouble(),
      ),
  ];
}

/// Where places lie on a still map of [size]: Google's own projection, at a whole zoom level because a still map rounds to
/// one. So the numbers drawn here stand on the right streets.
@immutable
class _Frame {
  const _Frame(this.zoom, this.middle, this.size);

  /// As close as [points] fit, none of them under one of [signs]: where the middle does not do it, a little beside it.
  factory _Frame.around(List<LatLng> points, Size size, List<Rect> signs) {
    if (points.isEmpty) return _Frame(4, Offset(_x(78.9), _y(20.6)), size);
    final on = [for (final p in points) Offset(_x(p.longitude), _y(p.latitude))];
    final box = on.map((p) => p & Size.zero).reduce((a, b) => a.expandToInclude(b));
    final full = [for (final s in signs) s.inflate(_WayPainter._r + 3)];
    for (var zoom = points.length == 1 ? 15 : 16; zoom > 3; zoom--) {
      final world = _world(zoom);
      final free = size.center(const Offset(-17, -17)) - Offset(box.width, box.height) * world / 2;
      if (free.dx < 0 || free.dy < 0) continue;
      for (final far in const [0.0, 0.35, 0.7, 1.0]) {
        for (final to in const [
          Offset(0, 1),
          Offset(-1, 0),
          Offset(-1, 1),
          Offset(0, -1),
          Offset(-1, -1),
          Offset(1, 0),
          Offset(1, 1),
          Offset(1, -1),
        ]) {
          final frame = _Frame(zoom, box.center - Offset(to.dx * free.dx, to.dy * free.dy) * far / world, size);
          if (!on.any((p) => full.any((s) => s.contains(frame._spot(p))))) return frame;
        }
      }
    }
    return _Frame(3, box.center, size);
  }

  final int zoom;

  /// On the world as a square of one.
  final Offset middle;
  final Size size;

  static double _world(int zoom) => 256.0 * (1 << zoom);
  static double _x(double lng) => (lng + 180) / 360;
  static double _y(double lat) {
    final s = math.sin(lat * math.pi / 180);
    return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
  }

  Offset _spot(Offset p) => (p - middle) * _world(zoom) + size.center(Offset.zero);

  Offset at(LatLng p) => _spot(Offset(_x(p.longitude), _y(p.latitude)));

  CameraPosition get camera {
    final n = math.pi * (1 - 2 * middle.dy);
    final lat = math.atan((math.exp(n) - math.exp(-n)) / 2) * 180 / math.pi;
    return CameraPosition(target: LatLng(lat, middle.dx * 360 - 180), zoom: zoom.toDouble());
  }

  @override
  bool operator ==(Object other) =>
      other is _Frame && other.zoom == zoom && (other.middle - middle).distance < 1e-9 && other.size == size;

  @override
  int get hashCode => Object.hash(zoom, size);
}

/// The way and its numbers, drawn from the first to the last as [drawn] goes from 0 to 1.
class _WayPainter extends CustomPainter {
  _WayPainter({
    required this.drawn,
    required this.spots,
    required this.signs,
    required this.onFoot,
    required this.left,
    required this.gone,
    required this.ink,
    required this.onInk,
    required this.paper,
  }) : super(repaint: drawn);

  final Animation<double> drawn;
  final List<Offset> spots;

  /// What stands on each spot: the number of a place, or the icon of where they stay and of the train they catch.
  final List<Object> signs;

  /// For the way to each spot after the first.
  final List<bool> onFoot;

  /// Which spots are behind them, and which of the ways to a spot after the first.
  final List<bool> left, gone;
  final Color ink, onInk, paper;

  static const _r = 11.0;
  late final _pale = Color.lerp(paper, ink, 0.42)!;

  /// Bent a little, always to the same side: the way there and the way back do not lie on each other.
  late final List<Path> _ways = [
    for (var i = 0; i + 1 < spots.length; i++)
      () {
        final a = spots[i], b = spots[i + 1], way = b - a;
        final bend = Offset(way.dy, -way.dx) * 0.13;
        final to = (a + b) / 2 + (bend.distance > 18 ? bend / bend.distance * 18 : bend);
        return Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(to.dx, to.dy, b.dx, b.dy);
      }(),
  ];
  late final _lines = [for (final w in _ways) w.computeMetrics().firstOrNull];

  @override
  void paint(Canvas canvas, Size size) {
    if (spots.isEmpty) return;
    const pop = 26.0; // how far the line goes on while a number appears
    final total = _lines.fold(0.0, (sum, l) => sum + (l?.length ?? 0));
    final reach = Curves.easeInOutCubic.transform(drawn.value) * (total + pop);
    final under = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = paper.withValues(alpha: 0.85);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final dot = Paint();
    final at = [0.0];
    for (final (i, l) in _lines.indexed) {
      final length = l?.length ?? 0;
      final part = (reach - at.last).clamp(0.0, length);
      at.add(at.last + length);
      if (l == null || part <= 0) continue;
      final piece = l.extractPath(0, part);
      canvas.drawPath(piece, under);
      line.color = dot.color = i < gone.length && gone[i] ? _pale : ink;
      if (i < onFoot.length && onFoot[i]) {
        for (var d = 0.0; d <= part; d += 6) {
          canvas.drawCircle(l.getTangentForOffset(d)!.position, 1.6, dot);
        }
      } else {
        canvas.drawPath(piece, line);
      }
    }
    // The first on top.
    for (var i = spots.length - 1; i >= 0; i--) {
      final v = ((reach - at[i]) / pop).clamp(0.0, 1.0);
      if (v > 0) _spot(canvas, spots[i], signs[i], Curves.easeOutBack.transform(v), left[i] ? _pale : ink);
    }
  }

  void _spot(Canvas canvas, Offset at, Object sign, double scale, Color ink) {
    final icon = sign is IconData ? sign : null;
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..scale(scale)
      ..drawCircle(
        const Offset(0, 1.5),
        _r + 1,
        Paint()
          ..color = const Color(0x40000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      )
      ..drawCircle(Offset.zero, _r + 1, Paint()..color = icon == null ? paper : ink)
      ..drawCircle(Offset.zero, _r - 1, Paint()..color = icon == null ? ink : paper);
    final text = TextPainter(
      text: icon == null
          ? TextSpan(
              text: '$sign',
              style: TextStyle(fontFamily: kAppFontFamily, fontSize: 11.5, height: 1, fontWeight: FontWeight.w800, color: onInk),
            )
          : TextSpan(
              text: String.fromCharCode(icon.codePoint),
              style: TextStyle(fontSize: 12.5, height: 1, fontFamily: icon.fontFamily, package: icon.fontPackage, color: ink),
            ),
      textDirection: TextDirection.ltr,
    )..layout();
    text
      ..paint(canvas, Offset(-text.width / 2, -text.height / 2))
      ..dispose();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WayPainter old) =>
      !listEquals(old.spots, spots) ||
      !listEquals(old.signs, signs) ||
      !listEquals(old.onFoot, onFoot) ||
      !listEquals(old.left, left) ||
      !listEquals(old.gone, gone) ||
      old.ink != ink ||
      old.paper != paper;
}
