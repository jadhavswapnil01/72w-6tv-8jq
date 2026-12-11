import 'package:sqflite/sqflite.dart';

import 'chat_models.dart';

/// Chats on this phone: conversations, messages, and the outbox of messages still to go out.
class ChatDb {
  ChatDb._(this._db);

  final Database _db;

  static Future<ChatDb> open(DatabaseFactory factory, String path) async {
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 7,
        onCreate: _create,
        onUpgrade: _upgrade,
      ),
    );
    return ChatDb._(db);
  }

  static Future<void> _create(Database db, int version) async {
    await db.execute(
      '''
      CREATE TABLE conversations (
        id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL, peer_id TEXT, group_id TEXT,
        unread INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL DEFAULT 0)''',
    );
    await db.execute(
      '''
      CREATE TABLE messages (
        id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, sender_id TEXT NOT NULL, sender_name TEXT,
        kind TEXT NOT NULL, body TEXT, media_id TEXT, media_path TEXT, duration_ms INTEGER, waveform TEXT, reply_to TEXT,
        origin TEXT NOT NULL, created_at INTEGER NOT NULL, state TEXT NOT NULL)''',
    );
    await db.execute(
      'CREATE INDEX idx_messages_time ON messages (conversation_id, created_at)',
    );
    await db.execute(
      '''
      CREATE TABLE outbox (
        message_id TEXT PRIMARY KEY, attempts INTEGER NOT NULL DEFAULT 0, next_at INTEGER NOT NULL DEFAULT 0)''',
    );
    await _createReceipts(db);
    await _createMyReads(db);
    await _createReadPoints(db);
    await _createRelayHave(db);
    await _createRelayUploads(db);
  }

  static Future<void> _upgrade(Database db, int from, int to) async {
    if (from < 2)
      await db.execute('ALTER TABLE messages ADD COLUMN waveform TEXT');
    if (from < 3) await _createReceipts(db);
    if (from < 4) await _createMyReads(db);
    if (from < 5) await _createReadPoints(db);
    if (from < 6) await _createRelayHave(db);
    if (from < 7) await _createRelayUploads(db);
  }

  /// relay_uploads: messages received over Bluetooth that a phone with internet may post for their sender
  /// (`/chat/relay`), with the sender's signature, until they are posted once.
  static Future<void> _createRelayUploads(Database db) => db.execute(
    'CREATE TABLE relay_uploads (message_id TEXT PRIMARY KEY, signature TEXT NOT NULL, uploaded INTEGER NOT NULL DEFAULT 0)',
  );

  Future<void> addRelayUpload(String messageId, String signature) => _db.insert(
    'relay_uploads',
    {'message_id': messageId, 'signature': signature},
    conflictAlgorithm: ConflictAlgorithm.ignore,
  );

  /// Messages not yet posted, oldest first, with their signatures.
  Future<List<(ChatMessage, String)>> pendingRelayUploads({int limit = 20}) async {
    final rows = await _db.query('relay_uploads', where: 'uploaded = 0', limit: limit);
    final out = <(ChatMessage, String)>[];
    for (final r in rows) {
      final m = await message(r['message_id']! as String);
      if (m != null) out.add((m, r['signature']! as String));
    }
    return out;
  }

  Future<void> markRelayUploaded(String messageId) =>
      _db.update('relay_uploads', {'uploaded': 1}, where: 'message_id = ?', whereArgs: [messageId]);

  /// relay_have: who is known to have each message, and whether this phone should still carry it (chat v3).
  static Future<void> _createRelayHave(Database db) => db.execute(
    '''
    CREATE TABLE relay_have (
      message_id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, members TEXT NOT NULL, have_bits BLOB NOT NULL,
      remaining_at_receipt TEXT, is_sender INTEGER NOT NULL, item_ids TEXT NOT NULL, secret BLOB NOT NULL,
      done INTEGER NOT NULL DEFAULT 0)''',
  );

  Future<ChatMessage?> messageForRelay(String id) => message(id);

  Future<Map<String, Object?>?> relayRow(String messageId) async {
    final rows = await _db.query('relay_have', where: 'message_id = ?', whereArgs: [messageId]);
    return rows.isEmpty ? null : rows.single;
  }

  Future<void> putRelayRow(Map<String, Object?> row) =>
      _db.insert('relay_have', row, conflictAlgorithm: ConflictAlgorithm.replace);

  /// read_points: how far I have read in a conversation, kept until the server has been told (read with no
  /// internet). The server counts unread from it; untold, the counts would come back when the phone does.
  static Future<void> _createReadPoints(Database db) => db.execute(
    'CREATE TABLE read_points (conversation_id TEXT PRIMARY KEY, up_to INTEGER NOT NULL)',
  );

  /// my_reads: messages from others that I have read, and whether my "read" receipt went to the server and
  /// over Bluetooth. Per message, not "read up to a time": senders' clocks differ, and a message from a phone
  /// whose clock is behind must still be read.
  static Future<void> _createMyReads(Database db) async {
    await db.execute(
      '''
      CREATE TABLE my_reads (
        message_id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, sender_id TEXT NOT NULL,
        mesh INTEGER NOT NULL DEFAULT 0, online_sent INTEGER NOT NULL DEFAULT 0, nearby_sent INTEGER NOT NULL DEFAULT 0)''',
    );
    await db.execute(
      'CREATE INDEX idx_my_reads_conversation ON my_reads (conversation_id)',
    );
  }

  /// receipts: who a message of mine must reach (a snapshot taken at send time) and who has confirmed.
  /// mesh_items: which message is on the air as which native mailbox item (to take it off when done).
  static Future<void> _createReceipts(Database db) async {
    await db.execute('''
      CREATE TABLE receipts (
        message_id TEXT NOT NULL, member_id TEXT NOT NULL, state TEXT NOT NULL DEFAULT 'pending',
        at INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (message_id, member_id))''');
    await db.execute(
      'CREATE TABLE mesh_items (message_id TEXT PRIMARY KEY, mesh_id TEXT NOT NULL)',
    );
  }

  Future<void> close() => _db.close();

  // ---------------------------------------------------------------- conversations

  /// Replaces what the server knows (title, unread, activity) and keeps conversations only known here.
  Future<void> putConversations(List<ChatConversation> list) =>
      _db.transaction((tx) async {
        for (final c in list) {
          await tx.insert(
            'conversations',
            _conversationRow(c),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });

  Future<void> putConversation(ChatConversation c) => _db.insert(
    'conversations',
    _conversationRow(c),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  Map<String, Object?> _conversationRow(ChatConversation c) => {
    'id': c.id,
    'kind': c.kind.name,
    'title': c.title,
    'peer_id': c.peerId,
    'group_id': c.groupId,
    'unread': c.unread,
    'updated_at': c.updatedAt,
  };

  Future<List<ChatConversation>> conversations() async {
    final rows = await _db.query('conversations', orderBy: 'updated_at DESC');
    return [
      for (final r in rows)
        ChatConversation(
          id: r['id']! as String,
          kind: r['kind'] == 'direct'
              ? ConversationKind.direct
              : ConversationKind.group,
          title: r['title']! as String,
          peerId: r['peer_id'] as String?,
          groupId: r['group_id'] as String?,
          unread: r['unread']! as int,
          updatedAt: r['updated_at']! as int,
          lastMessage: await _last(r['id']! as String),
        ),
    ];
  }

  Future<bool> hasConversation(String id) async => (await _db.query(
    'conversations',
    columns: ['id'],
    where: 'id = ?',
    whereArgs: [id],
  )).isNotEmpty;

  /// Voice-note files of a conversation (deleted with it).
  Future<List<String>> mediaPaths(String conversationId) async {
    final rows = await _db.query(
      'messages',
      columns: ['media_path'],
      where: 'conversation_id = ? AND media_path IS NOT NULL',
      whereArgs: [conversationId],
    );
    return [for (final r in rows) r['media_path']! as String];
  }

  /// A conversation with its messages and their outbox entries.
  Future<void> deleteConversation(String id) => _db.transaction((tx) async {
    await tx.rawDelete(
      'DELETE FROM outbox WHERE message_id IN (SELECT id FROM messages WHERE conversation_id = ?)',
      [id],
    );
    await tx.delete('messages', where: 'conversation_id = ?', whereArgs: [id]);
    await tx.delete('conversations', where: 'id = ?', whereArgs: [id]);
  });

  Future<ChatMessage?> _last(String conversationId) async {
    final rows = await _db.query(
      'messages',
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : _message(rows.single);
  }

  Future<void> addUnread(String conversationId, int n) => _db.rawUpdate(
    'UPDATE conversations SET unread = unread + ? WHERE id = ?',
    [n, conversationId],
  );

  Future<void> clearUnread(String conversationId) => _db.update(
    'conversations',
    {'unread': 0},
    where: 'id = ?',
    whereArgs: [conversationId],
  );

  Future<void> touch(String conversationId, int at) => _db.rawUpdate(
    'UPDATE conversations SET updated_at = MAX(updated_at, ?) WHERE id = ?',
    [at, conversationId],
  );

  // ---------------------------------------------------------------- messages

  Future<ChatMessage?> message(String id) async {
    final rows = await _db.query('messages', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : _message(rows.single);
  }

  Future<void> putMessage(ChatMessage m) => _db.insert(
    'messages',
    _messageRow(m),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  Future<List<ChatMessage>> messages(
    String conversationId, {
    int limit = 200,
  }) async {
    final rows = await _db.query(
      'messages',
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return [for (final r in rows.reversed) _message(r)];
  }

  /// Written messages (people's and Saarthi's) containing [query], newest first, from every
  /// conversation. The match ignores case (for Latin letters, as SQLite does) and the invisible
  /// mark inside a picked mention, so "@saarthi" finds one; % and _ are plain characters.
  Future<List<ChatMessage>> search(String query, {int limit = 30}) async {
    final q = query.replaceAll('⁠', '').trim();
    if (q.isEmpty) return const [];
    final pattern =
        '%${q.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final rows = await _db.rawQuery(
      r'''
      SELECT * FROM messages
      WHERE kind IN ('text', 'ai') AND body IS NOT NULL
        AND REPLACE(body, char(8288), '') LIKE ? ESCAPE '\'
      ORDER BY created_at DESC LIMIT ?''',
      [pattern, limit],
    );
    return [for (final r in rows) _message(r)];
  }

  Future<void> setMediaPath(String id, String path) => _db.update(
    'messages',
    {'media_path': path},
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> setState(String id, DeliveryState state) => _db.update(
    'messages',
    {'state': state.name},
    where: 'id = ?',
    whereArgs: [id],
  );

  Map<String, Object?> _messageRow(ChatMessage m) => {
    'id': m.id,
    'conversation_id': m.conversationId,
    'sender_id': m.senderId,
    'sender_name': m.senderName,
    'kind': m.kind.name,
    'body': m.body,
    'media_id': m.mediaId,
    'media_path': m.mediaPath,
    'duration_ms': m.durationMs,
    'waveform': m.waveform,
    'reply_to': m.replyTo,
    'origin': m.origin.wire,
    'created_at': m.createdAt,
    'state': m.state.name,
  };

  ChatMessage _message(Map<String, Object?> r) => ChatMessage(
    id: r['id']! as String,
    conversationId: r['conversation_id']! as String,
    senderId: r['sender_id']! as String,
    senderName: r['sender_name'] as String?,
    kind: ChatKind.values.byName(r['kind']! as String),
    body: r['body'] as String?,
    mediaId: r['media_id'] as String?,
    mediaPath: r['media_path'] as String?,
    durationMs: r['duration_ms'] as int?,
    waveform: r['waveform'] as String?,
    replyTo: r['reply_to'] as String?,
    origin: ChatOrigin.fromWire(r['origin'] as String?),
    createdAt: r['created_at']! as int,
    state: DeliveryState.values.byName(r['state']! as String),
  );

  // ---------------------------------------------------------------- delivery state & receipts

  /// Moves a message to [to] only when it is in one of the [from] states (never downgrades `delivered`).
  Future<void> setStateIf(
    String id,
    DeliveryState to, {
    required Set<DeliveryState> from,
  }) => _db.update(
    'messages',
    {'state': to.name},
    where: 'id = ? AND state IN (${List.filled(from.length, '?').join(',')})',
    whereArgs: [id, ...from.map((s) => s.name)],
  );

  Future<void> putTargets(String messageId, Iterable<String> members) =>
      _db.transaction((tx) async {
        for (final id in members.toSet()) {
          await tx.insert('receipts', {
            'message_id': messageId,
            'member_id': id,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      });

  /// Records that [memberId] has the message (`delivered`, later `read`). False when nothing changed
  /// (not one of its recipients, or already at that state or beyond).
  Future<bool> markReceipt(
    String messageId,
    String memberId,
    String state,
    int at,
  ) async =>
      await _db.rawUpdate(
        "UPDATE receipts SET state = ?, at = ? WHERE message_id = ? AND member_id = ? "
        "AND (state = 'pending' OR (state = 'delivered' AND ? = 'read'))",
        [state, at, messageId, memberId, state],
      ) >
      0;

  Future<List<String>> pendingTargets(String messageId) async => [
    for (final r in await _db.query(
      'receipts',
      columns: ['member_id'],
      where: "message_id = ? AND state = 'pending'",
      whereArgs: [messageId],
    ))
      r['member_id']! as String,
  ];

  Future<bool> hasTargets(String messageId) async => (await _db.query(
    'receipts',
    columns: ['member_id'],
    where: 'message_id = ?',
    whereArgs: [messageId],
    limit: 1,
  )).isNotEmpty;

  /// Newest messages that still wait for a recipient's receipt: not delivered yet, or delivered but not read.
  Future<List<String>> messagesAwaitingReceipts({int limit = 100}) async => [
    for (final r in await _db.rawQuery(
      "SELECT DISTINCT r.message_id FROM receipts r JOIN messages m ON m.id = r.message_id "
      "WHERE r.state IN ('pending', 'delivered') ORDER BY m.created_at DESC LIMIT ?",
      [limit],
    ))
      r['message_id']! as String,
  ];

  /// My messages still waiting on someone's receipt, one row per (message, member), newest first: what a
  /// receipt tag heard in a beacon can be about (spec §5.22).
  Future<
    List<
      ({
        String messageId,
        String conversationId,
        int createdAt,
        String memberId,
        String state,
      })
    >
  >
  awaitingReceipts({int limit = 300}) async => [
    for (final r in await _db.rawQuery(
      "SELECT r.message_id, r.member_id, r.state, m.conversation_id, m.created_at FROM receipts r "
      "JOIN messages m ON m.id = r.message_id WHERE r.state IN ('pending', 'delivered') "
      "ORDER BY m.created_at DESC LIMIT ?",
      [limit],
    ))
      (
        messageId: r['message_id']! as String,
        conversationId: r['conversation_id']! as String,
        createdAt: r['created_at']! as int,
        memberId: r['member_id']! as String,
        state: r['state']! as String,
      ),
  ];

  /// The newest [limit] messages of a conversation (ids, senders, times): a "read" tag names one of them.
  Future<List<({String id, String senderId, int createdAt})>> recentIds(
    String conversationId, {
    int limit = 30,
  }) async => [
    for (final r in await _db.query(
      'messages',
      columns: ['id', 'sender_id', 'created_at'],
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'created_at DESC',
      limit: limit,
    ))
      (
        id: r['id']! as String,
        senderId: r['sender_id']! as String,
        createdAt: r['created_at']! as int,
      ),
  ];

  /// The newest message from someone else in a conversation (what "read up to" names).
  Future<String?> newestFromOthers(String conversationId, String meId) async {
    final rows = await _db.query(
      'messages',
      columns: ['id'],
      where: "conversation_id = ? AND sender_id != ? AND kind != 'system'",
      whereArgs: [conversationId, meId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['id']! as String;
  }

  /// Every recipient of my message has read it (false when it has no recipients on record).
  Future<bool> everyoneRead(String messageId) async {
    final rows = await _db.rawQuery(
      "SELECT COUNT(*) AS n, SUM(CASE WHEN state = 'read' THEN 1 ELSE 0 END) AS r FROM receipts WHERE message_id = ?",
      [messageId],
    );
    final n = (rows.single['n'] as int?) ?? 0;
    return n > 0 && ((rows.single['r'] as int?) ?? 0) == n;
  }

  // ---------------------------------------------------------------- my read receipts

  /// Marks every message from others now in [conversationId] (newest [limit]) as read by me. People's
  /// messages only: not mine, not Saarthi's answers, not notes.
  Future<void> markAllRead(
    String conversationId, {
    required String meId,
    int limit = 300,
  }) => _db.rawInsert(
    '''
      INSERT OR IGNORE INTO my_reads (message_id, conversation_id, sender_id, mesh)
      SELECT id, conversation_id, sender_id, CASE WHEN origin = 'mesh' THEN 1 ELSE 0 END FROM messages
      WHERE conversation_id = ? AND sender_id NOT IN (?, 'saarthi') AND kind NOT IN ('system', 'ai')
      ORDER BY created_at DESC LIMIT ?''',
    [conversationId, meId, limit],
  );

  /// I have read [conversationId] up to [upTo] (the newest message's time); kept until [readPointTold].
  /// Two statements, not an upsert: Android 8 to 10 ship SQLite older than 3.24.
  Future<void> readPoint(String conversationId, int upTo) => _db.transaction((
    tx,
  ) async {
    await tx.rawInsert(
      'INSERT OR IGNORE INTO read_points (conversation_id, up_to) VALUES (?, ?)',
      [conversationId, upTo],
    );
    await tx.rawUpdate(
      'UPDATE read_points SET up_to = MAX(up_to, ?) WHERE conversation_id = ?',
      [upTo, conversationId],
    );
  });

  /// Read points the server has not been told yet.
  Future<Map<String, int>> readPoints() async => {
    for (final r in await _db.query('read_points'))
      r['conversation_id']! as String: r['up_to']! as int,
  };

  /// The server has [upTo]: the point goes, unless the user has read further since.
  Future<void> readPointTold(String conversationId, int upTo) => _db.delete(
    'read_points',
    where: 'conversation_id = ? AND up_to <= ?',
    whereArgs: [conversationId, upTo],
  );

  /// Read messages whose receipt has not reached the server, for one conversation or all of them.
  Future<List<({String id, String conversationId, String senderId})>>
  readsOwedOnline({String? conversationId}) async => [
    for (final r in await _db.query(
      'my_reads',
      where: conversationId == null
          ? 'online_sent = 0'
          : 'online_sent = 0 AND conversation_id = ?',
      whereArgs: conversationId == null ? null : [conversationId],
    ))
      (
        id: r['message_id']! as String,
        conversationId: r['conversation_id']! as String,
        senderId: r['sender_id']! as String,
      ),
  ];

  /// Read messages that came over Bluetooth and whose receipt has not gone back over Bluetooth.
  Future<List<({String id, String senderId})>> readsOwedNearby(
    String conversationId,
  ) async => [
    for (final r in await _db.query(
      'my_reads',
      where: 'nearby_sent = 0 AND mesh = 1 AND conversation_id = ?',
      whereArgs: [conversationId],
    ))
      (id: r['message_id']! as String, senderId: r['sender_id']! as String),
  ];

  Future<void> readsSent(Iterable<String> messageIds, {required bool online}) =>
      _db.transaction((tx) async {
        for (final id in messageIds) {
          await tx.update(
            'my_reads',
            {online ? 'online_sent' : 'nearby_sent': 1},
            where: 'message_id = ?',
            whereArgs: [id],
          );
        }
      });

  Future<void> setMeshItem(String messageId, String meshId) => _db.insert(
    'mesh_items',
    {'message_id': messageId, 'mesh_id': meshId},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  /// This user's messages in [conversationId] that are on the air over Bluetooth (message id -> mailbox item).
  Future<Map<String, String>> meshItemsIn(String conversationId, String senderId) async {
    final rows = await _db.rawQuery(
      'SELECT mi.message_id, mi.mesh_id FROM mesh_items mi JOIN messages m ON m.id = mi.message_id '
      'WHERE m.conversation_id = ? AND m.sender_id = ?',
      [conversationId, senderId],
    );
    return {for (final r in rows) r['message_id']! as String: r['mesh_id']! as String};
  }

  Future<String?> meshItem(String messageId) async {
    final rows = await _db.query(
      'mesh_items',
      where: 'message_id = ?',
      whereArgs: [messageId],
    );
    return rows.isEmpty ? null : rows.single['mesh_id']! as String;
  }

  Future<void> clearMeshItem(String messageId) =>
      _db.delete('mesh_items', where: 'message_id = ?', whereArgs: [messageId]);

  /// When the next outbox row that can be tried on a timer is due (rows waiting for the network, with
  /// `next_at >= never`, are not timer work).
  Future<int?> nextAttemptAt(int never) async {
    final rows = await _db.rawQuery(
      'SELECT MIN(next_at) AS n FROM outbox WHERE next_at < ?',
      [never],
    );
    return rows.first['n'] as int?;
  }

  // ---------------------------------------------------------------- outbox

  Future<void> enqueue(String messageId) => _db.insert('outbox', {
    'message_id': messageId,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);

  /// Messages whose next attempt is due, oldest first.
  Future<List<({String id, int attempts})>> due(int now) async {
    final rows = await _db.rawQuery(
      '''
      SELECT o.message_id, o.attempts FROM outbox o JOIN messages m ON m.id = o.message_id
      WHERE o.next_at <= ? ORDER BY m.created_at''',
      [now],
    );
    return [
      for (final r in rows)
        (id: r['message_id']! as String, attempts: r['attempts']! as int),
    ];
  }

  Future<void> retryAt(String messageId, int attempts, int nextAt) =>
      _db.update(
        'outbox',
        {'attempts': attempts, 'next_at': nextAt},
        where: 'message_id = ?',
        whereArgs: [messageId],
      );

  Future<void> dequeue(String messageId) =>
      _db.delete('outbox', where: 'message_id = ?', whereArgs: [messageId]);
}
