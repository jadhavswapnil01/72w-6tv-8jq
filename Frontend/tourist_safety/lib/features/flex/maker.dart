// lib/features/flex/maker.dart
//
// What is being made: the story of some days, the photos that may stand in it, and what the person changed. The page only shows it.
import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Alignment, Offset, Rect, Size;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import 'director.dart';
import 'export.dart';
import 'map_layer.dart' show MapInk;
import 'maker_taste.dart';
import 'map_piece.dart';
import 'media.dart';
import 'photo_book.dart';
import 'photo_facts.dart';
import 'photo_finder.dart';
import 'photo_score.dart';
import 'small_eyes.dart';
import 'scene.dart';
import 'song.dart';
import 'telling.dart';
import 'template.dart';
import 'templates/map_ones.dart' show photosInTime, sungBeat;
import 'wish.dart';

enum MakerStage {
  /// Finding out what is allowed.
  starting,

  /// We may not see their photos yet: drawings stand in.
  asking,

  /// The files of these days are read.
  reading,

  /// The most promising ones are looked at.
  looking,

  /// Three ways to tell it are thought out ("The best").
  planning,
  ready,
}

class Maker extends ChangeNotifier {
  Maker(this._telling, {this._shape = SceneShape.story, this._moving = false}) : wish = null, _only = null, _pagesOf = null;

  /// A trip book: what it offers are its pages. They depend on the photos, so they are made again when more is known.
  Maker.book(this._telling, List<Template> Function(Maker m) this._pagesOf, {Wish? only})
    : wish = null,
      _only = only,
      _shape = SceneShape.page,
      _moving = false;

  /// Out of what they asked for in the chat.
  Maker.of(Telling telling, Wish this.wish)
    : _telling = telling.copyWith(title: wish.title, words: wish.words),
      _shape = wish.post ? SceneShape.post : SceneShape.story,
      _moving = wish.film,
      _length = wish.seconds,
      _only = null,
      _pagesOf = null;

  final Wish? wish;

  /// For a book: whose faces may be on it and what it should show.
  final Wish? _only;

  /// Whether a photo may be on it at all.
  bool may(PhotoFacts p) => (wish ?? _only)?.may(p) ?? true;
  final List<Template> Function(Maker m)? _pagesOf;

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

  double? _length;

  /// How many seconds a film lasts that can be of any length; null: as many as it needs.
  double? get length => _length;
  set length(double? v) {
    if (v == _length) return;
    _length = v;
    _tune();
    _changed(picks: true);
  }

  Song? _song;
  double? _songFrom;
  SongPart? _part;

  /// What a film is heard with; null: nothing.
  Song? get song => _song;
  SongPart? get songPart => _part;

  /// [from] is where they want it to begin; without it the best part is taken.
  void sing(Song? s, {double? from}) {
    _song = s;
    _songFrom = from;
    _tune();
    _changed(picks: true);
  }

  void _tune() {
    final long = _length ?? 15;
    _part = _songFrom == null ? _song?.best(long) : _song?.part(_songFrom!, long);
  }

  (String, Future<String>)? _cut;

  /// The piece of their song that goes with a film, as a file of its own. Made once.
  Future<String?> soundOf(Template t) async {
    final s = _song, part = _part, long = sceneOf(t).seconds;
    if (s == null || part == null || long <= 0) return null;
    final key = '${s.path} ${part.from} $long';
    if (_cut case (final k, final made) when k == key) {
      final path = await made;
      if (File(path).existsSync()) return path;
    }
    final made = FlexExport.sound(s.path, part.from, long);
    _cut = (key, made);
    try {
      return await made;
    } catch (_) {
      _cut = null;
      rethrow;
    }
  }

  MakerStage stage = MakerStage.starting;

  /// Something is made of what they asked for, and there is nothing to choose from yet.
  bool get working =>
      wish != null && (stage == MakerStage.starting || stage == MakerStage.reading || stage == MakerStage.looking || stage == MakerStage.planning);

  /// There are photos, but none that may be on it.
  bool get noneFits => wish != null && photos.isNotEmpty && !photos.any(wish!.may);

