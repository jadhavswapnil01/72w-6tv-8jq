import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/mentions.dart';

const ravi = ChatPerson(id: 'r', name: 'Ravi Kumar');
const asha = ChatPerson(id: 'a', name: 'Asha');
const sam = ChatPerson(id: 's', name: 'Sameer Rao');
const members = [ravi, asha, sam];

List<String> names(List<MentionCandidate> list) => [
  for (final c in list) c.name,
];

void main() {
  group('the mention being typed', () {
    test('an @ at the start or after a space, up to the cursor', () {
      expect(mentionAt('@', 1), (start: 0, query: ''));
      expect(mentionAt('hi @ra', 6), (start: 3, query: 'ra'));
      expect(mentionAt('hi @ravi k', 10), (
        start: 3,
        query: 'ravi k',
      ), reason: 'names have spaces');
      expect(mentionAt('hi @ra there', 6), (
        start: 3,
        query: 'ra',
      ), reason: 'only what is before the cursor');
    });

    test(
      'not an email, not a finished line, not a lone @ followed by a space',
      () {
        expect(mentionAt('me@mail', 7), isNull);
        expect(mentionAt('@ravi\nok', 8), isNull);
        expect(mentionAt('@ ', 2), isNull);
        expect(mentionAt('no at here', 10), isNull);
        expect(mentionAt('', 0), isNull);
        expect(
          mentionAt('@ra', -1),
          isNull,
          reason: 'no cursor (field not focused)',
        );
      },
    );
  });

  group('who is suggested', () {
    test('just @: Saarthi first, then every member', () {
      expect(names(suggestMentions('', members)), [
        'Saarthi',
        'Asha',
        'Ravi Kumar',
        'Sameer Rao',
      ]);
    });

    test(
      'more letters narrow it down, by the start of any part of the name, in any case',
      () {
        expect(names(suggestMentions('sa', members)), [
          'Saarthi',
          'Sameer Rao',
        ]);
        expect(names(suggestMentions('KU', members)), ['Ravi Kumar']);
        expect(names(suggestMentions('ra', members)), [
          'Ravi Kumar',
          'Sameer Rao',
        ], reason: 'name start before a later word');
        expect(names(suggestMentions('ravi k', members)), ['Ravi Kumar']);
        expect(suggestMentions('zz', members), isEmpty);
      },
    );

    test('a finished mention (followed by a space) suggests nothing more', () {
      expect(suggestMentions('Ravi Kumar ', members), isEmpty);
      expect(suggestMentions('saarthi ', members), isEmpty);
    });

    test(
      'Saarthi can be left out (direct chats have no Saarthi), and the list is short',
      () {
        expect(names(suggestMentions('', members, saarthi: false)), [
          'Asha',
          'Ravi Kumar',
          'Sameer Rao',
        ]);
        final many = [
          for (var i = 0; i < 20; i++) ChatPerson(id: '$i', name: 'Member $i'),
        ];
        expect(suggestMentions('', many), hasLength(6));
      },
    );
  });

  group('choosing a suggestion', () {
    test(
      'replaces what was typed with the name and a space, cursor after it',
      () {
        final at = mentionAt('hi @ra', 6)!;
        expect(
          insertMention('hi @ra', at, 6, suggestMentions('ra', members).first),
          (text: 'hi @\u2060Ravi Kumar ', cursor: 16),
        );
      },
    );

    test(
      'Saarthi goes in as @saarthi, marked as chosen, which is what asks it',
      () {
        final at = mentionAt('@sa', 3)!;
        final r = insertMention(
          '@sa',
          at,
          3,
          suggestMentions('sa', members).first,
        );
        expect(r.text, '@\u2060saarthi ');
        expect(
          r.text.replaceAll(mentionMark, ''),
          '@saarthi ',
          reason: 'the mark is invisible',
        );
      },
    );

    test('text after the cursor is kept, with no doubled space', () {
      final at = mentionAt('@as how are you', 3)!;
      expect(
        insertMention(
          '@as how are you',
          at,
          3,
          suggestMentions('as', members).single,
        ),
        (text: '@\u2060Asha how are you', cursor: 7),
      );
    });
  });

  group('mentions in a message', () {
    test(
      'chosen @saarthi and members are marked; everything else is plain',
      () {
        final parts = mentionParts(
          '@\u2060saarthi where is @\u2060Ravi Kumar? mail me@x.com',
          ['Ravi Kumar', 'Asha'],
        );
        expect(
          [for (final p in parts) (p.text, p.mention)],
          [
            ('@\u2060saarthi', true),
            (' where is ', false),
            ('@\u2060Ravi Kumar', true),
            ('? mail me@x.com', false),
          ],
        );
      },
    );

    test('a name typed out, not chosen, is not a mention', () {
      expect(
        [
          for (final p in mentionParts('@saarthi and @Asha', ['Asha']))
            p.mention,
        ],
        [false],
      );
    });

    test('the longest name wins, and a name must end where the word ends', () {
      expect(
        [
          for (final p in mentionParts('@\u2060Asha Rao hi', [
            'Asha',
            'Asha Rao',
          ]))
            p.text,
        ],
        ['@\u2060Asha Rao', ' hi'],
      );
      expect(
        [
          for (final p in mentionParts('@\u2060Ashaa', ['Asha'])) p.mention,
        ],
        [false],
      );
    });
  });
}
