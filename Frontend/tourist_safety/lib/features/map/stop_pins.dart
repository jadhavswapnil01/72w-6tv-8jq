// lib/features/map/stop_pins.dart
//
// The numbered pins of a trip, on the large map and on the small one in the chat: how large they stand, how they make room for
// each other, and how they are drawn. The size follows from how close together the places are on the screen. Heads that would
// cover each other lean apart while their tips stay on the places; where that is not enough they stand off, with a line to the
// place; and only what does not fit around a spot even so shares a pin that says how many it stands for.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_theme.dart' show kAppFontFamily;

/// Measured on the pictures, as parts of their side: the middle of the head above the tip, and how far the head and the white
/// disc in it reach.
const _neck = 0.631, _head = 0.369, _disc = 0.322;

/// The middle of the head as seen from the place, for a pin that leans to the right by [lean] and whose tip stands [stem] off.
Offset _headAt(double side, double lean, [double stem = 0]) => Offset(math.sin(lean), -math.cos(lean)) * (_neck * side + stem);

/// Where places lie on a map that is zoomed to [zoom] and turned by [bearing] degrees, in dp from the first one.
List<Offset> screenSpots(List<LatLng> places, {required double zoom, double bearing = 0}) {
  if (places.isEmpty) return const [];
  Offset world(LatLng p) {
    final s = math.sin(p.latitude.clamp(-85.0, 85.0) * math.pi / 180);
    return Offset((p.longitude + 180) / 360, 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi));
  }

  final from = world(places.first), scale = 256 * math.pow(2, zoom).toDouble(), turn = -bearing * math.pi / 180;
  return [
    for (final p in places)
      if ((world(p) - from) * scale case final o)
        Offset(o.dx * math.cos(turn) - o.dy * math.sin(turn), o.dx * math.sin(turn) + o.dy * math.cos(turn)),
  ];
}

/// One pin: the places it stands for (it points at the first, whose number it shows) and how far it leans to the right.
@immutable
class StopPin {
  const StopPin(this.of, this.lean, [this.stem = 0]);

  final List<int> of;
  final double lean;

  /// How far its tip stands off the place, where there is no room for its head any closer. A line leads there.
  final double stem;

  int get more => of.length - 1;

  @override
  bool operator ==(Object other) => other is StopPin && other.lean == lean && other.stem == stem && listEquals(other.of, of);

  @override
  int get hashCode => Object.hash(lean, stem, Object.hashAll(of));
}

/// How the pins of some places stand, so that every number can be read.
@immutable
class PinLayout {
  const PinLayout(this.side, this.pins);

  /// [tips] are the places on the screen. [behind] are over: they never stand for others that are still to come.
  factory PinLayout.of(List<Offset> tips, {double min = 28, double max = 44, List<bool>? behind}) {
    if (tips.isEmpty) return PinLayout(max, const []);
    final (groups, small) = _groups(tips, min, behind);
    final at = [for (final g in groups) tips[g.first]];
    PinLayout with_(double side, List<_Stand> stand) =>
        PinLayout(side, [for (final (i, g) in groups.indexed) StopPin(g, stand[i].lean, stand[i].stem)]);

    // As large as possible, as long as a smaller size would not let them stand more freely.
    if (small.any((s) => s.stem > 0)) return with_(min, small);
    int strain(List<_Stand> stand) => stand.where((s) => s.lean.abs() > _easy).length;
    for (var side = max; side > min; side -= _step) {
      if (_crowded(at, side)) continue;
      final stand = _leaning(at, side);
      if (strain(stand) <= strain(small) && _covered(at, stand, side) == null) return with_(side, stand);
    }
    return with_(min, small);
  }

  /// The width and height of the pictures, in dp.
  final double side;
  final List<StopPin> pins;

  /// The order to draw them in: those that stand off their place first, then from the top of the map to its bottom.
  List<StopPin> inOrder(double Function(int place) down) => [...pins]
    ..sort((a, b) => a.stem != b.stem ? b.stem.compareTo(a.stem) : down(a.of.first).compareTo(down(b.of.first)));

