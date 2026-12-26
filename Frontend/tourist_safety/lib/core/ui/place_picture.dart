import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart' show BaseCacheManager;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../places/free_picture.dart';
import '../places/place_photos.dart';
import '../places/places_client.dart';
import 'peek_pager.dart';

/// One photo of a place, as large as its box: the free one of our guide, else one from Google Maps. [meanwhile] stands there
/// until it is loaded, and stays when there is none.
class PlacePicture extends StatefulWidget {
  const PlacePicture(
    this.place, {
    super.key,
    this.free,
    this.google = true,
    this.at = 0,
    required this.meanwhile,
    this.fit = BoxFit.cover,
    this.credit = true,
  });

  final PhotoPlace place;

  /// Its number is 0, and Google is not asked for it. Google's follow.
  final FreePicture? free;

  /// Whether Google is asked when there is no free one: past a number each month its photos cost.
  final bool google;
  final int at;
  final Widget meanwhile;
  final BoxFit fit;

  /// Says who took it. Without, somebody else on the screen has to ([PhotoCredit]).
  final bool credit;

  @override
  State<PlacePicture> createState() => _PlacePictureState();
}

class _PlacePictureState extends State<PlacePicture> {
  /// From here on a picture needs more than the small one has.
  static const _sharp = 560;

  /// Towers and heads are above the middle.
  static const _high = Alignment(0, -0.4);

  /// What the server cut the small one to, so that the large one takes its place without a jump (kb/pictures.py).
  static const _cutTo = Size(480, 360), _cutAt = Alignment(0, -0.3);

  PhotoLink? _link;
  bool _asking = false;

  FreePicture? get _free => widget.at == 0 ? widget.free : null;
  int get _google => widget.at - (widget.free == null ? 0 : 1);

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  @override
  void didUpdateWidget(PlacePicture old) {
    super.didUpdateWidget(old);
    if (old.place != widget.place || old.at != widget.at || old.free != widget.free) _link = null;
    if (_link == null) unawaited(_ask());
  }

  Future<void> _ask() async {
    if (_asking || _free != null || !widget.google) return;
    _asking = true;
    final (place, at) = (widget.place, _google);
    final link = await PlacePhotos.instance.link(place, at);
    _asking = false;
    if (!mounted) return;
    if (place != widget.place || at != _google) return _ask();
    if (link != null) setState(() => _link = link);
  }

  @override
  Widget build(BuildContext context) {
    final free = _free, link = _link, whole = widget.fit == BoxFit.contain;
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).clamp(1, 1400).round();
        final large = width > _sharp;
        return Stack(
          fit: StackFit.expand,
          children: [
            widget.meanwhile,
            if (free != null) ...[
              // The small one is there at once, from the tile they come from; the large one takes its place.
              if (!whole) _image(free.small, free.credit, width.clamp(1, 480), kept: FreePicture.kept),
              if (large || whole) _image(free.url, free.credit, width, kept: FreePicture.kept, cut: !whole),
            ] else if (link != null)
              _image(link.url, link.by, width),
          ],
        );
      },
    );
  }

  Widget _image(String url, String? by, int width, {BaseCacheManager? kept, bool cut = false}) => _WebImage(
    url,
    key: ValueKey(url),
    kept: kept,
    width: width,
    fit: widget.fit,
    alignment: cut ? _cutAt : (widget.fit == BoxFit.cover ? _high : Alignment.center),
    over: (image) => Stack(
      fit: StackFit.expand,
      children: [
        if (widget.fit == BoxFit.contain) const ColoredBox(color: Colors.black),
        if (cut)
          FittedBox(
            fit: BoxFit.cover,
            alignment: _high,
            clipBehavior: Clip.hardEdge,
            child: SizedBox.fromSize(size: _cutTo, child: image),
          )
        else
          image,
        if (widget.credit && by != null) Align(alignment: Alignment.bottomLeft, child: PhotoCredit(by)),
      ],
    ),
  );
}

/// An image from the web or the phone's cache, decoded once and as small as it is shown. It fades in over what stands there, at
/// once when it is in memory already; nothing when it does not come. ([CachedNetworkImage] hands its builder the full size.)
class _WebImage extends StatelessWidget {
  const _WebImage(this.url, {super.key, this.kept, this.width, this.height, this.fit = BoxFit.cover, this.alignment = Alignment.center, this.over});

  final String url;
  final BaseCacheManager? kept;

  /// In pixels; the other side follows.
  final int? width;
  final int? height;
  final BoxFit fit;
  final Alignment alignment;

  /// What comes and goes with it.
  final Widget Function(Widget image)? over;

  @override
  Widget build(BuildContext context) => Image(
    image: ResizeImage.resizeIfNeeded(width, height, CachedNetworkImageProvider(url, cacheManager: kept)),
    fit: fit,
    alignment: alignment,
    gaplessPlayback: true,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
    frameBuilder: (context, image, frame, atOnce) => AnimatedOpacity(
      opacity: frame == null ? 0 : 1,
      duration: atOnce || MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
      child: over?.call(image) ?? image,
    ),
  );
}

