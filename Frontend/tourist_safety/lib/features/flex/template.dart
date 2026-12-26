// lib/features/flex/template.dart
//
// A template says which photos it wants and lays out the scene. New ones are a function each; everything else (choosing photos,
// preview, picture, video, sharing) works for them without a line more.
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'map_layer.dart';
import 'map_piece.dart';
import 'photo_facts.dart';
import 'scene.dart';
import 'song.dart';
import 'telling.dart';
import 'templates/map_ones.dart';
import 'templates/paper_ones.dart';
import 'templates/photo_ones.dart';

/// What a photo has to show to stand in a place.
enum Role {
  wide('A wide view', Iconsax.gallery),
  person('You, or all of you', Iconsax.profile_2user),
  detail('Something small', Iconsax.search_zoom_in),
  food('Food', Iconsax.coffee),
  road('On the way', Iconsax.routing_2),
  any('Any photo', Iconsax.image);

  const Role(this.label, this.icon);

  final String label;
  final IconData icon;
}

@immutable
class Slot {
  const Slot(this.role, this.shape, {this.or, this.optional = false, this.item, this.least = 0, this.sight = false});

  final Role role;

  /// Nearly as good here.
  final Role? or;

  /// Width by height of its place.
  final double shape;

  /// It also looks good without.
  final bool optional;

  /// Best from this place of the plan.
  final String? item;

  /// Rather empty than with a photo that is worth less than this.
  final double least;

  /// A temple, a fort or a waterfall before a field: it stands for the whole trip.
  final bool sight;
}

/// A photo in its place: its name among the scene's pictures, what must stay in sight, what is written under it.
@immutable
class Placed {
  const Placed(this.image, {this.focus = Alignment.center, this.caption = '', this.item, this.town, this.shape = 1});

  final String image;
  final Alignment focus;
  final String caption;
  final String? item;

  /// Where it was taken.
  final String? town;

  /// Width by height of the whole photo.
  final double shape;
}

/// Everything a template draws from.
class Sheet {
  Sheet({
    required this.shape,
    required this.telling,
    required this.look,
    required this.at,
    this.photos = const [],
    this.piece,
    this.film = false,
    this.song,
    this.length,
  });

  final SceneShape shape;
  final Telling telling;
  final Look look;

  /// Which of the template's looks: they may also be laid out differently.
  final int at;

  /// In the order of the template's slots; null where none was found.
  final List<Placed?> photos;
  final MapPiece? piece;

  /// It will move.
  final bool film;

  /// The piece of a song it is heard with: its beat stays as it is, and the length gives way.
  final SongPart? song;

  /// Seconds between two beats.
  double get beat => song?.beat ?? 0.6;

  /// How many seconds it shall last; what is only a film keeps to it.
  final double? length;

  Rect get whole => shape.whole;
  Rect get free => shape.free;
  bool get story => shape == SceneShape.story;

  Placed? photo(int i) => i < photos.length ? photos[i] : null;
  List<Placed> get there => photos.nonNulls.toList();

  /// The photo of a slot, or a drawing in the look's colours where there is none.
  Layer picture(
    int i,
    Rect box, {
    double radius = 0,
    double angle = 0,
    List<Motion> motions = const [],
    double from = 0,
    double until = double.infinity,
    (double, double)? drift,
  }) => frame(photo(i), i, box, radius: radius, angle: angle, motions: motions, from: from, until: until, drift: drift);