  static const _step = 4.0;

  /// Few different leanings and lengths, so that few pictures have to be drawn.
  static const _notch = math.pi / 30, _length = 4.0;

  /// Further than that a pin lies more than it stands; one that stands off its place may point there from the side.
  static const _furthest = 1.22, _easy = 0.73, _aside = 1.7;

  /// The longest line to a place, in dp.
  static const _longest = 44.0;

  /// Between the middles of two heads, in sides: side by side with a little air; and what still leaves every number free.
  static const _apart = 0.78, _least = 0.62;

  /// So close, in dp, is one spot; and so many fit around one.
  static const _spot = 5.0, _around = 7;

  static _Stand _rounded(double lean, double stem) =>
      (lean: (lean / _notch).roundToDouble() * _notch, stem: stem < 1 ? 0 : (stem / _length).ceilToDouble() * _length);

  /// Leans heads that are too close away from each other, no further than they need.
  static List<_Stand> _leaning(List<Offset> at, double side) {
    final lean = List.filled(at.length, 0.0), want = _apart * side, reach = _neck * side;
    final near = [
      for (var i = 0; i < at.length; i++)
        for (var j = i + 1; j < at.length; j++)
          if ((at[j] - at[i]).distance < want + 2 * reach) (i, j),
    ];
    for (var round = 0; round < 60; round++) {
      var moved = false;
      for (final (i, j) in near) {
        final way = at[j] + _headAt(side, lean[j]) - at[i] - _headAt(side, lean[i]);
        final gap = want - way.distance;
        if (gap <= 0.5) continue;
        // Leaning moves a head sideways: the one on the left goes left. On one spot they stand in their order.
        final ordered = way.dx.abs() < 0.5 || (at[j] - at[i]).distance < _spot;
        final by = (ordered ? 1 : way.dx.sign) * gap / reach * 0.3;
        lean[i] = (lean[i] - by).clamp(-_furthest, _furthest);
        lean[j] = (lean[j] + by).clamp(-_furthest, _furthest);
        moved = true;
      }
      if (!moved) break;
    }
    return [for (final l in lean) _rounded(l, 0)];
  }

  /// Where leaning is not enough: the heads push each other off, each no further from its place than it needs to be.
  static List<_Stand> _standingOff(List<Offset> at, double side) {
    final reach = _neck * side, want = _apart * side + 1;
    final heads = <Offset>[];
    for (var i = 0; i < at.length; i++) {
      // Those on one spot open like a fan, in their order.
      final mates = [
        for (var j = 0; j < at.length; j++)
          if ((at[j] - at[i]).distance < _spot) j,
      ];
      final n = mates.length, open = math.min(_aside, 0.6 * (n - 1));
      final room = n < 2 ? reach : math.max(reach, want / 2 / math.sin(open / (n - 1)));
      heads.add(at[i] + _headAt(side, n == 1 ? 0 : (2 * mates.indexOf(i) / (n - 1) - 1) * open, room - reach));
    }
    const rounds = 140;
    for (var round = 0; round < rounds; round++) {
      final pull = round < rounds - 40 ? 0.06 : 0.0;
      for (var i = 0; i < at.length; i++) {
        final from = heads[i] - at[i];
        final far = (from.distance - (from.distance - reach) * pull).clamp(reach, reach + _longest);
        final lean = (math.atan2(from.dx, -from.dy) * (1 - pull / 2)).clamp(-_aside, _aside);
        heads[i] = at[i] + Offset(math.sin(lean), -math.cos(lean)) * far;
      }
      for (var i = 0; i < at.length; i++) {
        for (var j = i + 1; j < at.length; j++) {
          final way = heads[j] - heads[i], far = way.distance;
          if (far >= want) continue;
          final push = (far < 0.01 ? const Offset(1, 0) : way / far) * ((want - far) / 2);
          heads[i] -= push;
          heads[j] += push;
        }
      }
    }
    return [
      for (final (i, h) in heads.indexed)
        if (h - at[i] case final from)
          _rounded(
            math.atan2(from.dx, -from.dy).clamp(-_aside, _aside),
            (from.distance - reach).clamp(0, _longest),
          ),
    ];
  }

