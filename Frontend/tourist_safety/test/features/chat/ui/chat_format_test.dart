import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/ui/chat_format.dart';

ChatMessage m(
  String from,
  ChatKind kind, {
  String? body,
  int? ms,
  String? name,
}) => ChatMessage(
  id: 'x',
  conversationId: 'c',
  senderId: from,
  senderName: name,
  kind: kind,
  body: body,
  durationMs: ms,
  origin: ChatOrigin.online,
  createdAt: 0,
  state: DeliveryState.received,
);

void main() {
  group('previews', () {
    test('in a group the sender is named; mine say You', () {
      expect(
        previewOf(
          m('ravi', ChatKind.text, body: 'Bus at 6', name: 'Ravi'),
          meId: 'me',
          group: true,
        ),
        'Ravi: Bus at 6',
      );
      expect(
        previewOf(m('me', ChatKind.text, body: 'ok'), meId: 'me', group: true),
        'You: ok',
      );
      expect(
        previewOf(
          m('ravi', ChatKind.text, body: 'hi', name: 'Ravi'),
          meId: 'me',
          group: false,
        ),
        'hi',
      );
    });

    test('voice notes, Saarthi and notes read naturally on one line', () {
      expect(
        previewOf(
          m('ravi', ChatKind.voice, ms: 12400, name: 'Ravi'),
          meId: 'me',
          group: false,
        ),
        'Voice message (0:12)',
      );
      expect(
        previewOf(
          m('saarthi', ChatKind.ai, body: 'Take bus 12.'),
          meId: 'me',
          group: true,
        ),
        'Saarthi: Take bus 12.',
      );
      expect(
        previewOf(
          m(
            'me',
            ChatKind.system,
            body: 'Saarthi will answer when you are back online.',
          ),
          meId: 'me',
          group: true,
        ),
        'Saarthi will answer when you are back online.',
      );
      expect(
        previewOf(
          m(
            'ravi',
            ChatKind.text,
            body: 'line one\n\nline   two',
            name: 'Ravi',
          ),
          meId: 'me',
          group: false,
        ),
        'line one line two',
      );
    });
  });

  group('times', () {
    final now = DateTime(2026, 12, 3, 18, 30);
    int at(DateTime d) => d.millisecondsSinceEpoch;

    test(
      'list times: clock today, Yesterday, weekday this week, else the date',
      () {
        expect(listTime(at(DateTime(2026, 12, 3, 9, 5)), now), '09:05');
        expect(listTime(at(DateTime(2026, 12, 2, 22)), now), 'Yesterday');
        expect(listTime(at(DateTime(2026, 11, 30, 8)), now), 'Mon');
        expect(listTime(at(DateTime(2026, 11, 2, 8)), now), '2 Nov');
        expect(listTime(at(DateTime(2025, 11, 2, 8)), now), '2 Nov 2025');
      },
    );

    test('day headers in a conversation', () {
      expect(dayHeader(at(DateTime(2026, 12, 3, 1)), now), 'Today');
      expect(dayHeader(at(DateTime(2026, 12, 2, 1)), now), 'Yesterday');
      expect(dayHeader(at(DateTime(2026, 11, 30, 1)), now), 'Monday');
      expect(dayHeader(at(DateTime(2026, 10, 1, 1)), now), '1 October 2026');
    });
  });

  group('search hits', () {
    test('every place the search appears, whatever the case', () {
      expect(matchRanges('Fort at the fort', 'FORT'), [(0, 4), (12, 16)]);
      expect(matchRanges('nothing here', 'fort'), isEmpty);
      expect(matchRanges('anything', '  '), isEmpty);
    });

    test(
      'a long message is shown from a little before the match, from the start of a word',
      () {
        const long =
            'We left the hotel early and walked along the river for an hour before we reached the fort gate';
        final s = snippetAround(long, 'fort');
        expect(s, startsWith('…'));
        expect(s, contains('fort gate'));
        expect(s.length, lessThan(long.length));
        expect(s.substring(1, 2), isNot(' '), reason: 'starts at a word');
        expect(
          long,
          contains(s.substring(1)),
          reason: 'a piece of the message, words whole',
        );
        expect(
          snippetAround('Meet at the fort', 'fort'),
          'Meet at the fort',
          reason: 'near the start: as it is',
        );
        expect(snippetAround('No match here', 'fort'), 'No match here');
      },
    );
  });
}
