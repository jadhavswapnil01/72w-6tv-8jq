import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/chat_notifier.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';

ChatMessage m(
  String id, {
  String from = 'ravi',
  String cid = 'g-1',
  ChatKind kind = ChatKind.text,
}) => ChatMessage(
  id: id,
  conversationId: cid,
  senderId: from,
  senderName: 'Ravi',
  kind: kind,
  body: 'msg $id',
  origin: ChatOrigin.online,
  createdAt: 1,
  state: DeliveryState.received,
);

void main() {
  late ChatNotificationBook book;
  setUp(() => book = ChatNotificationBook());

  test(
    'a message from someone else notifies with the recent lines of its conversation',
    () {
      expect(book.add(m('1'), meId: 'me', onScreen: null)!.map((x) => x.id), [
        '1',
      ]);
      expect(book.add(m('2'), meId: 'me', onScreen: null)!.map((x) => x.id), [
        '1',
        '2',
      ]);
      expect(
        book
            .add(m('x', cid: 'dm-1'), meId: 'me', onScreen: null)!
            .map((x) => x.id),
        ['x'],
      );
    },
  );

  test('nothing for my own messages, notes, or the conversation on screen', () {
    expect(book.add(m('1', from: 'me'), meId: 'me', onScreen: null), isNull);
    expect(
      book.add(m('2', kind: ChatKind.system), meId: 'me', onScreen: null),
      isNull,
    );
    expect(book.add(m('3'), meId: 'me', onScreen: 'g-1'), isNull);
  });

  test('at most six lines, and reading the conversation starts afresh', () {
    for (var i = 0; i < 8; i++) {
      book.add(m('$i'), meId: 'me', onScreen: null);
    }
    expect(book.add(m('8'), meId: 'me', onScreen: null)!.map((x) => x.id), [
      '3',
      '4',
      '5',
      '6',
      '7',
      '8',
    ]);
    book.read('g-1');
    expect(book.add(m('9'), meId: 'me', onScreen: null)!.map((x) => x.id), [
      '9',
    ]);
  });
}
