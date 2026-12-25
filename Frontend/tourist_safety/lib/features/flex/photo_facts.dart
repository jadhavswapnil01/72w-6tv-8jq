// lib/features/flex/photo_facts.dart
//
// What is known about one photo or video of a trip: what its file says, where on the trip it belongs, and what the phone saw on it.
// It stays on the phone. "Not known" is an answer: nothing here is guessed without being marked so.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Alignment, Color;

/// How a photo's place is known.
enum PlaceBy {
  /// The camera wrote it down.
  measured,

  /// From where the trip was at that minute.
  workedOut,
  unknown,
}

/// Where a file came from, by the folder it lies in.
enum Origin { camera, received, screenshot, made, other }

/// What a photo can be of, as far as a choice depends on it (small_eyes.dart).
enum Kind {
  view,
  water,
  waterfall,
  sunset,
  monument,
  temple,
  street,
  market,
  flower,
  food,
  drink,
  people,
  crowd,
  train,
  road,
  boat,
  animal,
  room,
  night,
  paper,
  sign,
  screen,
  craft,
}

/// A face on a photo, as parts of its width and height. Whose it is nobody asks.
@immutable
class Face {
  const Face(this.left, this.top, this.right, this.bottom, {this.smile, this.eyes, this.turned = 0});

  factory Face.fromJson(List v) {
    double at(int i) => (v[i] as num).toDouble();
    double? sure(int i) => at(i) < 0 ? null : at(i);
    return Face(at(0), at(1), at(2), at(3), smile: sure(4), eyes: sure(5), turned: at(6));
  }

  final double left, top, right, bottom;

  /// From 0 to 1; null when it cannot be told, for example from the side.
  final double? smile, eyes;

  /// To the side, in degrees.
  final double turned;

  double get height => bottom - top;
  List<double> toJson() => [left, top, right, bottom, smile ?? -1, eyes ?? -1, turned];
}

/// What the phone saw on it.
@immutable
class Seen {
  const Seen({
    this.sharp = 0,
    this.bright = 0.5,
    this.contrast = 0.5,
    this.dark = 0,
    this.burnt = 0,
    this.colour = 0.4,
    this.warm = 0,
    this.tint = 0x808080,
    this.busy = const [0.5, 0.5, 0.5],
    this.hash = '',
    this.faces,
    this.labels,
    this.kinds,
    this.like,
  });

  factory Seen.fromJson(Map<String, Object?> j) {
    double n(String k, [double or = 0]) => (j[k] as num?)?.toDouble() ?? or;
    return Seen(
      sharp: n('sharp'),
      bright: n('bright', 0.5),
      contrast: n('contrast', 0.5),
      dark: n('dark'),
      burnt: n('burnt'),
      colour: n('colour', 0.4),
      warm: n('warm'),
      tint: (j['tint'] as num?)?.toInt() ?? 0x808080,
      busy: [
        for (final b in j['busy'] as List? ?? const [0.5, 0.5, 0.5]) (b as num).toDouble(),
      ],
      hash: j['hash'] as String? ?? '',
      faces: j['faces'] == null ? null : [for (final f in j['faces']! as List) Face.fromJson(f as List)],
      labels: j['labels'] == null ? null : {for (final e in (j['labels']! as Map).entries) '${e.key}': (e.value as num).toDouble()},
      kinds: j['kinds'] == null
          ? null
          : {
              for (final e in (j['kinds']! as Map).entries)
                if (Kind.values.asNameMap()['${e.key}'] case final k?) k: (e.value as num).toDouble(),
            },
      like: switch (j['like']) {
        final String s => base64.decode(s).buffer.asInt8List(),
        final Float32List v => Int8List.fromList([for (final x in v) (x * 254).round().clamp(-127, 127)]),
        _ => null,
      },
    );
  }

  /// Below about 2 it is blurred, from 6 crisp; the clearest parts count.
  final double sharp;

  /// From 0 to 1: light, difference of light and dark, parts that are pure black or pure white, how colourful.
  final double bright, contrast, dark, burnt, colour;

  /// From -1 (blue) to 1 (golden).
  final double warm;
  final int tint;

  /// How much goes on in the upper, middle and lower third.
  final List<double> busy;

