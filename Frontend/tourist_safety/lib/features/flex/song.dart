// lib/features/flex/song.dart
//
// A song of theirs under a film: where its beats are, how fast it is, and which part of it fits a film of so many seconds best. The
// phone tells how loud low, middle and high tones are, a hundred times a second (Song.kt); everything else is worked out here.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'media.dart';

@immutable
class Song {
  const Song({
    required this.path,
    required this.name,
    required this.seconds,
    required this.beats,
    required this.loud,
    required this.steady,
    required this.downbeat,
  });

  final String path, name;
  final double seconds;

  /// When each beat falls.
  final List<double> beats;

  /// How loud it is, ten times a second, from 0 to 1.
  final List<double> loud;

  /// From 0 to 1: how clearly it has a beat at all.
  final double steady;

  /// Which of every four beats is the first one of a bar.
  final int downbeat;

  static const _hz = 100;

  static Future<Song> hear(String path, String name) async {
    final h = await Media.hear(path);
    return compute(_listen, (path, name, h));
  }

  /// Beats in a minute.
  int get tempo => beats.length < 2 ? 0 : (60 / _pace(0, beats.length - 1)).round();

  bool get hasBeat => steady > 0.12 && beats.length > 8;

  /// Seconds from one beat to the next, around the middle of the beats [a] to [b].
  double _pace(int a, int b) => b <= a ? 0.6 : (beats[b] - beats[a]) / (b - a);

  /// A piece of [length] seconds from about [from] on. It begins on a beat.
  SongPart part(double from, double length) {
    final last = math.max(0.0, seconds - math.min(length, seconds));
    if (!hasBeat) return SongPart(from.clamp(0.0, last));
    var a = 0;
    for (var i = 1; i < beats.length; i++) {
      if ((beats[i] - from).abs() < (beats[a] - from).abs()) a = i;
    }
    while (a > 0 && beats[a] > last + 0.2) {
      a--;
    }
    final b = math.max(a, beats.lastIndexWhere((t) => t <= beats[a] + length + 0.1));
    return SongPart(beats[a], pace: _pace(a, b), beats: [for (var i = a; i <= b; i++) beats[i] - beats[a]]);
  }

  /// The part people know: loud, right where it opens up, on the first beat of a bar.
  SongPart best(double length) {
    if (seconds <= length + 1) return part(0, length);
    double mean(double a, double b) {
      final i = (a * 10).round().clamp(0, loud.length), j = (b * 10).round().clamp(0, loud.length);
      if (j <= i) return 0;
      var s = 0.0;
      for (var k = i; k < j; k++) {
        s += loud[k];
      }
      return s / (j - i);
    }

    final starts = hasBeat
        ? [
            for (var i = downbeat; i < beats.length; i += 4)
              if (beats[i] + length <= seconds) beats[i],
          ]
        : [for (var t = 0.0; t + length <= seconds; t += 1) t];
    if (starts.isEmpty) return part(0, length);
    double worth(double t) => mean(t, t + length) + 0.8 * (mean(t, t + 6) - mean(math.max(0, t - 6), t)) - (t < 6 ? 0.05 : 0);
    return part(starts.reduce((a, b) => worth(b) > worth(a) ? b : a), length);
  }

  /// [n] bars for the eye.
  List<double> bars(int n) => [
    for (var i = 0; i < n; i++)
      () {
        final a = loud.length * i ~/ n, b = math.max(a + 1, loud.length * (i + 1) ~/ n);
        var s = 0.0;
        for (var k = a; k < b && k < loud.length; k++) {
          s = math.max(s, loud[k]);
        }
        return s;
      }(),
  ];
}

/// Where a film starts in its song, and when its beats fall from there on.
@immutable
class SongPart {
  const SongPart(this.from, {this.pace = 0.6, this.beats = const [0]});

  final double from;

  /// Seconds between two beats as they were heard.
  final double pace;
  final List<double> beats;

  /// Beats for one step: photos that change three times a second are no pleasure, and neither are those that stand for two seconds.
  double get _step => pace < 0.36 ? 2 : (pace > 0.95 ? 0.5 : 1);

  /// Seconds of one step.
  double get beat => pace * _step;

  /// When step [n] falls; also between two of them, and after the last one that was heard.
  double moment(double n) {
    final i = n * _step, k = i.floor();
    if (k >= beats.length - 1) return beats.last + (i - (beats.length - 1)) * pace;
    return beats[k] + (beats[k + 1] - beats[k]) * (i - k);
  }

  @override
  bool operator ==(Object other) => other is SongPart && other.from == from && other.pace == pace && other.beats.length == beats.length;

  @override
  int get hashCode => Object.hash(from, pace, beats.length);
}

Song _listen((String, String, Map<String, Object?>) of) {
  final (path, name, h) = of;
  return listenTo(
    path: path,
    name: name,
    seconds: (h['seconds']! as num).toDouble(),
    low: h['low']! as Float32List,
    mid: h['mid']! as Float32List,
    high: h['high']! as Float32List,
  );
}

