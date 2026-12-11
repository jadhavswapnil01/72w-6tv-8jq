import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tourist_safety/features/chat/data/chat_db.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/mentions.dart' show mentionMark;

void main() {
  sqfliteFfiInit();
  late ChatDb db;

  setUp(
    () async =>
        db = await ChatDb.open(databaseFactoryFfi, inMemoryDatabasePath),
  );
  tearDown(() => db.close());

  Future<void> put(
    String id,
    String conversation,
    String? body,
    int at, {
    ChatKind kind = ChatKind.text,
  }) => db.putMessage(
    ChatMessage(
      id: id,
      conversationId: conversation,
      senderId: 'someone',
      kind: kind,
      body: body,
      origin: ChatOrigin.online,
      createdAt: at,
      state: DeliveryState.received,
    ),
  );

  test(
    'finds older messages in every conversation, whatever the case, newest first',
    () async {
      await put('a', 'goa', 'Meet at the Fort gate at six', 100);
      await put('b', 'ravi', 'Is the fort open today?', 300);
      await put('c', 'goa', 'Dinner at the beach', 400);
      final found = await db.search('FORT');
      expect(found.map((m) => m.id), ['b', 'a']);
    },
  );

  test(
    'a mention matches as it reads: @saarthi finds a picked @Saarthi',
    () async {
      await put(
        'a',
        'goa',
        '@${mentionMark}saarthi where is the nearest hospital',
        100,
      );
      expect((await db.search('@saarthi')).map((m) => m.id), ['a']);
    },
  );

  test('% and _ in a search are plain characters', () async {
    await put('a', 'goa', 'Battery at 50% now', 100);
    await put('b', 'goa', 'Battery at 50 now', 200);
    await put('c', 'goa', 'file_name here', 300);
    await put('d', 'goa', 'filename here', 400);
    expect((await db.search('50%')).map((m) => m.id), ['a']);
    expect((await db.search('file_name')).map((m) => m.id), ['c']);
  });

  test(
    'only written messages are searched, and no more than the limit',
    () async {
      await put('v', 'goa', null, 100, kind: ChatKind.voice);
      for (var i = 0; i < 5; i++) {
        await put('t$i', 'goa', 'hello $i', 200 + i);
      }
      expect((await db.search('hello', limit: 3)).map((m) => m.id), [
        't4',
        't3',
        't2',
      ]);
      expect(
        await db.search('   '),
        isEmpty,
        reason: 'a blank search finds nothing',
      );
    },
  );
}