/// The free picture of a sight across the top of its card. A tap shows it large, with Google's behind it.
class SightBanner extends StatelessWidget {
  const SightBanner(this.place, {super.key, required this.picture, required this.meanwhile, this.height = 148});

  final PhotoPlace place;
  final FreePicture picture;
  final Widget meanwhile;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Photo of ${place.name}. Show it large.',
    excludeSemantics: true,
    child: GestureDetector(
      onTap: () => showPlacePhotos(context, place, free: picture),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: PlacePicture(place, free: picture, meanwhile: meanwhile),
      ),
    ),
  );
}

/// A sight in a row: its free picture over [sign], which stays when there is none and fills the same square.
class SightThumb extends StatelessWidget {
  const SightThumb(this.picture, {super.key, required this.sign, this.size = 44, this.large});

  final FreePicture? picture;
  final Widget sign;
  final double size;

  /// Whose photos a tap shows large. Without it the tap is the row's.
  final PhotoPlace? large;

  @override
  Widget build(BuildContext context) {
    final p = picture, place = large;
    if (p == null) return SizedBox.square(dimension: size, child: sign);
    final tile = SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          sign,
          ClipRRect(
            borderRadius: AppRadii.mdAll,
            // The shorter side of the picture fills the square.
            child: _WebImage(p.small, kept: FreePicture.kept, height: (size * MediaQuery.devicePixelRatioOf(context)).round()),
          ),
        ],
      ),
    );
    if (place == null) return tile;
    return Semantics(
      button: true,
      label: 'Photo of ${place.name}. Show it large.',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showPlacePhotos(context, place, free: p),
        child: tile,
      ),
    );
  }
}

/// The name out of what somebody wrote as author: "This photo was taken by Ann B. Lee. Feel free to use it, but" is Ann B. Lee.
String photographer(String by) {
  if (by.length < 40) return by;
  final m = RegExp(r"\b(?:taken|made|shot|created|photographed|uploaded)\s+by\s+((?:\p{Lu}\.\s?|\p{Lu}[\p{L}'’-]+\s?){1,5})", unicode: true).firstMatch(by);
  return m == null ? by : m[1]!.trim();
}

/// Who took a photo, small over its lower edge.
class PhotoCredit extends StatelessWidget {
  PhotoCredit(String by, {super.key}) : by = photographer(by);

  final String by;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Color(0x8C000000)],
      ),
    ),
    child: Text(
      'Photo: $by',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textScaler: TextScaler.noScaling,
      style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w500, height: 1.2),
    ),
  );
}

/// The photos of a place: the free one of our guide with a way to more, else Google's side by side. A tap shows them large.
/// Takes no room when there are none.
class PlaceGallery extends StatefulWidget {
  const PlaceGallery(this.place, {super.key, this.free, required this.meanwhile, this.height = 212, this.most = atMost});

  /// Of Google's.
  static const atMost = 8;

  final PhotoPlace place;
  final FreePicture? free;
  final Widget meanwhile;
  final double height;
  final int most;

  @override
  State<PlaceGallery> createState() => _PlaceGalleryState();
}

class _PlaceGalleryState extends State<PlaceGallery> {
  List<PlacePhoto>? _photos;

  @override
  void initState() {
    super.initState();
    if (widget.free != null) return;
    unawaited(
      PlacePhotos.instance.of(widget.place).then((l) {
        if (mounted) setState(() => _photos = l.take(widget.most).toList());
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final free = widget.free;
    if (free != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Semantics(
                button: true,
                label: 'Photo of ${widget.place.name}. Show it large.',
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: () => showPlacePhotos(context, widget.place, free: free),
                  child: ClipRRect(
                    borderRadius: AppRadii.lgAll,
                    child: PlacePicture(widget.place, free: free, meanwhile: widget.meanwhile),
                  ),
                ),
              ),
              Positioned(
                top: AppSpacing.sm,
                right: AppSpacing.sm,
                child: MorePhotos(onTap: () => showPlacePhotos(context, widget.place, free: free, at: 1)),
              ),
            ],
          ),
        ),
      );
    }
    final photos = _photos;
    final Widget child;
    if (photos == null) {
      child = Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: SizedBox(
          height: widget.height,
          child: ClipRRect(borderRadius: AppRadii.lgAll, child: widget.meanwhile),
        ),
      );
    } else if (photos.isEmpty) {
      child = const SizedBox(width: double.infinity);
    } else {
      child = Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: PeekPager(
          count: photos.length,
          height: widget.height,
          itemBuilder: (context, i) => Semantics(
            button: true,
            label: 'Photo ${i + 1} of ${widget.place.name}. Show it large.',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: () => showPlacePhotos(context, widget.place, photos: photos, at: i),
              child: ClipRRect(
                borderRadius: AppRadii.lgAll,
                child: PlacePicture(widget.place, at: i, meanwhile: widget.meanwhile),
              ),
            ),
          ),
        ),
      );
    }
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
      curve: AppMotion.standard,
      alignment: Alignment.topCenter,
      child: child,
    );
  }
}

