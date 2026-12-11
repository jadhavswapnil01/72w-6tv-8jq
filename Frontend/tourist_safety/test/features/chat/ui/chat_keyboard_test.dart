import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/ui/chat_screen.dart';

void main() {
  test('opening a conversation to read it leaves the keyboard down', () {
    expect(
      chatKeyboardOnArrival(hasDraft: false, empty: false, startWriting: false),
      isFalse,
    );
  });

  test('the keyboard comes up when the user is about to write', () {
    expect(
      chatKeyboardOnArrival(hasDraft: true, empty: false, startWriting: false),
      isTrue,
      reason: 'a draft waits',
    );
    expect(
      chatKeyboardOnArrival(hasDraft: false, empty: true, startWriting: false),
      isTrue,
      reason: 'nothing to read',
    );
    expect(
      chatKeyboardOnArrival(hasDraft: false, empty: false, startWriting: true),
      isTrue,
      reason: '"Message" on a member',
    );
  });
}
