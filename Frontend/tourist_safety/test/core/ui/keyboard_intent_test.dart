import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/ui/keyboard_intent.dart';

void main() {
  late DateTime now;
  late KeyboardIntent k;

  bool arrive({bool draft = false, bool empty = false, bool answering = false}) =>
      k.openOnArrival(hasDraft: draft, answering: answering);

  setUp(() {
    now = DateTime(2026, 12, 3, 14);
    k = KeyboardIntent(now: () => now);
  });

  test('coming to the chat opens the keyboard', () {
    expect(arrive(empty: true), isTrue);
    expect(arrive(), isTrue, reason: 'first visit, even with earlier messages');
  });

  test('closed by the user, it stays closed when they come back soon', () {
    k.closedByUser();
    now = now.add(const Duration(minutes: 2));
    expect(arrive(), isFalse);
    expect(arrive(empty: true), isFalse);
  });

  test('a while later it is a fresh visit again', () {
    k.closedByUser();
    now = now.add(const Duration(minutes: 6));
    expect(arrive(), isTrue);
  });

  test('left while typing: it comes back open', () {
    k.closedByUser();
    k.openedByUser();
    k.left(keyboardOpen: true);
    now = now.add(const Duration(minutes: 1));
    expect(arrive(), isTrue);
  });

  test('left after closing it: stays closed', () {
    k.openedByUser();
    k.left(keyboardOpen: false);
    expect(arrive(), isFalse);
  });

  test('an unfinished message brings it back, even if closed', () {
    k.closedByUser();
    expect(arrive(draft: true), isTrue);
  });

  test('never while an answer is coming in', () {
    expect(arrive(answering: true), isFalse);
    expect(arrive(answering: true, draft: true), isFalse);
  });
}