  /// The two whose places are closest among those that still cover each other; null when all can be read.
  static (int, int)? _covered(List<Offset> at, List<_Stand> stand, double side) {
    (int, int)? worst;
    var close = double.infinity;
    final heads = [for (final (i, s) in stand.indexed) at[i] + _headAt(side, s.lean, s.stem)];
    for (var i = 0; i < at.length; i++) {
      for (var j = i + 1; j < at.length; j++) {
        final tips = (at[j] - at[i]).distance;
        if (tips >= close || (heads[j] - heads[i]).distance >= _least * side) continue;
        worst = (i, j);
        close = tips;
      }
    }
    return worst;
  }

  /// So many around one place that the map between them could not be seen.
  static bool _crowded(List<Offset> at, double side) {
    const around = 70.0;
    final most = 0.36 * math.pi * around * around / (0.5 * side * side);
    return at.any((a) => at.where((b) => (a - b).distance < around).length > most);
  }

  /// Which places get a pin of their own, and how these stand at the smallest size. What cannot be shown side by side even then
  /// shares one: more on a spot than fit around it, then the closest.
  static (List<List<int>>, List<_Stand>) _groups(List<Offset> tips, double side, List<bool>? behind) {
    bool over(int i) => behind != null && behind[i];
    int order(int a, int b) => over(a) == over(b) ? a.compareTo(b) : (over(a) ? 1 : -1);
    final spots = <List<int>>[];
    for (final (i, t) in tips.indexed) {
      final on = spots.where((g) => (tips[g.first] - t).distance < _spot).firstOrNull;
      on == null ? spots.add([i]) : on.add(i);
    }
    var groups = [
      for (final s in spots)
        if (s.length > _around) (s..sort(order)) else for (final i in s) [i],
    ];
    while (true) {
      groups.sort((a, b) => a.first.compareTo(b.first)); // the order they are laid out in
      final at = [for (final g in groups) tips[g.first]];
      final leaning = _leaning(at, side);
      if (_covered(at, leaning, side) == null) return (groups, leaning);
      final off = _standingOff(at, side);
      final pair = _covered(at, off, side);
      if (pair == null) return (groups, off);
      final (a, b) = pair;
      // Whatever stands on the same spot as one of the two goes with them: all of a spot can be seen, or one pin for it.
      bool goes(int i) => i == a || i == b || (at[i] - at[a]).distance < _spot || (at[i] - at[b]).distance < _spot;
      groups = [
        for (final (i, g) in groups.indexed)
          if (!goes(i)) g,
        [for (final (i, g) in groups.indexed) if (goes(i)) ...g]..sort(order),
      ];
    }
  }

  @override
  bool operator ==(Object other) => other is PinLayout && other.side == side && listEquals(other.pins, pins);

  @override
  int get hashCode => Object.hash(side, Object.hashAll(pins));
}

typedef _Stand = ({double lean, double stem});

/// The pictures of the numbers, each decoded once.
abstract final class PinArt {
  /// So many numbers have one; the next ones are drawn in the same shape.
  static const count = 25;

  static const _widest = 52.0;
  static final _there = <int, ui.Image>{};
  static final _coming = <int, Future<void>>{};

  /// The picture for [sign] when it is one of the numbers and has been read.
  static ui.Image? of(Object sign) => sign is int ? _there[sign] : null;

  static bool has(Iterable<int> numbers) => numbers.every((n) => n > count || _there.containsKey(n));

  static Future<void> load(Iterable<int> numbers, double dpr) => Future.wait([
    for (final n in numbers.toSet())
      if (n >= 1 && n <= count && !_there.containsKey(n)) _coming[n] ??= _read(n, dpr),
  ]);

