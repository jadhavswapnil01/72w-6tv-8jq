import 'dart:async';
import 'dart:math' as math;

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skeletonizer/skeletonizer.dart' show Bone;

import '../../app/theme/tokens.dart';
import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart';
import '../../core/ui/place_picture.dart';
import '../../widgets/loading_skeleton.dart';
import '../guide/sight_pictures.dart';

/// The photos of a place across the top of its card on the map: the free one of our guide, each one this phone has loaded
/// already, and one from Google Maps when there is neither. Its room is there from the start, so nothing moves under a finger;
/// it folds away when the place has no photo.
class SpotPhotos extends StatefulWidget {
  const SpotPhotos(this.place, {super.key, this.free, this.placeId, this.wanted = true});

  /// Null while it is being looked up.
  final PhotoPlace? place;
  final FreePicture? free;

  /// Its number in our guide.
  final int? placeId;

  /// False for a point that is no place.
  final bool wanted;

  /// Low enough for the map above the card.
  static double heightOn(BuildContext context) => (MediaQuery.sizeOf(context).height * 0.15).clamp(92.0, 132.0);

  @override
  State<SpotPhotos> createState() => _SpotPhotosState();
}

class _SpotPhotosState extends State<SpotPhotos> {
  static const _edge = AppSpacing.sm, _gap = 6.0;
  static const _corner = BorderRadius.all(Radius.circular(AppRadii.xl - _edge));

  FreePicture? _free;

  /// Which of Google's photos stand here, by their number; null while they are being looked for.
  List<int>? _google;

  /// How many Google has.
  int _there = 0;

  int get _own => _free == null ? 0 : 1;

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  @override
  void didUpdateWidget(SpotPhotos old) {
    super.didUpdateWidget(old);
    final (a, b) = (old.place, widget.place);
    // Another name for the same place changes nothing.
    if (old.wanted == widget.wanted && (a == b || (a?.googleId != null && a?.googleId == b?.googleId))) return;
    _free = null;
    _google = null;
    _there = 0;
    unawaited(_find());
  }

  Future<void> _find() async {
    final place = widget.place;
    if (place == null || !widget.wanted) return;
    bool gone() => !mounted || !widget.wanted || widget.place != place;
    final photos = PlacePhotos.instance;
    final all = photos.of(place); // which there are: this costs nothing
    final (free, kept) = await (
      widget.free == null ? SightPictures.instance.of(place, placeId: widget.placeId) : Future.value(widget.free),
      photos.kept(place),
    ).wait;
    final first = free == null && kept.isEmpty && !gone() && await photos.link(place, 0) != null;
    if (gone()) return;
    setState(() {
      _free = free;
      _google = first ? const [0] : kept;
    });
    final there = math.min((await all).length, PlaceGallery.atMost);
    if (!gone()) setState(() => _there = there);
  }

  /// [at]: the page of the large view. What is loaded there stands here from then on.
  Future<void> _open(int at) async {
    final place = widget.place!;
    await showPlacePhotos(context, place, free: _free, at: at);
    final kept = await PlacePhotos.instance.kept(place);
    if (mounted && widget.place == place) setState(() => _google = {...?_google, ...kept}.toList()..sort());
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final place = widget.place, google = _google;
    final found = place != null && google != null;
    final count = _own + (google?.length ?? 0);
    final height = SpotPhotos.heightOn(context);
    return AnimatedSize(
      duration: still ? Duration.zero : AppMotion.medium,
      curve: AppMotion.standard,
      alignment: Alignment.topCenter,
      child: !widget.wanted || (found && count == 0)
          ? const SizedBox(width: double.infinity)
          : SizedBox(
              height: height + _edge,
              width: double.infinity,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: still ? Duration.zero : AppMotion.medium,
                      child: found
                          ? _row(place, google, count, height)
                          : Padding(
                              padding: const EdgeInsets.fromLTRB(_edge, _edge, _edge, 0),
                              child: LoadingSkeleton(
                                child: Bone(height: height, width: double.infinity, borderRadius: _corner),
                              ),
                            ),
                    ),
                  ),
                  if (found && _there > google.length)
                    Positioned(
                      top: _edge * 2,
                      right: _edge * 2,
                      child: MorePhotos(
                        // The first of those that are not here yet.
                        onTap: () => unawaited(
                          _open(_own + Iterable<int>.generate(_there).firstWhere((i) => !google.contains(i), orElse: () => 0)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _row(PhotoPlace place, List<int> google, int count, double height) => LayoutBuilder(
    builder: (context, box) {
      final whole = box.maxWidth - _edge * 2;
      return ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: count == 1 ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.fromLTRB(_edge, _edge, _edge, 0),
        itemCount: count,
        separatorBuilder: (_, _) => const SizedBox(width: _gap),
        itemBuilder: (context, i) {
          final page = i < _own ? 0 : _own + google[i - _own];
          return Semantics(
            button: true,
            label: 'Photo ${i + 1} of $count of ${place.name}. Show it large.',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: () => unawaited(_open(page)),
              child: ClipRRect(
                borderRadius: _corner,
                child: SizedBox(
                  // The next one looks in from the edge.
                  width: count == 1 ? whole : (i == 0 ? whole * 0.7 : height * 1.25),
                  child: PlacePicture(place, free: _free, at: page, meanwhile: const _Blank()),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

/// Where a photo is on its way.
class _Blank extends StatelessWidget {
  const _Blank();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerHigh,
      child: Center(child: Icon(Iconsax.gallery, size: 26, color: scheme.outline.withValues(alpha: 0.5))),
    );
  }
}
