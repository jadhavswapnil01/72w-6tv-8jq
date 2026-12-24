// lib/features/flex/maker.dart
//
// What is being made: the story of some days, the photos that may stand in it, and what the person changed. The page only shows it.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import 'export.dart';
import 'map_piece.dart';
import 'media.dart';
import 'photo_book.dart';
import 'photo_facts.dart';
import 'photo_finder.dart';
import 'photo_score.dart';
import 'scene.dart';
import 'telling.dart';
import 'template.dart';

enum MakerStage {
  /// Finding out what is allowed.
  starting,

  /// We may not see their photos yet: drawings stand in.
  asking,

  /// The files of these days are read.
  reading,

  /// The most promising ones are looked at.
  looking,
  ready,
}

class Maker extends ChangeNotifier {
  Maker(this._telling, {this._shape = SceneShape.story, this._moving = false});

  Telling _telling;
  Telling get telling => _telling;

  SceneShape _shape;
  SceneShape get shape => _shape;
  set shape(SceneShape v) {
    if (v == _shape) return;
    _shape = v;
    _changed(picks: true);
  }

  bool _moving;

  /// As a film, where the template can also stand still.
  bool get moving => _moving;
  set moving(bool v) {
    if (v == _moving) return;
    _moving = v;
    _changed();
  }

  MakerStage stage = MakerStage.starting;

  /// How far reading or looking got.
  int done = 0, of = 0;

  List<PhotoFacts> photos = const [];

  /// Only those the person chose for the app may be seen (Android 14's "Select photos").
  bool someOnly = false;

  MapPiece? piece;

  /// The templates this trip can fill.
  late final List<Template> offered = [
    for (final t in templates)
      if (t.fits?.call(_telling) ?? true) t,
  ];

  final _look = <String, int>{}, _mix = <String, int>{};
  final _own = <String, Map<int, PhotoFacts>>{};
  final _picks = <String, List<Pick?>>{};
  final _scenes = <String, Scene>{};
  final _images = <String, (ui.Image, int)>{};
  final _loading = <String>{};
  SceneAssets assets = SceneAssets.none;
  bool _closed = false;

  Future<void> start() async {
    map = _map();
    final a = await Media.access();
    if (_closed) return;
    someOnly = !a.all && a.some;
    if (!a.all && !a.some) {
      stage = MakerStage.asking;
      notifyListeners();
      return;
    }
    await _read();
  }

  /// Asks for the photos. False when they said no; then their own choice from the gallery still works.
  Future<bool> allow() async {
    final got = await [Permission.photos, Permission.videos, Permission.accessMediaLocation].request();
    if (kDebugMode) debugPrint('[flex] asked: $got');
    var a = await Media.access();
    if (!a.all && !a.some) {
      // Up to Android 12 it is one permission for all files.
      await Permission.storage.request();
      a = await Media.access();
    }
    if (_closed || (!a.all && !a.some)) return false;
    someOnly = !a.all;
    await _read();
    return true;
  }

  Future<void> _read() async {
    stage = MakerStage.reading;
    done = of = 0;
    notifyListeners();
    void step(int d, int n) {
      done = d;
      of = n;
      if (!_closed) notifyListeners();
    }

    try {
      final own = [
        for (final p in photos)
          if (p.id < 0) p,
      ];
      var got = await PhotoBook.instance.read(_telling, onStep: step);
      if (_closed) return;
      photos = [...own, ...got];
      stage = MakerStage.looking;
      step(0, math.min(36, worthALook(got, 36).length));
      // Enough for a good first choice; the rest is looked at while they already see something.
      got = await PhotoBook.instance.look(got, most: 36, budget: const Duration(seconds: 6), onStep: step, stop: () => _closed);
      if (_closed) return;
      photos = [...own, ...got];
      stage = MakerStage.ready;
      _changed(picks: true);
      unawaited(_restOf(got));
    } catch (e) {
      debugPrint('[flex] photos: $e');
      if (_closed) return;
      stage = MakerStage.ready;
      _changed(picks: true);
    }
  }

  /// What was chosen stays as it is: a better known photo comes in with "Another mix" or where they choose themselves.
  Future<void> _restOf(List<PhotoFacts> all) async {
    final more = await PhotoBook.instance.look(all, most: 240, stop: () => _closed);
    if (_closed) return;
    photos = [
      for (final p in photos)
        if (p.id < 0) p,
      ...more,
    ];
  }

  /// Done when its map is as good as it gets.
  Future<void> map = Future.value();