  /// ... because the part that finds faces is not on the phone yet (it comes by itself through Play services).
  bool get blind => photos.every((p) => p.seen?.faces == null);

  /// How far reading or looking got.
  int done = 0, of = 0;

  /// The good one that was looked at last, to be shown while they wait.
  PhotoFacts? glimpse;
  final _since = Stopwatch();

  /// How long looking will still take, by how long it took so far.
  Duration? get left => stage != MakerStage.looking || done < 6 || done >= of ? null : _since.elapsed * ((of - done) / done);

  /// They want to see it now.
  Completer<void> _enough = Completer();
  void enough() => _enough.isCompleted ? null : _enough.complete();

  List<PhotoFacts> photos = const [];

  /// Only those the person chose for the app may be seen (Android 14's "Select photos").
  bool someOnly = false;

  MapPiece? piece;

  /// The templates this trip can fill; after a wish those that show it best come first.
  late List<Template> offered =
      _pagesOf?.call(this) ??
      _taste.sorted([
        for (final t in templates)
          if (t.fits?.call(_telling) ?? true) t,
      ]);

  /// The first choice stands; the rest of the photos is still being looked at, and a book may get better ones.
  bool refining = false;

  /// The ways to tell it that were thought out, the best first.
  List<Cut> cuts = const [];

  /// Templates whose photos they mixed anew.
  final _loose = <String>{};
  bool _ownTitle = false, _ownWords = false;

  Cut? cutOf(Template t) => cuts.where((c) => c.style == t.id).firstOrNull;

  /// The trip as this template tells it: with its own title and line until they write one.
  Telling tellingOf(Template t) => switch (cutOf(t)) {
    null when _pagesOf != null => switch (_lines[t.id]) {
      null => t.tells ?? _telling,
      final said => (t.tells ?? _telling).copyWith(words: said),
    },
    null => _telling,
    final c => _telling.copyWith(title: _ownTitle || c.title.isEmpty ? null : c.title, words: _ownWords || c.words.isEmpty ? null : c.words),
  };

  /// Their own line on a page of a book.
  final _lines = <String, String>{};

  final _look = <String, int>{}, _mix = <String, int>{};
  final _own = <String, Map<int, PhotoFacts>>{};
  final _picks = <String, List<Pick?>>{};
  final _scenes = <String, Scene>{};
  final _images = <String, (ui.Image, int)>{};
  final _loading = <String>{};
  SceneAssets assets = SceneAssets.none;
  bool _closed = false;

  /// What they changed and used before.
  final _taste = MakerTaste.instance;

