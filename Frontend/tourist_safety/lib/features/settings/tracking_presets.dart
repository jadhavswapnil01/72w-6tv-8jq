import 'package:saarthi_core/saarthi_core.dart';

/// The multipliers each mode stands for (the core applies them to how far the user may move
/// and how old a score may get before it is fetched again).
TrackingPrefs presetFor(TrackingMode mode) {
  final m = switch (mode) {
    TrackingMode.batterySaver => 2.0,
    TrackingMode.balanced => 1.0,
    TrackingMode.precise => 0.5,
  };
  return TrackingPrefs(
    mode: mode,
    distanceMultiplier: m,
    stalenessMultiplier: m,
  );
}

/// True when the advanced sliders moved away from the mode's own values.
bool isCustom(TrackingPrefs prefs) {
  final preset = presetFor(prefs.mode);
  return prefs.distanceMultiplier != preset.distanceMultiplier ||
      prefs.stalenessMultiplier != preset.stalenessMultiplier;
}

String modeLabel(TrackingMode mode) => switch (mode) {
  TrackingMode.batterySaver => 'Battery saver',
  TrackingMode.balanced => 'Balanced',
  TrackingMode.precise => 'Precise',
};

String modeHint(TrackingMode mode) => switch (mode) {
  TrackingMode.batterySaver =>
    'Uses cell towers and Wi-Fi only and rarely asks for a position, so it is approximate (about 0.5 to 2 km). Safety checks and warnings keep working. Lasts longest. Turns on by itself when the battery is low.',
  TrackingMode.balanced =>
    'Checks more often in riskier places, less when you are still. Recommended.',
  TrackingMode.precise =>
    'Checks twice as often and asks for a fresh position more often. Uses more battery.',
};

/// In a low-risk area the score is fetched again after moving 1 km (Balanced).
String distanceLabel(double multiplier) {
  final metres = 1000 * multiplier;
  if (metres < 1000) return '${metres.round()} m';
  final km = metres / 1000;
  return km == km.roundToDouble()
      ? '${km.round()} km'
      : '${km.toStringAsFixed(1)} km';
}

/// In a low-risk area the score is fetched again after an hour (Balanced).
String stalenessLabel(double multiplier) {
  final minutes = (60 * multiplier).round();
  if (minutes < 60) return '$minutes min';
  final rest = minutes % 60;
  return rest == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h $rest min';
}
