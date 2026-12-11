import 'dart:typed_data';

/// Which of a conversation's members are known to have a message. [members] are the people who should get it,
/// sorted; the sender is not one of them. Wire form: one bit per member, least significant bit first, in member
/// order; with more than 64 members, the sorted list of the members' indexes as big-endian u16 (smaller when few
/// have it, which is the common case in a big group).
class HaveSet {
  HaveSet(List<String> members) : members = ([...members]..sort());

  final List<String> members;
  final _have = <int>{};

  bool get _asList => members.length > 64;

  void add(String id) {
    final i = members.indexOf(id);
    if (i >= 0) _have.add(i);
  }

  Set<String> get have => {for (final i in _have) members[i]};

  Uint8List get bits {
    if (_asList) {
      final sorted = _have.toList()..sort();
      final out = ByteData(sorted.length * 2);
      for (var k = 0; k < sorted.length; k++) {
        out.setUint16(k * 2, sorted[k]);
      }
      return out.buffer.asUint8List();
    }
    final out = Uint8List((members.length + 7) ~/ 8);
    for (final i in _have) {
      out[i >> 3] |= 1 << (i & 7);
    }
    return out;
  }

  /// Adds what [other] (another phone's [bits] over the same members) says.
  void merge(Uint8List other) {
    if (_asList) {
      final d = ByteData.sublistView(other);
      for (var k = 0; k + 1 < other.length; k += 2) {
        final i = d.getUint16(k);
        if (i < members.length) _have.add(i);
      }
      return;
    }
    for (var i = 0; i < members.length; i++) {
      final byte = i >> 3;
      if (byte < other.length && other[byte] & (1 << (i & 7)) != 0) _have.add(i);
    }
  }
}

/// Who keeps carrying a message that is not for them, so the effort stays in proportion (chat v3).
abstract final class RelayDutyPolicy {
  /// Whether this phone should still carry the message actively.
  ///
  /// - The sender stops once half of the [recipients] have it.
  /// - A recipient stops once half of the people who still lacked it when this phone received it
  ///   ([remainingAtReceipt]) have it: others took over. When only one person lacked it, that person is carried
  ///   to until they have it. (Stopping at the first taker starves a big group: the simulator shows 59% delivery
  ///   at 30 members.)
  /// - Everyone stops when [complete].
  static bool onDuty({
    required Set<String> recipients,
    required Set<String> have,
    required Set<String>? remainingAtReceipt,
    required bool isSender,
  }) {
    if (complete(recipients, have)) return false;
    if (isSender) {
      final got = have.intersection(recipients).length;
      return got * 2 < recipients.length;
    }
    if (remainingAtReceipt == null || remainingAtReceipt.isEmpty) return remainingAtReceipt == null;
    return remainingAtReceipt.intersection(have).length * 2 < remainingAtReceipt.length;
  }

  static bool complete(Set<String> recipients, Set<String> have) =>
      recipients.isNotEmpty && recipients.every(have.contains);
}