  Future<void> start() async {
    if (_pagesOf == null) map = _map();
    await _taste.known();
    if (_closed) return;
    final a = await Media.access();
    if (_closed) return;
    someOnly = !a.all && a.some;
    if (!a.all && !a.some) {
      stage = MakerStage.asking;
      if (_pagesOf != null) map = _bookMaps();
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

    final pace = wish?.pace ?? Pace.now;
    _enough = Completer();
    try {
      final own = [
        for (final p in photos)
          if (p.id < 0) p,
      ];
      var got = await PhotoBook.instance.read(_telling, onStep: step);
      if (_closed) return;
      photos = [...own, ...got];
      stage = MakerStage.looking;
      // Enough for a good first choice; the rest is looked at while they already see something. Who can wait gets a closer look.
      final (most, budget) = switch (pace) {
        // A book asks for photos of every day.
        Pace.now when _pagesOf != null => (90, const Duration(seconds: 9)),
        Pace.now => (36, const Duration(seconds: 6)),
        Pace.soon => (240, const Duration(seconds: 90)),
        Pace.best => (5000, null),
      };
      step(0, worthALook(got, most).length);
      _since
        ..reset()
        ..start();
      got = await PhotoBook.instance.look(
        got,
        most: most,
        budget: budget,
        onStep: step,
        onSeen: wish == null ? null : _glimpse,
        stop: () => _closed || _enough.isCompleted,
      );
      _since.stop();
      if (_closed) return;
      photos = [...own, ...got];
      if (pace == Pace.best) await _plan();
      if (_closed) return;
      _rank();
      stage = MakerStage.ready;
      _changed(picks: true);
      unawaited(_restOf(got));
    } catch (e) {
      debugPrint('[flex] photos: $e');
      if (_closed) return;
      _rank();
      stage = MakerStage.ready;
      _changed(picks: true);
    }
  }

  void _glimpse(PhotoFacts p) {
    if (wish!.may(p) && !paper(p) && !goods(p) && quality(p) > 0.5) glimpse = p;
  }

  Future<void> _plan() async {
    stage = MakerStage.planning;
    notifyListeners();
    final w = wish!;
    final got = await Future.any([
      Director.plan(w, _telling, photos, [
        for (final t in offered)
          if (w.film || !t.film || t.id == w.style) (t, slotsOf(t).length),
      ]),
      _enough.future.then((_) => const <Cut>[]),
    ]);
    if (!_closed) cuts = got;
  }

  /// The three they see first are those that show best what they asked for. Nobody has leafed through them yet.
  void _rank() {
    if (_pagesOf case final pages?) {
      _picks.clear();
      offered = pages(this);
      map = _bookMaps();
      return;
    }
    final w = wish;
    if (w == null) return;
    _picks.clear();
    double worth(Template t) {
      final cut = cuts.indexWhere((c) => c.style == t.id), slots = slotsOf(t);
      var r = (t.id == w.style ? 200.0 : 0.0) + (cut < 0 ? 0 : 100 - cut) + (w.film == t.film ? 10 : 0);
      if (slots.isEmpty) return r;
      var filled = 0;
      for (final (i, p) in picksOf(t).indexed) {
        if (p != null) {
          filled++;
          r += (fits(p.photo, slots[i]) + w.lean(p.photo)) / slots.length;
        } else if (!slots[i].optional) {
          r -= 0.5 / slots.length;
        }
      }
      // More of their days on it, as long as the photos are good.
      return r + math.min(filled, 5) * 0.07;
    }

    final all = {for (final t in offered) t: worth(t)};
    offered = [...offered]..sort((a, b) => all[b]!.compareTo(all[a]!));
    if (w.mood != null) {
      for (final t in offered) {
        _look.putIfAbsent(t.id, () => w.lookOf(t));
      }
    }
  }

  /// What was chosen stays as it is: a better known photo comes in with "Another mix" or where they choose themselves.
  Future<void> _restOf(List<PhotoFacts> all) async {
    refining = _pagesOf != null;
    final more = await PhotoBook.instance.look(all, most: refining ? 400 : 240, stop: () => _closed);
    if (_closed) return;
    photos = [
      for (final p in photos)
        if (p.id < 0) p,
      ...more,
    ];
    if (refining) {
      refining = false;
      _rank();
      _changed(picks: true);
    }
    unawaited(Director.count(_telling, more));
  }

  /// Done when its map is as good as it gets.
  Future<void> map = Future.value();

  /// The streets are still on their way; the drawing of the country stands in.
  bool mapComing = false;

  Future<void> _map() async {
    final views = [
      for (final t in offered)
        for (final s in const [SceneShape.story, SceneShape.post]) ?t.view?.call(_telling, s),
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
    if (!got.rough) _streets = whole.world;
    mapComing = false;
    _changed();
  }

  /// How far the streets of [piece] reach.
  Rect? _streets;

  Future<MapPiece> _pieceFor(MapView v) async => (_streets?.contains(v.world.topLeft) ?? false) && _streets!.contains(v.world.bottomRight)
      ? piece!
      : await MapPieces.instance.of(v).timeout(const Duration(seconds: 12), onTimeout: MapPieces.instance.country);

  final _pieces = <String, MapPiece>{};

  /// The maps of a book: of the whole way, and of the days that have no photo. Days in one town share a piece.
  Future<void> _bookMaps() async {
    piece ??= await MapPieces.instance.country();
    if (_closed) return;
    _changed();
    final open = <(MapView, List<String>)>[];
    for (final t in offered) {
      final v = _pieces.containsKey(t.id) ? null : t.view?.call(tellingOf(t), _shape);
      if (v == null || v.km > MapPieces.farKm) continue;
      final near = open.indexWhere((o) => MapPieces.together([o.$1, v]).km <= 25);
      near < 0 ? open.add((v, [t.id])) : open[near] = (MapPieces.together([open[near].$1, v]), [...open[near].$2, t.id]);
    }
    for (final (v, ids) in open) {
      mapComing = true;
      final got = await MapPieces.instance.of(v);
      if (_closed) return;
      for (final id in ids) {
        _pieces[id] = got;
      }
      _changed();
    }
    if (!mapComing) return;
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
    final eyes = await SmallEyes.instance.open(),
        seen = await Future.wait([
          for (final p in out) PhotoBook.lookAt(p, eyes: eyes).then((s) => s == null ? p : p.copyWith(seen: s)).catchError((Object e) => p),
        ]);
    final known = placed(seen, _telling);
    photos = [
      ...known,
      for (final p in photos)
        if (!known.any((k) => k.id == p.id)) p,
    ];
    if (stage == MakerStage.asking) stage = MakerStage.ready;
    if (_pagesOf != null) _rank();
    _changed(picks: true);
    return known;
  }

  /// Where the photo of a place in a template belongs, when that is known.
  Halt? haltOf(Template t, int slot) {
    final id = slotsOf(t)[slot].item;
    return _telling.halts.where((h) => id == null ? _telling.halts.length == 1 : h.item == id).firstOrNull;
  }

  bool canMap(Template t, int slot) => (haltOf(t, slot)?.placed ?? false) || _telling.halts.any((h) => h.placed);

  /// Our own map as a picture, for a place without a photo: of that place, else of the whole way.
  Future<PhotoFacts?> mapFor(Template t, int slot) async {
    final halt = haltOf(t, slot), look = t.looks[lookOf(t)], told = halt?.placed ?? false ? _telling.only(halt!) : _telling;
    // In the size and shape it has in the picture, so that the names are as large as on any other map.
    final scene = _build(t, probe: slot), whole = scene.shape.whole;
    final place = [
      for (final l in scene.layers)
        for (final (p, shift) in l.photos)
          if (p.image == 'probe') p.box.shift(shift),
    ].firstOrNull;
    final wide = slotsOf(t)[slot].shape, size = place?.size ?? Size(520, 520 / wide);
    final box = Alignment.center.inscribe(Size(size.width.clamp(300, 1080), size.height.clamp(300, 1920)), Offset.zero & SceneShape.story.size);
    // What a template lays over its photos (a sign in the middle, a title below) lies nearer to the middle or the lower edge.
    final corner = Alignment(
      place != null && place.center.dx > whole.center.dx + 1 ? 1 : -1,
      place != null && place.center.dy > whole.center.dy + 1 ? 1 : -1,
    );
    final view = Sheet.viewOf(told, box.size, room: (Offset.zero & box.size).deflate(20));
    if (view == null) return null;
    final s = Sheet(shape: SceneShape.story, telling: told, look: look, at: 0, piece: await _pieceFor(view));
    final ink = look.ground.computeLuminance() < 0.2 ? MapInk.night : MapInk.paper;
    final map = s.map(box, ink, room: box.deflate(20), places: true);
    if (map == null) return null;
    final path = await FlexExport.picture(
      s.scene([map, s.credit(ink.name, ink.ground, at: corner, within: box.deflate(18))]),
      const {},
      part: box,
      scale: 1600 / box.longestSide,
    );
    return PhotoFacts(
      id: -(path.hashCode.abs() + 1),
      uri: Uri.file(path).toString(),
      taken: _telling.from ?? DateTime.now(),
      width: box.width.round(),
      height: box.height.round(),
      origin: Origin.made,
    );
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

  List<Slot> slotsOf(Template t) {
    final all = t.slots(_telling, _shape);
    final long = _length;
    if (t.id != 'beat' || long == null) return all;
    final most = photos.isEmpty ? all.length : math.min(all.length, photos.length), part = _part;
    final beat = part == null ? 0.6 : sungBeat(part.beat, long, most);
    return all.take(photosInTime(long, most: most, beat: beat, sung: part != null)).toList();
  }

  List<Pick?> picksOf(Template t) => _picks[_key(t)] ??= _choose(t);

  List<Pick?> _choose(Template t) {
    final slots = slotsOf(t), w = wish ?? _only, own = _own[t.id] ?? const <int, PhotoFacts>{}, inOrder = t.id == 'beat';
    if (photos.isEmpty) return List.filled(slots.length, null);
    final told = _loose.contains(t.id) ? const <PhotoFacts>[] : cutOf(t)?.photos ?? const <PhotoFacts>[], ids = {for (final p in told) p.id};
    final got = choose(
      slots,
      t.from == null && w == null ? photos : [...photos.where((p) => may(p) && (t.from?.call(p) ?? true))],
      // A film shows them in the order that was thought out; elsewhere each takes the place it fits best.
      keep: {
        if (inOrder)
          for (final (i, p) in told.take(slots.length).indexed)
            if (!own.values.any((o) => o.id == p.id)) i: p,
        ...own,
      },
      inOrder: inOrder,
      shuffle: _mix[t.id] ?? 0,
      lean: (p) => _taste.lean(p) + (w?.lean(p) ?? 0) + (ids.contains(p.id) ? 0.5 : 0),
    );
    if (inOrder && told.isNotEmpty) {
      for (var i = 0; i < got.length; i++) {
        if (!own.containsKey(i)) got[i] = i < told.length && got[i] != null ? Pick(got[i]!.photo, const ['Fits the story']) : null;
      }
    }
    return got;
  }

  /// A book has one for all its pages, also for those that come in later.
  int lookOf(Template t) => (_pagesOf == null ? _look[t.id] ?? _taste.lookOf(t.id) ?? 0 : _look[''] ?? 0) % t.looks.length;

  void setLook(Template t, int i) {
    _look[t.id] = i;
    _changed();
  }

  /// The same colours on every page of a book.
  void setLooks(int i) {
    _look[''] = i;
    _changed();
  }

  /// Their own line on one page of a book.
  void sayOn(Template t, String words) {
    words.isEmpty ? _lines.remove(t.id) : _lines[t.id] = words;
    _changed();
  }

  /// What they changed in a book, to go on with it another day.
  Map<String, Object?> get changes => {
    'look': offered.isEmpty ? 0 : lookOf(offered.first),
    if (_ownTitle) 'title': _telling.title,
    'lines': {..._lines},
    'photos': {
      for (final MapEntry(key: id, value: own) in _own.entries)
        if ({for (final MapEntry(key: i, value: p) in own.entries) '$i': p.id} case final chosen when chosen.isNotEmpty) id: chosen,
    },
    // Not of the trip: from elsewhere in the gallery, free ones, maps.
    'added': [
      for (final p in {for (final own in _own.values) ...own.values})
        if (p.id < 0) p.toJson(),
    ],
  };

  void restore(Map<String, Object?> j, {List<PhotoFacts> added = const []}) {
    if (j['title'] case final String title) say(title: title);
    for (final MapEntry(:key, :value) in (j['lines'] as Map? ?? const {}).entries) {
      _lines['$key'] = '$value';
    }
    final by = {for (final p in added.followedBy(photos)) p.id: p};
    for (final MapEntry(:key, :value) in (j['photos'] as Map? ?? const {}).entries) {
      for (final MapEntry(key: i, value: id) in (value as Map).entries) {
        // It may be gone from the phone.
        if (by[id] case final p?) (_own['$key'] ??= {})[int.parse('$i')] = p;
      }
    }
    setLooks((j['look'] as num?)?.toInt() ?? 0);
    _changed(picks: true);
  }

  /// Other photos for this template, except those they chose themselves.
  void remix(Template t) {
    if (cutOf(t) != null) _loose.add(t.id);
    _mix[t.id] = (_mix[t.id] ?? 0) + 1;
    _picks.remove(_key(t));
    _changed();
  }

  /// Their own choice for a place; null lets Saarthi choose again.
  void put(Template t, int slot, PhotoFacts? p) {
    if ((p, picksOf(t).elementAtOrNull(slot)?.photo) case (final into?, final out?)) _taste.swapped(out, into);
    final own = _own.putIfAbsent(t.id, () => {});
    // The photo that stood somewhere else moves here instead of standing twice.
    own.removeWhere((_, o) => o.id == p?.id);
    p == null ? own.remove(slot) : own[slot] = p;
    _picks.removeWhere((k, _) => k.startsWith('${t.id} '));
    _changed();
  }

  void say({String? words, String? title}) {
    _ownWords |= words != null;
    _ownTitle |= title != null;
    _telling = _telling.copyWith(words: words, title: title);
    _changed();
  }

  void _changed({bool picks = false}) {
    if (picks) _picks.clear();
    _scenes.clear();
    if (!_closed) notifyListeners();
  }

  Scene sceneOf(Template t) => _scenes[_key(t)] ??= _build(t);

  /// [probe]: a slot whose place in the picture is looked for.
  Scene _build(Template t, {int? probe}) {
    final slots = slotsOf(t), i = lookOf(t), telling = tellingOf(t);
    return t.build(
      Sheet(
        shape: _shape,
        telling: telling,
        look: t.looks[i],
        at: i,
        piece: _pieces[t.id] ?? piece,
        film: moves(t),
        song: moves(t) ? _part : null,
        length: t.film ? _length : null,
        photos: [
          for (final (k, p) in picksOf(t).indexed)
            if (k == probe)
              Placed('probe', shape: slots[k].shape)
            else if (p == null)
              null
            else
              Placed(
                '${p.photo.id}',
                focus: p.photo.focus,
                caption: captionOf(p.photo, _telling),
                item: p.photo.item ?? slots[k].item,
                town: p.photo.town,
                shape: p.photo.shape,
              ),
        ],
      ),
    );
  }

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

  Future<String> film(Template t, {void Function(double)? onPart, bool Function()? stop}) async {
    final s = sceneOf(t), music = await soundOf(t);
    return FlexExport.film(s, _used(t), music: music, onPart: onPart, stop: stop);
  }

  /// The book of these [pages] as a PDF.
  Future<String> pdf(List<Template> pages, {void Function(int done)? onPage, bool Function()? stop}) =>
      FlexExport.book([for (final t in pages) () => (sceneOf(t), _used(t))], onPage: onPage, stop: stop);

  /// Saved or shared, all of [made] as one thing.
  Future<void> went(List<Template> made) async {
    final on = [for (final t in made) ...picksOf(t).nonNulls], items = {for (final p in on) ?p.photo.item};
    await PhotoBook.instance.usedNow({
      for (final p in on)
        if (p.photo.id > 0) p.photo.id,
    });
    await _taste.made(
      _pagesOf == null ? made.first : null,
      lookOf(made.first),
      _telling.halts.where((h) => h.item != null && items.contains(h.item)),
    );
  }

  /// Others that could stand in a place, the best first.
  List<PhotoFacts> othersFor(Template t, int slot) {
    final s = slotsOf(t)[slot];
    final may = mayUse(photos).toSet(), from = t.from;
    double worth(PhotoFacts p) => fits(p, s) + (from == null || from(p) ? 1 : 0);
    return [
      ...may.toList()..sort((a, b) => worth(b).compareTo(worth(a))),
      for (final p in photos)
        if (!may.contains(p) && p.origin != Origin.made) p,
    ];
  }

  /// Nobody looks at it for now: its pictures go, everything else stays.
  void rest() {
    final old = [for (final i in _images.values) i.$1];
    _images.clear();
    _hand();
    _drop(old);
  }

  @override
  void dispose() {
    _closed = true;
    enough();
    _drop([for (final i in _images.values) i.$1]);
    super.dispose();
  }
}
