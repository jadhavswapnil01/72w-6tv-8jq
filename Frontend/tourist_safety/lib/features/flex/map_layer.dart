// lib/features/flex/map_layer.dart
//
// The map as a layer of a scene: ground, water, green, roads, then the way of the trip with its marks and names. In a film the way
// draws itself and somebody travels along it.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../trips/trip_plan.dart' show TravelMode;
import 'look.dart';
import 'map_piece.dart';
import 'scene.dart';

/// The colours of a map.
@immutable
class MapInk {
  const MapInk({
    required this.ground,
    required this.water,
    required this.green,
    required this.road,
    required this.way,
    required this.mark,
    required this.name,
    required this.halo,
  });

  final Color ground, water, green, road, way, mark, name, halo;

  static const paper = MapInk(
    ground: Color(0xFFF6F0E3),
    water: Color(0xFFBFD8DC),
    green: Color(0xFFDDE5C8),
    road: Color(0xFFDCCFB6),
    way: Color(0xFFC4472B),
    mark: Color(0xFFC4472B),
    name: Color(0xFF33291C),
    halo: Color(0xFFF6F0E3),
  );
  static const night = MapInk(
    ground: Color(0xFF141C2B),
    water: Color(0xFF0B111C),
    green: Color(0xFF182636),
    road: Color(0xFF2B3A52),
    way: Color(0xFFFFC24B),
    mark: Color(0xFFFFC24B),
    name: Color(0xFFF4F1E8),
    halo: Color(0xFF141C2B),
  );
  static const sea = MapInk(
    ground: Color(0xFFF4F7F5),
    water: Color(0xFF6FB3B8),
    green: Color(0xFFCFE3D2),
    road: Color(0xFFD9E0DD),
    way: Color(0xFF14505C),
    mark: Color(0xFFE2673F),
    name: Color(0xFF123A44),
    halo: Color(0xFFF4F7F5),
  );
  static const clay = MapInk(
    ground: Color(0xFFE9A77F),
    water: Color(0xFFF4D9BE),
    green: Color(0xFFDF9468),
    road: Color(0xFFF1C3A2),
    way: Color(0xFF5A1F2B),
    mark: Color(0xFF5A1F2B),
    name: Color(0xFF43161F),
    halo: Color(0xFFF1BD9A),
  );
  static const plain = MapInk(
    ground: Color(0xFFFFFFFF),
    water: Color(0xFFE6EBEE),
    green: Color(0xFFF1F4F0),
    road: Color(0xFFDADFE3),
    way: Color(0xFF15181C),
    mark: Color(0xFF15181C),
    name: Color(0xFF15181C),
    halo: Color(0xFFFFFFFF),
  );
}

class MapLayer extends Layer {
  MapLayer(
    super.box,
    this.piece,
    this.view,
    this.way,
    this.ink, {
    this.names = true,
    this.radius = 0,
    this.draws,
    this.pictures = const {},
    this.size = 1,
    super.angle,
    super.motions,
    super.from,
    super.until,
  });

  final MapPiece piece;
  final MapView view;
  final MapWay way;
  final MapInk ink;
  final bool names;
  final double radius;

  /// From when to when the way draws itself, in seconds. None: it is there.
  final (double, double)? draws;

  /// Photos that come up at a mark, by its number.
  final Map<int, String> pictures;

  /// Of the marks and the line, on a small map.
  final double size;

  ui.Image? _ground;
  late final List<(Path, double)> _legs = [for (final l in way.legs) (l.on(view), _length(l.on(view)))];
  late final double _whole = _legs.fold(0, (a, l) => a + l.$2);
  late final List<({int i, TextPainter words, TextPainter halo, Offset at})> _names = names ? _placed() : const [];

  static double _length(Path p) => p.computeMetrics().fold(0, (a, m) => a + m.length);

  Path _area(List<List<Offset>> rings) {
    final p = Path()..fillType = PathFillType.evenOdd;
    for (final r in rings) {
      if (r.length > 2) p.addPolygon([for (final o in r) view.on(o)], true);
    }
    return p;
  }

  void _drawGround(Canvas c) {
    final all = Offset.zero & view.size, water = fill(ink.water), near = all.inflate(40);
    // The streets are still on their way: rather nothing than a town in the sea.
    if (piece.rough && view.km < 60) return c.drawRect(all, fill(ink.ground));
    c.drawRect(all, fill(piece.seaAround ? ink.water : ink.ground));
    for (final a in piece.land) {
      c.drawPath(_area(a), fill(ink.ground));
    }
    for (final a in piece.green) {
      c.drawPath(_area(a), fill(ink.green));
    }
    void lines(List<(int, List<Offset>)> of, Color color, List<double> widths, {double fade = 0}) {
      // One path for all of a size: crossings stay one colour.
      for (var level = widths.length; level >= 1; level--) {
        final p = Path();
        for (final (l, points) in of) {
          if (l != level) continue;
          final on = [for (final o in points) view.on(o)];
          if (on.any(near.contains)) p.addPolygon(on, false);
        }
        c.drawPath(p, line(Color.lerp(color, ink.ground, fade * (level - 1))!, widths[level - 1]));
      }
    }

    final far = view.km > MapPieces.farKm;
    lines(piece.rivers, ink.water, far ? const [6, 3.5, 2] : const [16, 8, 4]);
    for (final a in piece.water) {
      c.drawPath(_area(a), water);
    }
    lines(piece.rails, ink.road, const [3], fade: 0);
    lines(piece.roads, ink.road, far ? const [4, 3, 2] : const [15, 10, 6.5, 3.5], fade: 0.12);
  }