  static Future<void> _read(int n, double dpr) async {
    try {
      final data = await rootBundle.load('assets/icons/itinerary/$n.png');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(), targetWidth: (_widest * dpr).round());
      _there[n] = (await codec.getNextFrame()).image;
      codec.dispose();
    } catch (e) {
      debugPrint('[pins] $n not read: $e'); // drawn instead
    } finally {
      unawaited(_coming.remove(n));
    }
  }
}

/// What a pin covers around its place, with its shadow and its "+2".
Rect pinBounds(double side, {double lean = 0, double stem = 0, int more = 0}) {
  final head = _headAt(side, lean, stem);
  var all = Rect.fromCircle(center: head, radius: _head * side + 3).expandToInclude(Rect.fromCircle(center: Offset.zero, radius: 4));
  if (more > 0) all = all.expandToInclude(_badge(side, head, more).inflate(1.5));
  return all;
}

/// Its head alone: what has to stay readable.
Rect pinHead(Offset place, double side, {double lean = 0, double stem = 0}) =>
    Rect.fromCircle(center: place + _headAt(side, lean, stem), radius: _head * side);

Rect _badge(double side, Offset head, int more) => Rect.fromCenter(
  center: head + Offset(0.33, -0.27) * side,
  width: more > 9 ? 23 : 17,
  height: 14,
);

/// The outline of the pictures, standing on its tip at the origin.
Path _drop(double side) {
  final r = _head * side, c = Offset(0, -_neck * side);
  // Where the straight sides touch the round head.
  final turn = math.asin(_head / _neck);
  final foot = Offset(math.cos(turn), math.sin(turn)) * r;
  return Path()
    ..lineTo(-foot.dx, c.dy + foot.dy)
    ..arcToPoint(Offset(foot.dx, c.dy + foot.dy), radius: Radius.circular(r), largeArc: true)
    ..close();
}

const _red = Color(0xFFFF2600), _orange = Color(0xFFFF8000), _ink = Color(0xFFFF4600), _white = Color(0xFFFFF5F3);

/// The pin for a [place]: the picture of its number, or [sign] (a higher number, an icon) in the same shape. The number stands
/// upright however far the pin leans; [stem] off the place it has a line to it. Grey when it is [over]. [color] is for signs
/// that are not a place of the day.
void paintPin(
  Canvas canvas,
  Offset place, {
  required double side,
  required Object sign,
  double lean = 0,
  double stem = 0,
  int more = 0,
  bool over = false,
  Color? color,
}) {
  final art = PinArt.of(sign), head = _headAt(side, lean, stem), shape = _drop(side);
  canvas
    ..save()
    ..translate(place.dx, place.dy);
  if (over) canvas.saveLayer(pinBounds(side, lean: lean, stem: stem, more: more), Paint()..colorFilter = _grey);
  if (stem > 0) {
    final end = _headAt(0, lean, stem + 2), line = Paint()..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(Offset.zero, end, line..color = Colors.white..strokeWidth = 4)
      ..drawCircle(Offset.zero, 3.6, Paint()..color = Colors.white)
      ..drawLine(Offset.zero, end, line..color = color ?? _ink..strokeWidth = 1.8)
      ..drawCircle(Offset.zero, 2.4, Paint()..color = color ?? _ink);
  }
  canvas
    ..save()
    ..rotate(lean)
    ..translate(0, -stem)
    ..drawPath(
      shape.shift(const Offset(0, 1)),
      Paint()
        ..color = const Color(0x59000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8),
    )
    // A thin light edge keeps two that touch apart.
    ..drawPath(
      shape,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2,
    );
  final whole = Rect.fromLTWH(-side / 2, -side, side, side);
  final smooth = Paint()..filterQuality = FilterQuality.medium;
  void picture(ui.Image image, Rect to) =>
      canvas.drawImageRect(image, Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()), to, smooth);
  if (art != null) {
    picture(art, whole);
  } else {
    final fill = Paint();
    color == null
        ? (fill.shader = ui.Gradient.linear(Offset(-_head * side, 0), Offset(_head * side * 0.8, 0), const [_red, _orange]))
        : (fill.color = color);
    canvas.drawPath(shape, fill);
  }
  canvas.restore();
  if (art != null) {
    if (lean != 0) {
      canvas
        ..save()
        ..clipPath(Path()..addOval(Rect.fromCircle(center: head, radius: _disc * side)));
      picture(art, whole.shift(head + Offset(0, _neck * side)));
      canvas.restore();
    }
  } else {
    canvas.drawCircle(head, _disc * side, Paint()..color = _white);
    _write(
      canvas,
      head,
      sign is IconData
          ? TextSpan(
              text: String.fromCharCode(sign.codePoint),
              style: TextStyle(fontSize: 0.38 * side, height: 1, fontFamily: sign.fontFamily, package: sign.fontPackage, color: color ?? _ink),
            )
          : TextSpan(
              text: '$sign',
              style: TextStyle(
                fontFamily: kAppFontFamily,
                fontSize: ('$sign'.length > 2 ? 0.28 : 0.36) * side,
                height: 1,
                fontWeight: FontWeight.w800,
                color: color ?? _ink,
              ),
            ),
    );
  }
  if (more > 0) {
    final at = _badge(side, head, more), round = RRect.fromRectAndRadius(at, const Radius.circular(7));
    canvas
      ..drawRRect(round.inflate(1.5), Paint()..color = Colors.white)
      ..drawRRect(round, Paint()..color = const Color(0xFF1F2937));
    _write(
      canvas,
      at.center,
      TextSpan(
        text: '+$more',
        style: const TextStyle(fontFamily: kAppFontFamily, fontSize: 9.5, height: 1, fontWeight: FontWeight.w800, color: Colors.white),
      ),
    );
  }
  if (over) canvas.restore();
  canvas.restore();
}

