import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/widgets/saarthi_mark.dart';

void main() {
  test('shield path matches the 24-unit Material shield scaled to the mark size', () {
    final bounds = SaarthiMarkPainter.shieldPath(96).getBounds();
    expect(bounds.left, closeTo(12, 0.01)); // x 3..21 of 24 -> 12..84 of 96
    expect(bounds.right, closeTo(84, 0.01));
    expect(bounds.top, closeTo(4, 0.01)); // y 1..23 of 24 -> 4..92 of 96
    expect(bounds.bottom, closeTo(92, 0.01));
  });

  test('check path spans the same points as the native vector', () {
    final bounds = SaarthiMarkPainter.checkPath(24).getBounds();
    expect(bounds.left, closeTo(8.2, 1e-4));
    expect(bounds.top, closeTo(9.2, 1e-4));
    expect(bounds.right, closeTo(16, 1e-4));
    expect(bounds.bottom, closeTo(14.4, 1e-4));
  });

  test('splash mark sits on the display centre even when the view stops above the nav bar', () {
    expect(splashMarkOffset(displayHeight: 800, viewHeight: 752), 24);
    expect(splashMarkOffset(displayHeight: 800, viewHeight: 800), 0);
  });
}
