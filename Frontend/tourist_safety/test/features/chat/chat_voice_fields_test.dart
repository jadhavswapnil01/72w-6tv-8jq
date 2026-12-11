import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tourist_safety/features/chat/crypto/chat_crypto.dart';
import 'package:tourist_safety/features/chat/data/chat_db.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';

void main() {
  sqfliteFfiInit();

  test('a voice note keeps its length and waveform to and from the server', () {
    final m = ChatMessage.fromServer({
      'id': 'v-1',
      'conversation_id': 'g-1',
      'sender_id': 'ravi',
      'kind': 'voice',
      'media_id': 'media-1',
      'duration_ms': 12400,
      'waveform': 'AAECAw',
      'origin': 'online',
      'created_at': 5,
    }, meId: 'me');
    expect((m.durationMs, m.waveform), (12400, 'AAECAw'));
    expect(
      m.toServer(),
      allOf(
        containsPair('duration_ms', 12400),
        containsPair('waveform', 'AAECAw'),
      ),
    );
  });

  test('and over Bluetooth', () {
    final (body, audio) = MeshChatBody.unpack(
      const MeshChatBody(
        id: 'v-2',
        conversationId: 'g-1',
        senderId: 'me',
        kind: 'voice',
        createdAt: 9,
        durationMs: 4000,
        waveform: 'AAEC',
      ).pack([1, 2, 3]),
    );
    expect((body.durationMs, body.waveform), (4000, 'AAEC'));
    expect(audio, [1, 2, 3]);
  });

  test(
    'a chat database from before waveforms is upgraded in place, keeping its messages',
    () async {
      final dir = await Directory.systemTemp.createTemp('chat_db_upgrade');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/chat.db';
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE conversations (id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL, '
              'peer_id TEXT, group_id TEXT, unread INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL DEFAULT 0)',
            );
            await db.execute(
              'CREATE TABLE messages (id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, sender_id TEXT NOT NULL, '
              'sender_name TEXT, kind TEXT NOT NULL, body TEXT, media_id TEXT, media_path TEXT, duration_ms INTEGER, '
              'reply_to TEXT, origin TEXT NOT NULL, created_at INTEGER NOT NULL, state TEXT NOT NULL)',
            );
            await db.execute(
              'CREATE TABLE outbox (message_id TEXT PRIMARY KEY, attempts INTEGER NOT NULL DEFAULT 0, '
              'next_at INTEGER NOT NULL DEFAULT 0)',
            );
            await db.insert('messages', {
              'id': 'old',
              'conversation_id': 'g-1',
              'sender_id': 'ravi',
              'kind': 'text',
              'body': 'from before',
              'origin': 'online',
              'created_at': 1,
              'state': 'received',
            });
          },
        ),
      );
      await old.close();

      final db = await ChatDb.open(databaseFactoryFfi, path);
      addTearDown(db.close);
      expect((await db.message('old'))?.body, 'from before');
      await db.putMessage(
        const ChatMessage(
          id: 'v-3',
          conversationId: 'g-1',
          senderId: 'me',
          kind: ChatKind.voice,
          mediaPath: '/v.m4a',
          durationMs: 3000,
          waveform: 'AAEC',
          origin: ChatOrigin.online,
          createdAt: 2,
          state: DeliveryState.sending,
        ),
      );
      expect((await db.message('v-3'))?.waveform, 'AAEC');
    },
  );
}