  /// The streets are still on their way; the drawing of the country stands in.
  bool mapComing = false;

  Future<void> _map() async {
    final views = [
      for (final t in offered)
        for (final s in SceneShape.values) ?t.view?.call(_telling, s),
    ];
    if (views.isEmpty) return;
    final whole = MapPieces.together(views);
    // The country is on the phone: it stands there at once, the streets follow.
    piece = await MapPieces.instance.country();
    if (_closed) return;
    mapComing = whole.km <= MapPieces.farKm;
    _changed();
    if (!mapComing) return;
    final got = await MapPieces.instance.of(whole);
    if (_closed) return;
    piece = got;
    mapComing = false;
    _changed();
  }

  /// Photos they pick themselves; needs no permission at all.
  Future<List<PhotoFacts>> pick({int most = 20}) async {
    final files = most == 1 ? [?await ImagePicker().pickImage(source: ImageSource.gallery)] : await ImagePicker().pickMultiImage(limit: most);
    final out = <PhotoFacts>[];
    for (final f in files) {
      final uri = Uri.file(f.path).toString();
      Map<String, Object?> facts = const {};
      try {
        facts = await Media.facts(uri);
      } catch (e) {
        debugPrint('[flex] picked: $e');
      }
      final bytes = await f.length(), size = await _sizeOf(uri);
      out.add(
        PhotoFacts.read({
          'id': -(f.path.hashCode.abs() + 1),
          'uri': uri,
          'taken': _telling.from?.millisecondsSinceEpoch ?? DateTime.now().millisecondsSinceEpoch,
          'width': size?.width.toInt(),
          'height': size?.height.toInt(),
          'bytes': bytes,
          'folder': 'dcim/',
          'liked': true,
        }, {...facts}..remove('turn')),
      );
    }
    if (out.isEmpty || _closed) return const [];
    final seen = await Future.wait([
      for (final p in out) Media.look(p.uri).then((s) => s == null ? p : p.copyWith(seen: Seen.fromJson(s))).catchError((Object e) => p),
    ]);
    final known = placed(seen, _telling);
    photos = [
      ...known,
      for (final p in photos)
        if (!known.any((k) => k.id == p.id)) p,
    ];
    if (stage == MakerStage.asking) stage = MakerStage.ready;
    _changed(picks: true);
    return known;
  }