/// The way from the photos that are here to Google's others.
class MorePhotos extends StatelessWidget {
  const MorePhotos({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0x99000000),
    borderRadius: AppRadii.pillAll,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_library_outlined, size: 15, color: Colors.white),
            SizedBox(width: 6),
            Text('More photos', style: TextStyle(fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w600, color: Colors.white)),
          ],
        ),
      ),
    ),
  );
}

/// The photos of a place over the whole screen: swipe for the next, pinch or tap twice to look closer. [photos]: Google's, when
/// they are known already; they come after the [free] one.
Future<void> showPlacePhotos(BuildContext context, PhotoPlace place, {FreePicture? free, List<PlacePhoto>? photos, int at = 0}) {
  HapticFeedback.selectionClick();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black,
    transitionDuration: AppMotion.short,
    pageBuilder: (context, _, _) => _LargePhotos(place: place, free: free, photos: photos, at: at),
    transitionBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
  );
}

class _LargePhotos extends StatefulWidget {
  const _LargePhotos({required this.place, required this.free, required this.photos, required this.at});

  final PhotoPlace place;
  final FreePicture? free;
  final List<PlacePhoto>? photos;
  final int at;

  @override
  State<_LargePhotos> createState() => _LargePhotosState();
}

class _LargePhotosState extends State<_LargePhotos> {
  late final _pages = PageController(initialPage: widget.at);
  final _zoom = TransformationController();
  late int _at = widget.at;
  Offset _tapped = Offset.zero;
  bool _close = false;

  /// Google's; null while nobody knows whether there are any.
  late List<PlacePhoto>? _google = widget.photos;

  int get _own => widget.free == null ? 0 : 1;

  /// Behind the free picture is one page more until Google has answered, and when they went there and there is none.
  int get _count => switch (_google) {
    null => _own + 1,
    final l when l.isEmpty => _own + (_at >= _own ? 1 : 0),
    final l => _own + l.length,
  };

  @override
  void initState() {
    super.initState();
    if (_google == null) {
      unawaited(
        PlacePhotos.instance.of(widget.place).then((l) {
          if (mounted) setState(() => _google = l.take(PlaceGallery.atMost).toList());
        }),
      );
    }
    _zoom.addListener(() {
      final close = _zoom.value.getMaxScaleOnAxis() > 1.05;
      if (close != _close) setState(() => _close = close);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _twice() => _zoom.value = _close
      ? Matrix4.identity()
      : (Matrix4.identity()
          ..translateByDouble(-_tapped.dx * 1.5, -_tapped.dy * 1.5, 0, 1)
          ..scaleByDouble(2.5, 2.5, 1, 1));

  @override
  Widget build(BuildContext context) {
    final free = _at < _own ? widget.free : null;
    final photo = _at < _own ? null : _google?.elementAtOrNull(_at - _own);
    final (credit, page) = free != null
        ? ('Photo: ${free.fullCredit}', free.page)
        : (photo == null ? null : 'Photo: ${[?photo.by, 'Google Maps'].join(' on ')}', photo?.page ?? photo?.byLink);
    const white = TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600);
    return Material(
      color: Colors.black,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: white),
                  ),
                  if (_google?.isNotEmpty ?? false)
                    Text('${_at + 1} of $_count', style: white.copyWith(fontWeight: FontWeight.w400)),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pages,
                physics: _close ? const NeverScrollableScrollPhysics() : null,
                itemCount: _count,
                onPageChanged: (i) {
                  _zoom.value = Matrix4.identity();
                  setState(() => _at = i);
                },
                itemBuilder: (context, i) {
                  const waiting = Center(child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white));
                  if (i >= _own && (_google?.isEmpty ?? true)) {
                    return _google == null
                        ? waiting
                        : const Center(child: Text('No more photos right now', style: TextStyle(fontSize: 14, color: Colors.white70)));
                  }
                  final picture = PlacePicture(
                    widget.place,
                    free: widget.free,
                    at: i,
                    fit: BoxFit.contain,
                    credit: false,
                    meanwhile: waiting,
                  );
                  if (i != _at) return picture;
                  return GestureDetector(
                    onDoubleTapDown: (d) => _tapped = d.localPosition,
                    onDoubleTap: _twice,
                    child: InteractiveViewer(
                      transformationController: _zoom,
                      maxScale: 5,
                      panEnabled: _close,
                      child: picture,
                    ),
                  );
                },
              ),
            ),
            SizedBox(
              height: 52,
              child: credit == null
                  ? null
                  : TextButton(
                      onPressed: page == null
                          ? null
                          : () => unawaited(launchUrl(Uri.parse(page), mode: LaunchMode.externalApplication)),
                      child: Text(
                        credit,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