  /// Near-twins differ in few of its 64 bits.
  final String hash;

  /// Null while the model for it is not on the phone.
  final List<Face>? faces;
  final Map<String, double>? labels;

  /// What it is of, surest parts only. Null until the small model has looked.
  final Map<Kind, double>? kinds;

  /// Its place among all pictures: photos of the same thing lie close together ([alike]).
  final Int8List? like;

  bool get whole => faces != null && labels != null;

  Seen of(Map<Kind, double> all) => Seen(
    sharp: sharp,
    bright: bright,
    contrast: contrast,
    dark: dark,
    burnt: burnt,
    colour: colour,
    warm: warm,
    tint: tint,
    busy: busy,
    hash: hash,
    faces: faces,
    labels: labels,
    kinds: {
      for (final MapEntry(key: k, value: v) in all.entries)
        if (v >= 0.02) k: (v * 100).round() / 100,
    },
    like: like,
  );
  Color get color => Color(0xFF000000 | tint);

  Map<String, Object?> toJson() => {
    'sharp': sharp,
    'bright': bright,
    'contrast': contrast,
    'dark': dark,
    'burnt': burnt,
    'colour': colour,
    'warm': warm,
    'tint': tint,
    'busy': busy,
    'hash': hash,
    if (faces case final f?) 'faces': [for (final x in f) x.toJson()],
    'labels': ?labels,
    if (kinds case final k?) 'kinds': {for (final e in k.entries) e.key.name: e.value},
    if (like case final l?) 'like': base64.encode(l.buffer.asUint8List(l.offsetInBytes, l.length)),
  };
}

/// From 0 (nothing in common) to 1 (the same picture); null when one of them was not looked at.
double? alike(Seen? a, Seen? b) {
  final x = a?.like, y = b?.like;
  if (x == null || y == null || x.length != y.length) return null;
  var (s, m, n) = (0, 0, 0);
  for (var i = 0; i < x.length; i++) {
    s += x[i] * y[i];
    m += x[i] * x[i];
    n += y[i] * y[i];
  }
  return m == 0 || n == 0 ? null : s / math.sqrt(m * n);
}

@immutable
class PhotoFacts {
  const PhotoFacts({
    required this.id,
    required this.uri,
    required this.taken,
    this.film = false,
    this.changed = 0,
    this.width = 0,
    this.height = 0,
    this.bytes = 0,
    this.length = Duration.zero,
    this.fps,
    this.sound = false,
    this.lat,
    this.lng,
    this.metresOff,
    this.heading,
    this.placeBy = PlaceBy.unknown,
    this.camera,
    this.lens,
    this.focal,
    this.aperture,
    this.shutter,
    this.iso,
    this.flash = false,
    this.hdr = false,
    this.panorama = false,
    this.front = false,
    this.burst,
    this.edited = false,
    this.liked = false,
    this.origin = Origin.other,
    this.clockOff = Duration.zero,
    this.item,
    this.town,
    this.seen,
    this.used = 0,
    this.stock,
  });

