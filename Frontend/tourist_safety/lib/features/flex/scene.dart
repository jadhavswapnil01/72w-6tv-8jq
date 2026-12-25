// lib/features/flex/scene.dart
//
// A picture or a short film as data: layers on a sheet, each with its place and with what it does over time. The same scene is the
// preview on the screen, the picture that is shared and every frame of the video, so what they see is what they get.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// The shapes that are made. Instagram lays its own signs over the top and the bottom of a story: [free] stays clear of them.
enum SceneShape {
  story(1080, 1920, 'Story', EdgeInsets.fromLTRB(64, 250, 64, 250)),
  post(1080, 1350, 'Post', EdgeInsets.all(64)),

  /// A page of a trip book, in the measure of A4.
  page(1080, 1528, 'Book', EdgeInsets.all(72));

  const SceneShape(this.width, this.height, this.label, this.margin);

  final double width, height;
  final String label;
  final EdgeInsets margin;

  Size get size => Size(width, height);
  Rect get whole => Offset.zero & size;
  Rect get free => margin.deflateRect(whole);
}

/// What a scene is drawn with: the pictures by the name a layer calls them.
class SceneAssets {
  const SceneAssets(this.images);

  static const none = SceneAssets({});

  final Map<String, ui.Image> images;
}

/// What a layer does between two moments. Before [from] it stands as at the start, after [until] as at the end.
@immutable
class Motion {
  const Motion(this.from, this.until, {this.fade, this.slide, this.zoom, this.turn, this.curve = Curves.easeOutCubic});

  /// Comes up from below.
  const Motion.rise(double at, {double seconds = 0.6}) : this(at, at + seconds, fade: const (0, 1), slide: const (Offset(0, 60), Offset.zero));

  const Motion.appear(double at, {double seconds = 0.5}) : this(at, at + seconds, fade: const (0, 1));
  const Motion.leave(double at, {double seconds = 0.4}) : this(at, at + seconds, fade: const (1, 0), curve: Curves.easeInCubic);

  /// Falls into place like a photo onto a table.
  const Motion.drop(double at, {double seconds = 0.45})
    : this(at, at + seconds, fade: const (0, 1), zoom: const (1.35, 1), curve: Curves.easeOutBack);

  final double from, until;
  final (double, double)? fade, zoom, turn;
  final (Offset, Offset)? slide;
  final Curve curve;

  double _part(double t) => until <= from ? (t < from ? 0 : 1) : curve.transform(((t - from) / (until - from)).clamp(0.0, 1.0));
}

double _mix((double, double) v, double k) => v.$1 + (v.$2 - v.$1) * k;

abstract class Layer {
  Layer(this.box, {this.angle = 0, this.motions = const [], this.from = 0, this.until = double.infinity});

  /// Where it lies, in the scene's own measure (1080 wide).
  final Rect box;

  /// In turns of a clock hand: 0.01 is a little askew.
  final double angle;
  final List<Motion> motions;

  /// When it is there at all, in seconds.
  final double from, until;

  /// Draws it with its upper left corner at the origin.
  void draw(Canvas c, Size size, double t, SceneAssets a);

  /// What it says, for people who listen.
  String? get says => null;

  /// The photos in it, with where they lie: for loading them in the right size and for a tap on one.
  Iterable<(PhotoLayer, Offset)> get photos => const [];

  void paint(Canvas c, double t, SceneAssets a) {
    if (t < from || t >= until) return;
    var (opacity, scale, turn, shift) = (1.0, 1.0, angle, Offset.zero);
    for (final m in motions) {
      final k = m._part(t);
      if (m.fade case final f?) opacity *= _mix(f, k).clamp(0.0, 1.0);
      if (m.zoom case final z?) scale *= _mix(z, k);
      if (m.turn case final r?) turn += _mix(r, k);
      if (m.slide case final s?) shift += Offset.lerp(s.$1, s.$2, k)!;
    }
    if (opacity <= 0.003) return;
    c.save();
    final mid = box.center + shift;
    c.translate(mid.dx, mid.dy);
    if (turn != 0) c.rotate(turn * 2 * math.pi);
    if (scale != 1) c.scale(scale);
    c.translate(-box.width / 2, -box.height / 2);
    if (opacity < 0.997) c.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    draw(c, box.size, t, a);
    if (opacity < 0.997) c.restore();
    c.restore();
  }
}

/// Anything a few lines of drawing can make: grounds, frames, tape, stamps, lines.
class DrawLayer extends Layer {
  DrawLayer(super.box, this.drawing, {super.angle, super.motions, super.from, super.until});

  final void Function(Canvas c, Size size, double t) drawing;

  @override
  void draw(Canvas c, Size size, double t, SceneAssets a) => drawing(c, size, t);
}

/// A photo that fills its place. While a film runs it moves slowly, so that it does not stand still.
class PhotoLayer extends Layer {
  PhotoLayer(
    super.box,
    this.image, {
    this.focus = Alignment.center,
    this.radius = 0,
    this.drift,
    this.wash,
    this.empty = const Color(0xFFD9DEE3),
    super.angle,
    super.motions,
    super.from,
    super.until,
  });

  /// Its name in [SceneAssets.images].
  final String image;

  /// What must stay in sight when the edges are cut.
  final Alignment focus;
  final double radius;

  /// How far it is drawn nearer from its first to its last second: (1.0, 1.08).
  final (double, double)? drift;

