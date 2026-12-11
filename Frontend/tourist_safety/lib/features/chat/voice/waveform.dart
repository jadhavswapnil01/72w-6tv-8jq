import 'dart:convert';
import 'dart:math' as math;

/// Bars drawn for a voice note (and sent with it).
const waveformBars = 40;

const _floorDb = -60.0;

/// Loudness samples (dBFS) as [bars] levels in 0..1; each bar shows the loudest moment it covers.
List<double> levelsFromDb(List<double> dbfs, {int bars = waveformBars}) {
  if (dbfs.isEmpty) return const [];
  double level(double db) =>
      ((db.clamp(_floorDb, 0) - _floorDb) / -_floorDb).toDouble();
  return [
    for (var b = 0; b < bars; b++)
      () {
        final from = b * dbfs.length ~/ bars;
        final to = math.max(from + 1, (b + 1) * dbfs.length ~/ bars);
        return dbfs
            .sublist(from, math.min(to, dbfs.length))
            .map(level)
            .reduce(math.max);
      }(),
  ];
}

/// One byte per bar, base64 (40 bars are 56 characters).
String encodeWave(List<double> levels) =>
    base64.encode([for (final v in levels) (v.clamp(0, 1) * 255).round()]);

List<double> decodeWave(String? text) {
  if (text == null || text.isEmpty) return const [];
  try {
    return [for (final b in base64.decode(text)) b / 255];
  } on FormatException {
    return const [];
  }
}