  /// Names beside their marks, where they cover neither a mark nor each other.
  List<({int i, TextPainter words, TextPainter halo, Offset at})> _placed() {
    final marks = [for (final m in way.marks) view.on(m.at)], out = <({int i, TextPainter words, TextPainter halo, Offset at})>[];
    final taken = [
          for (final (i, m) in marks.indexed)
            if (way.marks[i].shown) Rect.fromCircle(center: m, radius: 30),
        ],
        room = (Offset.zero & view.size).deflate(18);
    for (final (i, m) in way.marks.indexed) {
      if (!m.shown) continue;
      TextPainter laid(TextStyle style) => TextPainter(
        text: TextSpan(text: m.name, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: 300);
      final style = sans(31, ink.name, weight: FontWeight.w700), p = laid(style);
      final size = Size(p.width, p.height), c = marks[i];
      for (final at in [
        Offset(c.dx + 38, c.dy - size.height / 2),
        Offset(c.dx - 38 - size.width, c.dy - size.height / 2),
        Offset(c.dx - size.width / 2, c.dy + 36),
        Offset(c.dx - size.width / 2, c.dy - 36 - size.height),
        Offset(c.dx + 26, c.dy + 22),
        Offset(c.dx - 26 - size.width, c.dy + 22),
        Offset(c.dx + 26, c.dy - 22 - size.height),
      ]) {
        final r = at & size;
        if (r.left < room.left || r.top < room.top || r.right > room.right || r.bottom > room.bottom) continue;
        if (taken.any((t) => t.overlaps(r.inflate(5)))) continue;
        taken.add(r);
        // The ground shines around the letters, so that they read on any line.
        final halo = laid(
          TextStyle(
            fontFamily: style.fontFamily,
            fontFamilyFallback: style.fontFamilyFallback,
            fontSize: style.fontSize,
            fontWeight: style.fontWeight,
            height: style.height,
            foreground: line(ink.halo, 9),
          ),
        );
        out.add((i: i, words: p, halo: halo, at: at));
        break;
      }
    }
    return out;
  }

  @override
  void draw(Canvas c, Size size, double t, SceneAssets a) {
    final k = this.size;
    if (radius > 0) c.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    if (_ground == null) {
      final rec = ui.PictureRecorder();
      _drawGround(Canvas(rec, Offset.zero & view.size));
      final p = rec.endRecording();
      _ground = p.toImageSync(view.size.width.ceil(), view.size.height.ceil());
      p.dispose();
    }
    c.drawImage(_ground!, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
    final part = draws == null ? 1.0 : Curves.easeInOut.transform(((t - draws!.$1) / (draws!.$2 - draws!.$1)).clamp(0.0, 1.0));
    var left = part * _whole;
    final passed = <int>{if (way.marks.isNotEmpty && (draws == null || t >= draws!.$1 - 0.5)) 0};
    Offset? head;
    String? riding;
    for (final (i, (path, length)) in _legs.indexed) {
      if (left <= 0 && draws != null) break;
      final shown = math.min(left, length), all = shown >= length - 0.5;
      final by = way.legs[i].by, thin = by == 'walk';
      for (final m in path.computeMetrics()) {
        final piece = all ? path : m.extractPath(0, shown);
        c.drawPath(piece, line(ink.halo.withValues(alpha: 0.85), 19 * k));
        if (by == 'flight' || thin) {
          for (var d = 0.0; d < shown; d += 34) {
            c.drawPath(m.extractPath(d, math.min(d + 18, shown)), line(ink.way, 9 * k));
          }
        } else {
          c.drawPath(piece, line(ink.way, 10 * k));
        }
        if (!all) {
          head = m.getTangentForOffset(shown)?.position;
          riding = by;
        }
      }
      if (all) passed.add(i + 1);
      left -= length;
    }
    if (part >= 1) passed.addAll([for (var i = 0; i < way.marks.length; i++) i]);
    var n = 0;
    for (final (i, m) in way.marks.indexed) {
      if (!m.shown) continue;
      n++;
      if (!passed.contains(i)) continue;
      final at = view.on(m.at);
      c.drawCircle(at, 25 * k, fill(ink.halo));
      c.drawCircle(at, 20 * k, fill(ink.mark));
      words(
        c,
        '${m.number ?? n}',
        sans(24 * k, ink.halo, weight: FontWeight.w800, height: 1),
        Rect.fromCircle(center: at, radius: 15 * k),
        stand: Alignment.center,
      );
    }
    for (final (:i, words: p, :halo, :at) in _names) {
      if (!passed.contains(i)) continue;
      halo.paint(c, at);
      p.paint(c, at);
    }
    if (head != null) {
      c.drawCircle(head, 44, fill(ink.halo));
      c.drawCircle(head, 38, fill(ink.way));
      final icon = (TravelMode.values.where((m) => m.name == riding).firstOrNull ?? TravelMode.cab).icon;
      final p = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: 46, color: ink.halo),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(c, head - Offset(p.width / 2, p.height / 2));
    }
  }
}
