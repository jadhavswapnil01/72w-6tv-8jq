import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/net/backoff.dart';

void main() {
  test('starts near 2 s, grows, and never exceeds 60 s', () {
    final b = Backoff(random: Random(7));
    final seq = [for (var i = 0; i < 20; i++) b.next()];
    expect(seq.first.inMilliseconds, inInclusiveRange(1600, 2400));
    for (final d in seq) {
      expect(d, lessThanOrEqualTo(const Duration(seconds: 60)));
      expect(d, greaterThan(Duration.zero));
    }
    expect(seq.last.inMilliseconds, greaterThanOrEqualTo(48000)); // capped region: 60 s minus jitter
    expect(seq[3], greaterThan(seq[0]));
  });

  test('jitter spreads clients apart', () {
    final a = Backoff(random: Random(1));
    final b = Backoff(random: Random(2));
    final sa = [for (var i = 0; i < 6; i++) a.next()];
    final sb = [for (var i = 0; i < 6; i++) b.next()];
    expect(sa, isNot(equals(sb)));
  });

  test('reset starts the sequence again', () {
    final b = Backoff(random: Random(3));
    for (var i = 0; i < 8; i++) {
      b.next();
    }
    b.reset();
    expect(b.attempt, 0);
    expect(b.next().inMilliseconds, inInclusiveRange(1600, 2400));
  });

  test('without jitter the sequence is 2, 4, 8, 16, 32, 60, 60', () {
    final b = Backoff(jitter: 0);
    expect([for (var i = 0; i < 7; i++) b.next().inSeconds], [2, 4, 8, 16, 32, 60, 60]);
  });
}
