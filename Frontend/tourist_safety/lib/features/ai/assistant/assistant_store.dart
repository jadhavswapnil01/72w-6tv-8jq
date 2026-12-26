import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'assistant_models.dart';
import 'assistant_router.dart';
import 'chat_v2.dart';

/// Saarthi conversations on the phone, in their own database file so the main app database (and its
/// migrations) stay untouched. Chats can mention health and travel plans: they are cleared at
/// sign-out ([clearAll]) and conversations older than [retention] are dropped.
class AssistantStore {
  AssistantStore({Future<Database> Function()? open})
    : _open = open ?? _openDefault;

  static final instance = AssistantStore();

  static const retention = Duration(days: 30);

  final Future<Database> Function() _open;
  Database? _db;

  static Future<Database> _openDefault() async {
    final path = p.join(await getDatabasesPath(), 'saarthi_assistant.db');
    return openDatabase(
      path,
      version: 3,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      // 2: cards and buttons of online answers (JSON). 3: what each exchange means ([marks]).
      onUpgrade: (db, from, _) async {
        if (from < 2)
          await db.execute(
            "ALTER TABLE messages ADD COLUMN extras TEXT NOT NULL DEFAULT ''",
          );
        if (from < 3) await db.execute(marksTable);
      },
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE conversations (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )''');
        await db.execute('''
          CREATE TABLE messages (
            id TEXT PRIMARY KEY,
            conversation_id TEXT NOT NULL,
            role TEXT NOT NULL,
            body TEXT NOT NULL,
            source TEXT NOT NULL,
            failed INTEGER NOT NULL DEFAULT 0,
            shared TEXT NOT NULL DEFAULT '',
            extras TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            FOREIGN KEY (conversation_id) REFERENCES conversations (id) ON DELETE CASCADE
          )''');
        await db.execute(
          'CREATE INDEX messages_by_conversation ON messages (conversation_id, created_at)',
        );
        await db.execute(marksTable);
      },
    );
  }

  /// An exchange as numbers that say what it means (chat_memory.dart), filed under its answer. They go with the message.
  static const marksTable = '''
    CREATE TABLE marks (
      message_id TEXT PRIMARY KEY,
      letters INTEGER NOT NULL,
      numbers BLOB NOT NULL,
      FOREIGN KEY (message_id) REFERENCES messages (id) ON DELETE CASCADE
    )''';

  Future<Database> get _database async => _db ??= await _open();

  static String newId() => const Uuid().v7();

  Future<String> createConversation({String title = 'New chat'}) async {
    final db = await _database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = newId();
    await db.insert('conversations', {
      'id': id,
      'title': title,
      'created_at': now,
      'updated_at': now,
    });
    return id;
  }

  /// The conversation to resume on opening the screen: the latest one touched within [within].
  Future<String?> latest({Duration within = const Duration(hours: 24)}) async {
    final db = await _database;
    final since = DateTime.now().subtract(within).millisecondsSinceEpoch;
    final rows = await db.query(
      'conversations',
      columns: ['id'],
      where: 'updated_at >= ?',
      whereArgs: [since],
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['id'] as String;
  }

  Future<List<AssistantConversation>> conversations() async {
    final db = await _database;
    final rows = await db.rawQuery('''
      SELECT c.id, c.title, c.updated_at, COUNT(m.id) AS n
      FROM conversations c LEFT JOIN messages m ON m.conversation_id = c.id
      GROUP BY c.id ORDER BY c.updated_at DESC''');
    return [
      for (final r in rows)
        AssistantConversation(
          id: r['id']! as String,
          title: r['title']! as String,
          updatedAt: r['updated_at']! as int,
          messageCount: (r['n'] as int?) ?? 0,
        ),
    ];
  }

  Future<List<AssistantMessage>> messages(String conversationId) async {
    final db = await _database;
    final rows = await db.query(
      'messages',
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'created_at ASC',
    );
    return [for (final r in rows) _message(r)];
  }

  static AssistantMessage _message(Map<String, Object?> r) => AssistantMessage(
          id: r['id']! as String,
          conversationId: r['conversation_id']! as String,
          role: r['role'] == 'user'
              ? AssistantRole.user
              : AssistantRole.assistant,
          text: r['body']! as String,
          source:
              AnswerSource.values
                  .where((s) => s.name == r['source'])
                  .firstOrNull ??
              AnswerSource.online,
          failed: (r['failed'] as int? ?? 0) == 1,
          shared: ((r['shared'] as String?) ?? '').isEmpty
              ? const []
              : (r['shared']! as String).split('|'),
          cards: _extras(r['extras'], 'cards')
              .whereType<Map>()
              .map((c) => c.cast<String, Object?>())
              .toList(),
          actions: [
            for (final a in _extras(r['extras'], 'actions').whereType<Map>())
              ChatAction.fromJson(a.cast<String, Object?>()),
          ],
          depth: _extra(r['extras'], 'depth') as String?,
          flow: _extra(r['extras'], 'flow') as String?,
          createdAt: r['created_at']! as int,
        );

  static Object? _extra(Object? raw, String key) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map ? j[key] : null;
    } on FormatException {
      return null;
    }
  }

  static List<Object?> _extras(Object? raw, String key) => switch (_extra(raw, key)) {
    final List<Object?> l => l,
    _ => const [],
  };

  /// Saves [m] (insert or update) and bumps its conversation. The title is the first question.
  Future<void> save(AssistantMessage m) async {
    final db = await _database;
    await db.transaction((txn) async {
      final row = {
        'id': m.id,
        'conversation_id': m.conversationId,
        'role': m.fromUser ? 'user' : 'assistant',
        'body': m.text,
        'source': m.source.name,
        'failed': m.failed ? 1 : 0,
        'shared': m.shared.join('|'),
        'extras': m.cards.isEmpty && m.actions.isEmpty && m.depth == null && m.flow == null
            ? ''
            : jsonEncode({
                'cards': m.cards,
                'actions': [for (final a in m.actions) a.toJson()],
                'depth': ?m.depth,
                'flow': ?m.flow,
              }),
        'created_at': m.createdAt,
      };
      // Not replaced: that would delete the row and, with it, its marks.
      if (await txn.update('messages', row, where: 'id = ?', whereArgs: [m.id]) == 0) await txn.insert('messages', row);
      await txn.update(
        'conversations',
        {'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [m.conversationId],
      );
      if (m.fromUser) {
        final t = m.text.trim().replaceAll(RegExp(r'\s+'), ' ');
        await txn.update(
          'conversations',
          {'title': t.length > 48 ? '${t.substring(0, 47)}…' : t},
          where: "id = ? AND title = 'New chat'",
          whereArgs: [m.conversationId],
        );
      }
    });
  }

  /// The marks of [conversationId]: answer id -> (letters of the exchange they were made from, the numbers).
  Future<Map<String, (int, Uint8List)>> marks(String conversationId) async {
    final rows = await (await _database).rawQuery(
      'SELECT k.message_id, k.letters, k.numbers FROM marks k JOIN messages m ON m.id = k.message_id WHERE m.conversation_id = ?',
      [conversationId],
    );
    return {for (final r in rows) r['message_id']! as String: (r['letters']! as int, r['numbers']! as Uint8List)};
  }

  Future<void> mark(String messageId, int letters, Uint8List numbers) async => (await _database).insert(
    'marks',
    {'message_id': messageId, 'letters': letters, 'numbers': numbers},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  /// The newest messages of all other conversations, oldest first.
  Future<List<AssistantMessage>> elsewhere(String conversationId, {int most = 600}) async {
    final rows = await (await _database).query(
      'messages',
      where: 'conversation_id <> ?',
      whereArgs: [conversationId],
      orderBy: 'created_at DESC',
      limit: most,
    );
    return [for (final r in rows.reversed) _message(r)];
  }

  /// Removes [fromCreatedAt] and everything after it in [conversationId] (edit and regenerate).
  Future<void> truncate(String conversationId, int fromCreatedAt) async {
    final db = await _database;
    await db.delete(
      'messages',
      where: 'conversation_id = ? AND created_at >= ?',
      whereArgs: [conversationId, fromCreatedAt],
    );
  }

  Future<void> delete(String conversationId) async {
    final db = await _database;
    await db.delete(
      'conversations',
      where: 'id = ?',
      whereArgs: [conversationId],
    );
  }

  /// Drops conversations untouched for [retention]. Call once when the assistant opens.
  Future<void> purgeOld() async {
    try {
      final db = await _database;
      final cutoff = DateTime.now().subtract(retention).millisecondsSinceEpoch;
      await db.delete(
        'conversations',
        where: 'updated_at < ?',
        whereArgs: [cutoff],
      );
    } catch (e) {
      debugPrint('[assistant] purge failed: $e');
    }
  }

  /// Everything, at sign-out.
  Future<void> clearAll() async {
    final db = await _database;
    await db.delete('messages');
    await db.delete('conversations');
  }
}
