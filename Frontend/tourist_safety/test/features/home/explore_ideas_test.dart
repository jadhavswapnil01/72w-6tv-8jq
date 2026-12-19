import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/home/explore_card.dart';

void main() {
  test('three ideas for every part of the day, and the next step changes two of them', () {
    for (final part in DayPart.values) {
      for (var seed = 0; seed < 12; seed++) {
        final a = exploreIdeas(part, seed: seed).map((i) => i.label).toSet();
        final b = exploreIdeas(part, seed: seed + 1).map((i) => i.label).toSet();
        expect(a.length, 3);
        expect(a.difference(b).length, 2, reason: '$part $seed');
      }
    }
  });

  test('morning offers breakfast or a walk, evening a sunset or markets, in the first window', () {
    expect(exploreIdeas(DayPart.morning).map((i) => i.label), contains('Breakfast'));
    expect(exploreIdeas(DayPart.evening).map((i) => i.label), contains('Sunset'));
  });

  test('the seed moves with the day and the hours', () {
    expect(exploreSeed(DateTime(2026, 5, 2, 9)), isNot(exploreSeed(DateTime(2026, 5, 3, 9))));
    expect(exploreSeed(DateTime(2026, 5, 2, 7)), isNot(exploreSeed(DateTime(2026, 5, 2, 17))));
  });
}