  /// From the phone's list of files and from the file itself (Media.list and Media.facts).
  factory PhotoFacts.read(Map<String, Object?> listed, Map<String, Object?> file) {
    double? n(String k) => (file[k] as num?)?.toDouble();
    int of(String k) => (listed[k] as num?)?.toInt() ?? 0;
    final film = listed['film'] == true;
    final folder = '${listed['folder'] ?? ''}'.toLowerCase(), name = '${listed['name'] ?? ''}'.toLowerCase();
    // A file that lies on its side says so by its turn: 5 to 8 in a photo, 90 or 270 degrees in a video.
    final lying = film ? (n('degrees') ?? 0) % 180 != 0 : (n('turn') ?? 1) >= 5 || (file['turn'] == null && of('turn') % 180 != 0);
    final w = film ? n('width')?.toInt() ?? of('width') : of('width'), h = film ? n('height')?.toInt() ?? of('height') : of('height');
    final soft = '${file['software'] ?? ''}'.toLowerCase();
    return PhotoFacts(
      id: of('id'),
      uri: '${listed['uri']}',
      taken: _time(file['time'] as String?) ?? DateTime.fromMillisecondsSinceEpoch(of('taken') > 0 ? of('taken') : of('added')),
      film: film,
      changed: of('changed'),
      width: lying ? h : w,
      height: lying ? w : h,
      bytes: of('bytes'),
      length: Duration(milliseconds: n('ms')?.toInt() ?? of('ms')),
      fps: n('fps'),
      sound: file['sound'] == true,
      lat: n('lat'),
      lng: n('lng'),
      metresOff: n('off'),
      heading: n('heading'),
      placeBy: n('lat') != null ? PlaceBy.measured : PlaceBy.unknown,
      camera: file['camera'] as String?,
      lens: file['lens'] as String?,
      focal: n('focal35') ?? n('focal'),
      aperture: n('aperture'),
      shutter: n('shutter'),
      iso: n('iso')?.toInt(),
      flash: ((n('flash') ?? 0).toInt() & 1) == 1,
      hdr: file['hdr'] == true,
      panorama: file['pano'] == true || (w > 0 && h > 0 && (w / h > 2.4 || h / w > 2.4) && !film),
      front: '${file['lens'] ?? ''}'.toLowerCase().contains('front'),
      burst: file['burst'] as String?,
      edited: name.contains('edited') || RegExp('snapseed|lightroom|photoshop|picsart|canva|vsco|remini').hasMatch(soft),
      liked: listed['liked'] == true,
      origin: switch (folder) {
        _ when folder.contains('screenshot') || name.startsWith('screenshot') || name.startsWith('screen_rec') => Origin.screenshot,
        _ when folder.contains('pictures/saarthi') || folder.contains('movies/saarthi') => Origin.made,
        _ when RegExp('whatsapp|telegram|instagram|snapchat|download|bluetooth|quick share|nearby').hasMatch(folder) => Origin.received,
        _ when folder.contains('dcim') || folder.contains('camera') || file['camera'] != null => Origin.camera,
        _ => Origin.other,
      },
    );
  }

  factory PhotoFacts.fromJson(Map<String, Object?> j) {
    double? n(String k) => (j[k] as num?)?.toDouble();
    int of(String k) => (j[k] as num?)?.toInt() ?? 0;
    return PhotoFacts(
      id: of('id'),
      uri: '${j['uri']}',
      taken: DateTime.parse('${j['taken']}'),
      film: j['film'] == true,
      changed: of('changed'),
      width: of('w'),
      height: of('h'),
      bytes: of('bytes'),
      length: Duration(milliseconds: of('ms')),
      fps: n('fps'),
      sound: j['sound'] == true,
      lat: n('lat'),
      lng: n('lng'),
      metresOff: n('off'),
      heading: n('heading'),
      placeBy: PlaceBy.values.asNameMap()[j['placeBy']] ?? PlaceBy.unknown,
      camera: j['camera'] as String?,
      lens: j['lens'] as String?,
      focal: n('focal'),
      aperture: n('aperture'),
      shutter: n('shutter'),
      iso: n('iso')?.toInt(),
      flash: j['flash'] == true,
      hdr: j['hdr'] == true,
      panorama: j['pano'] == true,
      front: j['front'] == true,
      burst: j['burst'] as String?,
      edited: j['edited'] == true,
      liked: j['liked'] == true,
      origin: Origin.values.asNameMap()[j['origin']] ?? Origin.other,
      stock: j['stock'] as String?,
    );
  }