  /// A colour mix over the photo that makes different photos one family.
  final ColorFilter? wash;
  final Color empty;

  @override
  Iterable<(PhotoLayer, Offset)> get photos => [(this, Offset.zero)];

  @override
  void draw(Canvas c, Size size, double t, SceneAssets a) {
    final place = Offset.zero & size, picture = a.images[image];
    if (radius > 0) c.clipRRect(RRect.fromRectAndRadius(place, Radius.circular(radius)));
    if (picture == null) {
      c.drawRect(place, Paint()..color = empty);
      return;
    }
    final whole = Size(picture.width.toDouble(), picture.height.toDouble());
    var part = applyBoxFit(BoxFit.cover, whole, size).source;
    if (drift case final d?) {
      final end = until.isFinite ? until : from + 8, k = ((t - from) / math.max(0.1, end - from)).clamp(0.0, 1.0);
      part = part / _mix(d, k);
    }
    c.drawImageRect(
      picture,
      focus.inscribe(part, Offset.zero & whole),
      place,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..isAntiAlias = true
        ..colorFilter = wash,
    );
  }
}

/// Words that always fit: they grow smaller, down to [least], before anything is cut.
class TextLayer extends Layer {
  TextLayer(
    super.box,
    this.text,
    this.style, {
    this.least = 0.45,
    this.lines = 1,
    this.align = TextAlign.left,
    this.stand = Alignment.centerLeft,
    super.angle,
    super.motions,
    super.from,
    super.until,
  });

  final String text;
  final TextStyle style;

  /// The smallest it may become, as a part of the style's size.
  final double least;
  final int lines;
  final TextAlign align;

  /// Where the words stand in their box.
  final Alignment stand;

  TextPainter? _laid;

  @override
  String get says => text;

  TextPainter _fit(Size size) {
    TextPainter at(double k) => TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(fontSize: style.fontSize! * k, letterSpacing: (style.letterSpacing ?? 0) * k),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: lines,
      ellipsis: '…',
    )..layout(maxWidth: size.width);
    // A long name may not break in the middle of a word while a smaller size keeps it whole.
    bool fits(TextPainter p) {
      if (p.didExceedMaxLines || p.height > size.height + 1) return false;
      if (lines == 1) return true;
      final longest = text.split(RegExp(r'\s+')).fold('', (a, b) => b.length > a.length ? b : a);
      final word = TextPainter(
        text: TextSpan(text: longest, style: p.text!.style),
        textDirection: TextDirection.ltr,
      )..layout();
      final whole = word.width <= size.width;
      word.dispose();
      return whole;
    }

    for (var k = 1.0; k > least; k *= 0.94) {
      final p = at(k);
      if (fits(p)) return p;
      p.dispose();
    }
    return at(least);
  }

  @override
  void draw(Canvas c, Size size, double t, SceneAssets a) {
    final p = _laid ??= _fit(size);
    p.paint(c, stand.inscribe(Size(p.width, p.height), Offset.zero & size).topLeft);
  }
}

/// A sheet with its layers. [seconds] is 0 for a picture.
@immutable
class Scene {
  const Scene({required this.shape, required this.ground, required this.layers, this.seconds = 0, this.still});

  final SceneShape shape;
  final Color ground;
  final List<Layer> layers;
  final double seconds;

  /// The moment that stands for the whole: what a picture of it shows.
  final double? still;

  /// The name of the photo at a point, at a moment; the uppermost.
  String? photoAt(Offset at, double t) {
    for (final l in layers.reversed) {
      if (t < l.from || t >= l.until) continue;
      for (final (p, shift) in l.photos.toList().reversed) {
        if (p.box.shift(shift).contains(at)) return p.image;
      }
    }
    return null;
  }

  /// The moment a still of it shows.
  double get rest => still ?? (seconds > 0 ? seconds * 0.6 : double.maxFinite);

  /// Everything it says, in the order it lies.
  String get says => [for (final l in layers) ?l.says].join('. ');
}

/// Draws one moment. A picture shows the moment at which everything has arrived.
void paintScene(Canvas c, Scene s, SceneAssets a, {double? t}) {
  final at = t ?? s.rest;
  c.save();
  c.clipRect(s.shape.whole);
  c.drawColor(s.ground, BlendMode.src);
  for (final l in s.layers) {
    l.paint(c, at, a);
  }
  c.restore();
}

class ScenePainter extends CustomPainter {
  ScenePainter(this.scene, this.assets, {this.clock}) : super(repaint: clock);

  final Scene scene;
  final SceneAssets assets;

  /// Runs from 0 to 1 while the film plays; none shows the still.
  final Animation<double>? clock;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / scene.shape.width);
    paintScene(canvas, scene, assets, t: clock == null ? null : clock!.value * scene.seconds);
  }

  @override
  bool shouldRepaint(ScenePainter old) => old.scene != scene || old.assets != assets || old.clock != clock;
}

/// A scene on the screen, in its own shape.
class SceneView extends StatelessWidget {
  const SceneView(this.scene, this.assets, {super.key, this.clock, this.radius = 16});

  final Scene scene;
  final SceneAssets assets;
  final Animation<double>? clock;
  final double radius;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: scene.says,
    child: AspectRatio(
      aspectRatio: scene.shape.size.aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: RepaintBoundary(
          child: CustomPaint(
            painter: ScenePainter(scene, assets, clock: clock),
            size: Size.infinite,
          ),
        ),
      ),
    ),
  );
}
