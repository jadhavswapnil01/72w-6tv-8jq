import 'dart:convert';
import 'dart:typed_data';

import 'package:saarthi_core/saarthi_core.dart';

import '../crypto/chat_crypto.dart';
import '../data/chat_models.dart';
import 'relay_duty.dart';

/// What the tracker keeps per message.
class RelayRow {
  RelayRow({
    required this.messageId,
    required this.conversationId,
    required this.members,
    required this.haveBits,
    required this.remainingAtReceipt,
    required this.isSender,
    required this.itemIds,
    required this.secret,
    this.done = false,
  });

  final String messageId;
  final String conversationId;
  final List<String> members;
  Uint8List haveBits;
  final Set<String>? remainingAtReceipt;
  final bool isSender;
  final List<String> itemIds;
  final Uint8List secret;
  bool done;
}

abstract interface class RelayStore {
  Future<RelayRow?> get(String messageId);

  Future<void> put(RelayRow row);
}

/// The two native calls the tracker makes.
abstract interface class RelayPort {
  Future<void> setDuty(List<({Uint8List itemId, bool active})> duties);

  Future<void> publishDone(Uint8List itemId, Uint8List secret);
}

class DeviceRelayPort implements RelayPort {
  const DeviceRelayPort();

  @override
  Future<void> setDuty(List<({Uint8List itemId, bool active})> duties) =>
      SaarthiCore.setChatDuty([for (final d in duties) ChatDuty(itemId: d.itemId, active: d.active)]);

  @override
  Future<void> publishDone(Uint8List itemId, Uint8List secret) => SaarthiCore.publishDone(itemId, secret);
}

/// Follows who has each message and tells the radio whether to keep carrying it. When everyone has it, the
/// phone that sees that says DONE, and every holder lets go.
class RelayTracker {
  RelayTracker({
    required this.meId,
    required this.store,
    required this.port,
    required this.recipientsOf,
    required this.keyFor,
  });

  final String meId;
  final RelayStore store;
  final RelayPort port;

  /// The people a message in this conversation is for, without the sender.
  final List<String> Function(String conversationId, String senderId) recipientsOf;
  final List<int>? Function(String conversationId) keyFor;

  static String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  /// This phone sent [m]; its pieces are [itemIds] (hex) and ending it takes [doneSecret].
  Future<void> onSent(ChatMessage m, List<String> itemIds, Uint8List doneSecret) async {
    final members = recipientsOf(m.conversationId, meId);
    final row = RelayRow(
      messageId: m.id,
      conversationId: m.conversationId,
      members: [...members]..sort(),
      haveBits: HaveSet(members).bits,
      remainingAtReceipt: null,
      isSender: true,
      itemIds: itemIds,
      secret: doneSecret,
    );
    await _apply(row);
  }

  /// This phone received [m] from its sender, who said [haveFromSender] have it.
  Future<void> onReceived(ChatMessage m, Set<String> haveFromSender) async {
    final key = keyFor(m.conversationId);
    if (key == null) return;
    final members = recipientsOf(m.conversationId, m.senderId);
    final set = HaveSet(members)..add(meId);
    for (final h in haveFromSender) {
      set.add(h);
    }
    final remaining = {for (final r in members) r}
      ..removeAll(set.have)
      ..remove(meId);
    final row = RelayRow(
      messageId: m.id,
      conversationId: m.conversationId,
      members: [...members]..sort(),
      haveBits: set.bits,
      remainingAtReceipt: remaining,
      isSender: false,
      itemIds: [_hex(ChatCrypto.itemId(m.id))],
      secret: ChatCrypto.doneSecret(key, m.id),
    );
    await _apply(row);
  }

  /// An ack for [messageId] carrying the acker's have-set as [bits] over the conversation's members.
  Future<void> onAck(String conv, String messageId, Uint8List bits) async {
    final row = await store.get(messageId);
    if (row == null || row.done) return;
    final set = HaveSet(row.members)..merge(row.haveBits)..merge(bits);
    row.haveBits = set.bits;
    await _apply(row);
  }

  /// [have] (by id) got [messageId], as the server's receipts say or as a plain ack from them says.
  Future<void> onServerReceipts(String messageId, Set<String> have) async {
    final row = await store.get(messageId);
    if (row == null || row.done) return;
    final set = HaveSet(row.members)..merge(row.haveBits);
    for (final h in have) {
      set.add(h);
    }
    row.haveBits = set.bits;
    await _apply(row);
  }

  Future<void> _apply(RelayRow row) async {
    final recipients = row.members.toSet();
    final have = (HaveSet(row.members)..merge(row.haveBits)).have;
    final finished = RelayDutyPolicy.complete(recipients, have);
    final on = RelayDutyPolicy.onDuty(
      recipients: recipients,
      have: have,
      remainingAtReceipt: row.remainingAtReceipt,
      isSender: row.isSender,
    );
    if (finished && !row.done) {
      row.done = true;
      for (final id in row.itemIds) {
        await port.publishDone(Uint8List.fromList(_unhex(id)), row.secret);
      }
    }
    await store.put(row);
    await port.setDuty([for (final id in row.itemIds) (itemId: Uint8List.fromList(_unhex(id)), active: on)]);
  }

  static List<int> _unhex(String s) => [for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];

  /// The row as stored: used by the database store.
  static Map<String, Object?> toMap(RelayRow r) => {
    'message_id': r.messageId,
    'conversation_id': r.conversationId,
    'members': jsonEncode(r.members),
    'have_bits': r.haveBits,
    'remaining_at_receipt': r.remainingAtReceipt == null ? null : jsonEncode(r.remainingAtReceipt!.toList()),
    'is_sender': r.isSender ? 1 : 0,
    'item_ids': jsonEncode(r.itemIds),
    'secret': r.secret,
    'done': r.done ? 1 : 0,
  };

  static RelayRow fromMap(Map<String, Object?> m) => RelayRow(
    messageId: m['message_id']! as String,
    conversationId: m['conversation_id']! as String,
    members: (jsonDecode(m['members']! as String) as List).cast<String>(),
    haveBits: Uint8List.fromList((m['have_bits']! as List).cast<int>()),
    remainingAtReceipt: m['remaining_at_receipt'] == null
        ? null
        : (jsonDecode(m['remaining_at_receipt']! as String) as List).cast<String>().toSet(),
    isSender: m['is_sender'] == 1,
    itemIds: (jsonDecode(m['item_ids']! as String) as List).cast<String>(),
    secret: Uint8List.fromList((m['secret']! as List).cast<int>()),
    done: m['done'] == 1,
  );
}