  /// "2026:10:12 10:15:33", the time at the place, as every camera writes it.
  static DateTime? _time(String? s) {
    final m = RegExp(r'^(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)').firstMatch(s ?? '');
    if (m == null || m[1] == '0000') return null;
    return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!), int.parse(m[6]!));
  }

  /// The file's own, for what the book keeps of it. Where it belongs and what was seen are kept beside it.
  Map<String, Object?> toJson() => {
    'id': id,
    'uri': uri,
    'taken': taken.toIso8601String(),
    'film': film,
    'changed': changed,
    'w': width,
    'h': height,
    'bytes': bytes,
    'ms': length.inMilliseconds,
    'fps': ?fps,
    'sound': sound,
    'lat': ?lat,
    'lng': ?lng,
    'off': ?metresOff,
    'heading': ?heading,
    'placeBy': placeBy.name,
    'camera': ?camera,
    'lens': ?lens,
    'focal': ?focal,
    'aperture': ?aperture,
    'shutter': ?shutter,
    'iso': ?iso,
    'flash': flash,
    'hdr': hdr,
    'pano': panorama,
    'front': front,
    'burst': ?burst,
    'edited': edited,
    'liked': liked,
    'origin': origin.name,
    'stock': ?stock,
  };

  final int id;
  final String uri;
  final bool film;
  final int changed;

  /// By the clock of the camera; [at] is the time that counts.
  final DateTime taken;

  /// Upright.
  final int width, height;
  final int bytes;
  final Duration length;
  final double? fps;
  final bool sound;
  final double? lat, lng, metresOff, heading;
  final PlaceBy placeBy;
  final String? camera, lens, burst;
  final double? focal, aperture, shutter;
  final int? iso;
  final bool flash, hdr, panorama, front, edited, liked;
  final Origin origin;

  /// How wrong the camera's clock was.
  final Duration clockOff;

  /// The place of the plan it belongs to.
  final String? item, town;
  final Seen? seen;

  /// How often it stands in something they made.
  final int used;

  /// Not theirs: a free photo, and who took it (stock.dart).
  final String? stock;

  DateTime get at => taken.add(clockOff);
  double get shape => width > 0 && height > 0 ? width / height : 1;
  bool get tall => shape < 0.95;

  Face? get largestFace => seen?.faces?.fold<Face?>(null, (a, b) => a == null || b.height > a.height ? b : a);
  bool get selfie => front || (seen?.labels?['Selfie'] ?? 0) > 0.6 || (largestFace?.height ?? 0) > 0.42;

  /// What must stay in sight when the edges are cut.
  Alignment get focus {
    final f = [...?seen?.faces?.where((f) => f.height > (largestFace!.height * 0.45))];
    if (f.isEmpty) return Alignment.center;
    double low(double Function(Face) v) => f.map(v).reduce((a, b) => a < b ? a : b);
    double high(double Function(Face) v) => f.map(v).reduce((a, b) => a > b ? a : b);
    final x = (low((f) => f.left) + high((f) => f.right)) / 2, y = (low((f) => f.top) + high((f) => f.bottom)) / 2;
    // A little above the middle is where eyes look first.
    return Alignment((x * 2 - 1).clamp(-1.0, 1.0), (y * 2 - 1 + 0.12).clamp(-1.0, 1.0));
  }

  PhotoFacts copyWith({
    String? Function()? item,
    String? town,
    double? lat,
    double? lng,
    PlaceBy? placeBy,
    Duration? clockOff,
    Seen? seen,
    int? used,
    bool? liked,
  }) => PhotoFacts(
    id: id,
    uri: uri,
    taken: taken,
    film: film,
    changed: changed,
    width: width,
    height: height,
    bytes: bytes,
    length: length,
    fps: fps,
    sound: sound,
    lat: lat ?? this.lat,
    lng: lng ?? this.lng,
    metresOff: metresOff,
    heading: heading,
    placeBy: placeBy ?? this.placeBy,
    camera: camera,
    lens: lens,
    focal: focal,
    aperture: aperture,
    shutter: shutter,
    iso: iso,
    flash: flash,
    hdr: hdr,
    panorama: panorama,
    front: front,
    burst: burst,
    edited: edited,
    liked: liked ?? this.liked,
    origin: origin,
    clockOff: clockOff ?? this.clockOff,
    item: item == null ? this.item : item(),
    town: town ?? this.town,
    seen: seen ?? this.seen,
    used: used ?? this.used,
    stock: stock,
  );
}

/// In how many of 64 answers two photos differ; 64 when one was not looked at.
int apart(String a, String b) {
  if (a.length != 16 || b.length != 16) return 64;
  var n = 0;
  for (var i = 0; i < 16; i += 4) {
    var x = int.parse(a.substring(i, i + 4), radix: 16) ^ int.parse(b.substring(i, i + 4), radix: 16);
    while (x != 0) {
      n += x & 1;
      x >>= 1;
    }
  }
  return n;
}