  /// Upright size, without reading the whole picture into the memory twice.
  Future<ui.Size?> _sizeOf(String uri) async {
    final small = await Media.picture(uri, side: 200).catchError((Object e) => null);
    if (small == null) return null;
    final d = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(small));
    final size = ui.Size(d.width * 20.0, d.height * 20.0);
    d.dispose();
    return size;
  }

  // What stands where ------------------------------------------------------------------------------------------------------------------

  String _key(Template t) => '${t.id} ${_shape.name}';

  bool moves(Template t) => t.film || _moving;

  List<Slot> slotsOf(Template t) => t.slots(_telling, _shape);

  List<Pick?> picksOf(Template t) => _picks[_key(t)] ??= photos.isEmpty
      ? List.filled(slotsOf(t).length, null)
      : choose(slotsOf(t), photos, keep: _own[t.id] ?? const {}, inOrder: t.id == 'beat', shuffle: _mix[t.id] ?? 0);

  int lookOf(Template t) => (_look[t.id] ?? 0) % t.looks.length;

  void setLook(Template t, int i) {
    _look[t.id] = i;
    _changed();
  }

  /// Other photos for this template, except those they chose themselves.
  void remix(Template t) {
    _mix[t.id] = (_mix[t.id] ?? 0) + 1;
    _picks.remove(_key(t));
    _changed();
  }

  /// Their own choice for a place; null lets Saarthi choose again.
  void put(Template t, int slot, PhotoFacts? p) {
    final own = _own.putIfAbsent(t.id, () => {});
    // The photo that stood somewhere else moves here instead of standing twice.
    own.removeWhere((_, o) => o.id == p?.id);
    p == null ? own.remove(slot) : own[slot] = p;
    _picks.removeWhere((k, _) => k.startsWith('${t.id} '));
    _changed();
  }

  void say({String? words, String? title}) {
    _telling = _telling.copyWith(words: words, title: title);
    _changed();
  }

  void _changed({bool picks = false}) {
    if (picks) _picks.clear();
    _scenes.clear();
    if (!_closed) notifyListeners();
  }

  Scene sceneOf(Template t) => _scenes[_key(t)] ??= () {
    final slots = slotsOf(t), i = lookOf(t);
    return t.build(
      Sheet(
        shape: _shape,
        telling: _telling,
        look: t.looks[i],
        at: i,
        piece: piece,
        film: moves(t),
        photos: [
          for (final (k, p) in picksOf(t).indexed)
            if (p == null)
              null
            else
              Placed('${p.photo.id}', focus: p.photo.focus, caption: captionOf(p.photo, _telling), item: p.photo.item ?? slots[k].item),
        ],
      ),
    );
  }();

  // Pictures for the preview -----------------------------------------------------------------------------------------------------------

  static const _large = 900, _small = 360;

  /// Reads the photos of the template in front in the size of a screen, those of the others small, and lets go of what is not shown.
  void show(Template now, Iterable<Template> near) {
    Map<int, PhotoFacts> of(Iterable<Template> ts) => {
      for (final t in ts)
        for (final p in picksOf(t))
          if (p != null) p.photo.id: p.photo,
    };
    final front = of([now]), others = of(near);
    void want(PhotoFacts f, int side) {
      final name = '${f.id}';
      if ((_images[name]?.$2 ?? 0) < side && _loading.add('$name $side')) unawaited(_load(f, name, side));
    }

    for (final f in others.values) {
      want(f, _small);
    }
    for (final f in front.values) {
      want(f, _large);
    }
    final large = [
      for (final MapEntry(key: k, value: v) in _images.entries)
        if (v.$2 == _large && !front.containsKey(int.parse(k))) k,
    ];
    final idle = [
      for (final MapEntry(key: k, value: v) in _images.entries)
        if (v.$2 == _small && !front.containsKey(int.parse(k)) && !others.containsKey(int.parse(k))) k,
    ];
    final gone = [...large.take(math.max(0, large.length - 10)), ...idle.take(math.max(0, idle.length - 40))];
    if (gone.isEmpty) return;
    final old = [for (final k in gone) ?_images.remove(k)];
    _hand();
    _drop([for (final o in old) o.$1]);
  }

  void _hand() => assets = SceneAssets({for (final MapEntry(key: k, value: v) in _images.entries) k: v.$1});

  /// Only when the next frames have been drawn without them.
  static void _drop(List<ui.Image> images) => unawaited(
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      for (final i in images) {
        i.dispose();
      }
    }),
  );

  Future<void> _load(PhotoFacts f, String name, int side) async {
    try {
      final bytes = await Media.picture(f.uri, side: side, film: f.film, at: f.length ~/ 3);
      if (bytes == null || _closed) return;
      final codec = await ui.instantiateImageCodec(bytes), image = (await codec.getNextFrame()).image;
      codec.dispose();
      final had = _images[name];
      if (_closed || (had?.$2 ?? 0) >= side) return image.dispose();
      _images[name] = (image, side);
      _hand();
      if (had != null) _drop([had.$1]);
      notifyListeners();
    } catch (e) {
      debugPrint('[flex] show: $e');
    } finally {
      _loading.remove('$name $side');
    }
  }

  final _thumbs = <int, Future<Uint8List?>>{};

  /// A small one for choosing from.
  Future<Uint8List?> thumb(PhotoFacts f) =>
      _thumbs[f.id] ??= Media.picture(f.uri, side: 300, film: f.film, at: f.length ~/ 3).catchError((Object e) => null);

  // Out ---------------------------------------------------------------------------------------------------------------------------------

  Map<String, PhotoFacts> _used(Template t) => {
    for (final p in picksOf(t))
      if (p != null) '${p.photo.id}': p.photo,
  };

  Future<String> picture(Template t) => FlexExport.picture(sceneOf(t), _used(t));

  Future<String> film(Template t, {String? music, void Function(double)? onPart, bool Function()? stop}) =>
      FlexExport.film(sceneOf(t), _used(t), music: music, onPart: onPart, stop: stop);

  Future<void> went(Template t) => PhotoBook.instance.usedNow([
    for (final p in picksOf(t))
      if (p != null && p.photo.id > 0) p.photo.id,
  ]);

  /// Others that could stand in a place, the best first.
  List<PhotoFacts> othersFor(Template t, int slot) {
    final s = slotsOf(t)[slot];
    final may = mayUse(photos).toSet();
    return [
      ...may.toList()..sort((a, b) => fits(b, s).compareTo(fits(a, s))),
      for (final p in photos)
        if (!may.contains(p) && p.origin != Origin.made) p,
    ];
  }

  @override
  void dispose() {
    _closed = true;
    _drop([for (final i in _images.values) i.$1]);
    super.dispose();
  }
}