/// Beats as in Ellis, "Beat Tracking by Dynamic Programming" (2007): how much louder it gets at every moment, the pace at which that comes
/// back, and then the row of beats that keeps this pace and meets the loudest moments.
Song listenTo({
  required String path,
  required String name,
  required double seconds,
  required Float32List low,
  required Float32List mid,
  required Float32List high,
}) {
  const hz = Song._hz;
  final n = [low.length, mid.length, high.length].reduce(math.min);
  // How much louder each band gets, in steps the ear hears.
  final rise = Float64List(n), bass = Float64List(n);
  for (final (band, weight) in [(low, 1.0), (mid, 0.8), (high, 0.6)]) {
    final top = _high(band, n);
    if (top <= 0) continue;
    var slow = 0.0;
    for (var i = 0; i < n; i++) {
      final now = math.log(1 + 60 * band[i] / top), up = math.max(0.0, now - slow);
      // Against what it was over the last few hundredths, so that a slow swell is no beat.
      slow += (now - slow) * 0.35;
      rise[i] += weight * up;
      if (identical(band, low)) bass[i] = up;
    }
  }
  final on = _smooth(_flat(rise), 2);
  // The pace: how alike the song is to itself a beat later, two and four beats later.
  final mostLag = hz * 4 + 8, alike = Float64List(mostLag + 1);
  var self = 0.0;
  for (var i = 0; i < n; i++) {
    self += on[i] * on[i];
  }
  for (var lag = 20; lag <= mostLag && lag < n; lag++) {
    var s = 0.0;
    for (var i = lag; i < n; i++) {
      s += on[i] * on[i - lag];
    }
    alike[lag] = self == 0 ? 0 : s / self;
  }
  double near(double lag) {
    final i = lag.round();
    if (i < 1 || i + 1 > mostLag) return 0;
    return math.max(alike[i], math.max(alike[i - 1], alike[i + 1]));
  }

  // A bar, or two of them: where it is most like itself. A beat divides it evenly; a rhythm against the beat does not.
  var bar = 120;
  for (var lag = 120; lag <= mostLag; lag++) {
    if (alike[lag] > alike[bar] * 1.05) bar = lag;
  }
  bool even(double lag) => const [2, 3, 4, 6, 8].any((k) => (bar / lag / k - 1).abs() < 0.03);
  var pace = 50.0, most = -1.0;
  for (var lag = 30.0; lag <= 100; lag += 0.5) {
    final octave = math.log(lag / 50) / math.ln2;
    final s = (0.7 * near(lag) + 0.8 * near(lag * 2) + 0.8 * near(lag * 4)) * math.exp(-0.5 * octave * octave / 0.81) * (even(lag) ? 1.3 : 1);
    if (s > most) {
      most = s;
      pace = lag;
    }
  }
  final steady = near(pace).clamp(0.0, 1.0);

  // The row of beats.
  final score = Float64List(n), back = Int32List(n);
  final a = (pace / 2).round(), b = (pace * 2).round();
  final cost = Float64List(b + 1);
  for (var d = math.max(1, a); d <= b; d++) {
    final x = math.log(d / pace);
    cost[d] = 100 * x * x;
  }
  final typical = math.sqrt(self / math.max(1, n));
  for (var i = 0; i < n; i++) {
    var bestJ = -1, bestS = 0.0;
    for (var d = math.max(1, a); d <= b && d <= i; d++) {
      final s = score[i - d] - cost[d];
      if (bestJ < 0 || s > bestS) {
        bestS = s;
        bestJ = i - d;
      }
    }
    score[i] = (typical == 0 ? 0 : on[i] / typical) + (bestJ < 0 ? 0 : math.max(0, bestS));
    back[i] = bestJ >= 0 && bestS > 0 ? bestJ : -1;
  }
  final beats = <double>[];
  if (n > 0) {
    var i = math.max(0, n - b);
    for (var k = i; k < n; k++) {
      if (score[k] > score[i]) i = k;
    }
    for (; i >= 0; i = back[i]) {
      beats.add(i / hz);
    }
  }
  final row = beats.reversed.toList();

  // The first beat of a bar is where the bass comes in most often.
  var down = 0, heavy = -1.0;
  for (var k = 0; k < 4; k++) {
    var s = 0.0;
    for (var i = k; i < row.length; i += 4) {
      final at = (row[i] * hz).round();
      for (var j = math.max(0, at - 3); j <= at + 3 && j < n; j++) {
        s += bass[j];
      }
    }
    if (s > heavy) {
      heavy = s;
      down = k;
    }
  }

  final loud = <double>[];
  for (var i = 0; i < n; i += hz ~/ 10) {
    var s = 0.0, c = 0;
    for (var k = i; k < i + hz ~/ 10 && k < n; k++) {
      s += low[k] * low[k] + mid[k] * mid[k] + high[k] * high[k];
      c++;
    }
    loud.add(math.sqrt(s / c));
  }
  final top = _high(loud, loud.length);
  return Song(
    path: path,
    name: name,
    seconds: seconds,
    beats: row,
    loud: [for (final x in loud) top <= 0 ? 0.0 : math.min(1, x / top)],
    steady: steady,
    downbeat: down,
  );
}

/// Nearly the highest value: one loud crack does not count.
double _high(List<double> of, int n) {
  if (n == 0) return 0;
  final s = of.sublist(0, n)..sort();
  return s[((n - 1) * 0.98).round()];
}

/// Without what stays for longer than a second and a half.
Float64List _flat(Float64List x) {
  const half = 75;
  final n = x.length, out = Float64List(n), sum = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    sum[i + 1] = sum[i] + x[i];
  }
  for (var i = 0; i < n; i++) {
    final a = math.max(0, i - half), b = math.min(n, i + half + 1);
    out[i] = math.max(0, x[i] - (sum[b] - sum[a]) / (b - a));
  }
  return out;
}

Float64List _smooth(Float64List x, double wide) {
  final r = (wide * 3).ceil(), k = [for (var i = -r; i <= r; i++) math.exp(-0.5 * i * i / (wide * wide))], out = Float64List(x.length);
  final all = k.reduce((a, b) => a + b);
  for (var i = 0; i < x.length; i++) {
    var s = 0.0;
    for (var j = -r; j <= r; j++) {
      if (i + j >= 0 && i + j < x.length) s += x[i + j] * k[j + r];
    }
    out[i] = s / all;
  }
  return out;
}
