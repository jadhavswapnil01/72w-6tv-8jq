import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../places/place_photos.dart';
import '../places/places_client.dart';
import 'peek_pager.dart';

/// One photo of a place from Google Maps, as large as its box. [meanwhile] stands there until it is loaded, and stays when
/// there is none.
class PlacePicture extends StatefulWidget {
  const PlacePicture(
    this.place, {
    super.key,
    this.at = 0,
    required this.meanwhile,
    this.fit = BoxFit.cover,
    this.credit = true,
  });

  final PhotoPlace place;
  final int at;
  final Widget meanwhile;
  final BoxFit fit;

  /// Says who took it. Without, somebody else on the screen has to ([PhotoCredit]).
  final bool credit;

  @override
  State<PlacePicture> createState() => _PlacePictureState();
}

class _PlacePictureState extends State<PlacePicture> {
  PhotoLink? _link;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  @override
  void didUpdateWidget(PlacePicture old) {
    super.didUpdateWidget(old);
    if (old.place != widget.place || old.at != widget.at) _link = null;
    if (_link == null) unawaited(_ask());
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    final (place, at) = (widget.place, widget.at);
    final link = await PlacePhotos.instance.link(place, at);
    _asking = false;
    if (!mounted) return;
    if (place != widget.place || at != widget.at) return _ask();
    if (link != null) setState(() => _link = link);
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.meanwhile,
        if (link != null)
          LayoutBuilder(
            builder: (context, box) => CachedNetworkImage(
              imageUrl: link.url,
              fadeInDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
              fadeOutDuration: Duration.zero,
              memCacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).clamp(1, 1400).round(),
              errorWidget: (_, _, _) => const SizedBox.shrink(),
              imageBuilder: (context, image) => Stack(
                fit: StackFit.expand,
                children: [
                  if (widget.fit == BoxFit.contain) const ColoredBox(color: Colors.black),
                  Image(image: image, fit: widget.fit, gaplessPlayback: true),
                  if (widget.credit && link.by != null)
                    Align(alignment: Alignment.bottomLeft, child: PhotoCredit(link.by!)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Who took a photo, small over its lower edge.
class PhotoCredit extends StatelessWidget {
  const PhotoCredit(this.by, {super.key});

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

/// The photos of a place side by side; a tap shows them large. Takes no room when there are none.
class PlaceGallery extends StatefulWidget {
  const PlaceGallery(this.place, {super.key, required this.meanwhile, this.height = 212, this.most = 8});

  final PhotoPlace place;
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
    unawaited(
      PlacePhotos.instance.of(widget.place).then((l) {
        if (mounted) setState(() => _photos = l.take(widget.most).toList());
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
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
              onTap: () => showPlacePhotos(context, widget.place, photos, at: i),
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

/// The photos of a place over the whole screen: swipe for the next, pinch or tap twice to look closer.
Future<void> showPlacePhotos(BuildContext context, PhotoPlace place, List<PlacePhoto> photos, {int at = 0}) {
  HapticFeedback.selectionClick();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black,
    transitionDuration: AppMotion.short,
    pageBuilder: (context, _, _) => _LargePhotos(place: place, photos: photos, at: at),
    transitionBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
  );
}

class _LargePhotos extends StatefulWidget {
  const _LargePhotos({required this.place, required this.photos, required this.at});

  final PhotoPlace place;
  final List<PlacePhoto> photos;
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

  @override
  void initState() {
    super.initState();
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
    final photo = widget.photos[_at];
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
                  Text('${_at + 1} of ${widget.photos.length}', style: white.copyWith(fontWeight: FontWeight.w400)),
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
                itemCount: widget.photos.length,
                onPageChanged: (i) {
                  _zoom.value = Matrix4.identity();
                  setState(() => _at = i);
                },
                itemBuilder: (context, i) {
                  final picture = PlacePicture(
                    widget.place,
                    at: i,
                    fit: BoxFit.contain,
                    credit: false,
                    meanwhile: const Center(child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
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
              child: photo.by == null
                  ? null
                  : TextButton(
                      onPressed: photo.byLink == null
                          ? null
                          : () => unawaited(launchUrl(Uri.parse(photo.byLink!), mode: LaunchMode.externalApplication)),
                      child: Text(
                        'Photo: ${photo.by} on Google Maps',
                        maxLines: 1,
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