  Layer frame(
    Placed? p,
    int seed,
    Rect box, {
    double radius = 0,
    double angle = 0,
    List<Motion> motions = const [],
    double from = 0,
    double until = double.infinity,
    (double, double)? drift,
  }) => p != null
      ? PhotoLayer(
          box,
          p.image,
          focus: p.focus,
          radius: radius,
          angle: angle,
          motions: motions,
          from: from,
          until: until,
          drift: film ? drift ?? const (1.0, 1.08) : null,
          wash: look.wash,
          empty: Color.lerp(look.paper, look.ink, 0.12)!,
        )
      : DrawLayer(
          box,
          (c, s, _) {
            c.clipRRect(RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(radius)));
            landscape(c, s, look, seed + telling.title.length);
          },
          angle: angle,
          motions: motions,
          from: from,
          until: until,
        );

  Layer text(
    String t,
    TextStyle style,
    Rect box, {
    int lines = 1,
    double least = 0.4,
    Alignment stand = Alignment.centerLeft,
    double angle = 0,
    List<Motion> motions = const [],
    double from = 0,
    double until = double.infinity,
  }) => TextLayer(
    box,
    t,
    style,
    // A long name of a trip stands better on two lines than very small on one.
    lines: lines == 1 && t.toLowerCase() == telling.title.toLowerCase() ? 2 : lines,
    least: least,
    stand: stand,
    align: stand.x < -0.5
        ? TextAlign.left
        : stand.x > 0.5
        ? TextAlign.right
        : TextAlign.center,
    angle: angle,
    motions: motions,
    from: from,
    until: until,
  );

  Layer drawing(
    void Function(Canvas c, Size s, double t) d, {
    Rect? box,
    double angle = 0,
    List<Motion> motions = const [],
    double from = 0,
    double until = double.infinity,
  }) => DrawLayer(box ?? whole, d, angle: angle, motions: motions, from: from, until: until);

  Scene scene(List<Layer> layers, {Color? ground, double seconds = 0, double? still}) =>
      Scene(shape: shape, ground: ground ?? look.ground, layers: layers, seconds: film ? seconds : 0, still: still);

  /// The way of the trip on a map that fills [box], everything of it inside [room].
  MapLayer? map(
    Rect box,
    MapInk ink, {
    Rect? room,
    bool names = true,
    bool places = false,
    double radius = 0,
    double angle = 0,
    (double, double)? draws,
    List<Motion> motions = const [],
    double size = 1,
  }) {
    final way = MapWay.of(telling, places: places), view = viewOf(telling, box.size, room: room?.shift(-box.topLeft));
    if (piece == null || view == null) return null;
    return MapLayer(box, piece!, view, way, ink, names: names, radius: radius, angle: angle, draws: draws, motions: motions, size: size);
  }

  /// Who made the map: must be readable wherever one is drawn, so it lies on top of everything.
  Layer credit(Color ink, Color ground, {Alignment at = Alignment.topRight, Rect? within}) => drawing((c, z, _) {
    final text = piece?.credit;
    if (text == null) return;
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: sans(21, ink.withValues(alpha: 0.85), weight: FontWeight.w500),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final r = at.inscribe(Size(p.width, p.height), Offset.zero & z);
    c.drawRRect(RRect.fromRectAndRadius(r.inflate(7), const Radius.circular(6)), fill(ground.withValues(alpha: 0.75)));
    p.paint(c, r.topLeft);
    p.dispose();
  }, box: within ?? Rect.fromLTRB(free.left, free.top - 42, free.right, free.bottom));

  static MapView? viewOf(Telling t, Size size, {Rect? room}) {
    final way = MapWay.of(t);
    return way.marks.isEmpty ? null : MapView.around([for (final m in way.marks) m.at], size, room: (room ?? Offset.zero & size).deflate(60));
  }
}

@immutable
class Template {
  const Template({
    required this.id,
    required this.name,
    required this.icon,
    required this.looks,
    required this.slots,
    required this.build,
    this.fits,
    this.view,
    this.film = false,
    this.tells,
    this.from,
  });

  final String id, name;
  final IconData icon;
  final List<Look> looks;
  final List<Slot> Function(Telling t, SceneShape shape) slots;
  final Scene Function(Sheet s) build;

  /// Whether this trip has what it tells; without it always.
  final bool Function(Telling t)? fits;

  /// The view of its map, when it has one, so that the streets can be asked for ahead.
  final MapView? Function(Telling t, SceneShape shape)? view;

  /// It only exists as a film.
  final bool film;

  /// What it is about, when that is not the whole that is told: one day in a book.
  final Telling? tells;

  /// Which photos Saarthi may choose for it; without it all.
  final bool Function(PhotoFacts p)? from;
}

/// All of them, in the order they are offered.
final templates = <Template>[...photoOnes, ...mapOnes, ...paperOnes];
Template templateOf(String id) => templates.firstWhere((t) => t.id == id, orElse: () => templates.first);
