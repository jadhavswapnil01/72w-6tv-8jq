import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/settings/tracking_presets.dart';

void main() {
  test('each mode carries the multipliers the core expects', () {
    expect(presetFor(TrackingMode.batterySaver).distanceMultiplier, 2.0);
    expect(presetFor(TrackingMode.balanced).stalenessMultiplier, 1.0);
    expect(presetFor(TrackingMode.precise).distanceMultiplier, 0.5);
    expect(presetFor(TrackingMode.precise).mode, TrackingMode.precise);
  });

  test('moved sliders make the mode custom; the preset values are not', () {
    expect(isCustom(presetFor(TrackingMode.balanced)), isFalse);
    expect(isCustom(TrackingPrefs(mode: TrackingMode.balanced, distanceMultiplier: 1.5, stalenessMultiplier: 1.0)), isTrue);
  });

  test('sliders read as what they change, in a low-risk area', () {
    expect(distanceLabel(0.5), '500 m');
    expect(distanceLabel(1.0), '1 km');
    expect(distanceLabel(1.25), '1.3 km');
    expect(distanceLabel(2.0), '2 km');
    expect(stalenessLabel(0.5), '30 min');
    expect(stalenessLabel(1.0), '1 h');
    expect(stalenessLabel(1.5), '1 h 30 min');
    expect(stalenessLabel(2.0), '2 h');
  });

  test('every mode has a name and says what it trades', () {
    for (final m in TrackingMode.values) {
      expect(modeLabel(m), isNotEmpty);
      expect(modeHint(m), isNotEmpty);
    }
    expect(modeLabel(TrackingMode.batterySaver), 'Battery saver');
  });
}
