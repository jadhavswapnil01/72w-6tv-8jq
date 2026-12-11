import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/app/theme/skeleton.dart';

void main() {
  for (final b in Brightness.values) {
    test('$b app: the skeleton follows the app theme, whatever the phone is set to', () {
      final theme = buildTheme(b);
      final config = skeletonConfig(theme);
      expect(config.brightness, b);
      for (final phone in Brightness.values) {
        final effect = config.resolveEffect(phone) as SweepEffect;
        expect(effect.base, sweepColors(theme).base, reason: 'phone $phone');
      }
    });

    test('$b: translucent bones in the theme ink, with a highlight that stands out from them', () {
      final c = sweepColors(buildTheme(b));
      expect(c.base.a, lessThan(0.2));
      expect(c.highlight.a, lessThan(0.3));
      final ink = buildTheme(b).colorScheme.onSurface;
      expect(c.base.withValues(alpha: 1), ink.withValues(alpha: 1));
      expect(c.highlight == c.base, isFalse);
    });
  }

  test('the highlight sweeps from right to left', () {
    const e = SweepEffect(base: Color(0x11000000), highlight: Color(0x05000000));
    expect(sweepOffset(e.lowerBound), greaterThan(sweepOffset(e.upperBound)));
    expect(sweepOffset(e.lowerBound), greaterThanOrEqualTo(1), reason: 'starts past the right edge');
    expect(sweepOffset(e.upperBound), lessThanOrEqualTo(0), reason: 'ends past the left edge');
  });

  testWidgets('skeletons in the app use it', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: appSkeletons,
      home: const Skeletonizer(child: Text('Loading')),
    ));
    final config = SkeletonizerConfig.maybeOf(t.element(find.text('Loading')));
    expect(config?.resolveEffect(Brightness.dark), isA<SweepEffect>());
  });
}