/// Without its colour and a little lighter.
const _grey = ColorFilter.matrix([
  0.17, 0.57, 0.06, 0, 51, //
  0.17, 0.57, 0.06, 0, 51,
  0.17, 0.57, 0.06, 0, 51,
  0, 0, 0, 1, 0,
]);

void _write(Canvas canvas, Offset middle, TextSpan what) {
  final text = TextPainter(text: what, textDirection: TextDirection.ltr)..layout();
  text
    ..paint(canvas, middle - Offset(text.width / 2, text.height / 2))
    ..dispose();
}

/// The pin of [sign] as a widget, for a list or a card that speaks of its place: the same picture as on the map.
class StopPinIcon extends StatefulWidget {
  const StopPinIcon(this.sign, {super.key, this.side = 40}) : head = false;

  /// Only its round head, [size] wide.
  const StopPinIcon.head(this.sign, {super.key, double size = 20}) : side = size / 2 / _head, head = true;

  final int sign;
  final double side;
  final bool head;

  @override
  State<StopPinIcon> createState() => _StopPinIconState();
}

class _StopPinIconState extends State<StopPinIcon> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(StopPinIcon old) {
    super.didUpdateWidget(old);
    if (old.sign != widget.sign) unawaited(_load());
  }

  Future<void> _load() async {
    if (PinArt.has([widget.sign])) return;
    await PinArt.load([widget.sign], MediaQuery.devicePixelRatioOf(context));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final w = widget, wide = 2 * _head * w.side;
    return CustomPaint(
      size: w.head ? Size.square(wide) : Size(wide + 4, w.side + 4),
      painter: _PinPainter(w.sign, w.side, w.head, PinArt.of(w.sign) != null),
    );
  }
}

class _PinPainter extends CustomPainter {
  const _PinPainter(this.sign, this.side, this.head, this.read);

  final int sign;
  final double side;
  final bool head, read;

  @override
  void paint(Canvas canvas, Size size) {
    if (!head) return paintPin(canvas, Offset(size.width / 2, size.height - 2), side: side, sign: sign);
    canvas.clipPath(Path()..addOval(Offset.zero & size));
    paintPin(canvas, size.center(Offset(0, _neck * side)), side: side, sign: sign);
  }

  @override
  bool shouldRepaint(_PinPainter old) => old.sign != sign || old.side != side || old.head != head || old.read != read;
}
