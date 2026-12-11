import 'dart:typed_data';

/// Cuts a sealed envelope into pieces small enough for one Bluetooth fetch each (chat v3).
abstract final class FragmentSplitter {
  /// 96 KiB is the most a message may be; at 8 KiB a piece that is 12 pieces.
  static const maxMessage = 96 * 1024;

  static List<Uint8List> split(Uint8List sealed, {int max = 8192}) {
    if (sealed.length <= max) return [sealed];
    return [
      for (var at = 0; at < sealed.length; at += max)
        Uint8List.sublistView(sealed, at, at + max > sealed.length ? sealed.length : at + max),
    ];
  }
}

/// Puts pieces back together, in any order. Bounded: at most [maxMessages] messages in progress, [maxBytes] held
/// in all, and a message not finished within [timeout] of its first piece is dropped.
class FragmentAssembler {
  FragmentAssembler({
    DateTime Function()? now,
    this.maxMessages = 16,
    this.maxBytes = 2 << 20,
    this.timeout = const Duration(minutes: 30),
  }) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final int maxMessages;
  final int maxBytes;
  final Duration timeout;
  final _open = <String, _Partial>{};

  /// The whole message once its last piece arrives; null while pieces are missing, or when the piece is refused
  /// (a message too many in progress, too many bytes held, a piece that disagrees with the others).
  Uint8List? add(String itemId, int index, int count, Uint8List part) {
    if (count <= 1) return part;
    if (index < 0 || index >= count) return null;
    final t = _now();
    _open.removeWhere((_, p) => t.difference(p.first) > timeout);
    var p = _open[itemId];
    if (p == null) {
      if (_open.length >= maxMessages) return null;
      p = _open[itemId] = _Partial(count, t);
    }
    if (p.count != count) return null;
    if (p.parts[index] == null) {
      if (_held + part.length > maxBytes) return null;
      p.parts[index] = part;
    }
    if (p.parts.any((e) => e == null)) return null;
    _open.remove(itemId);
    final all = BytesBuilder(copy: false);
    for (final part in p.parts) {
      all.add(part!);
    }
    return all.toBytes();
  }

  int get _held => _open.values.fold(0, (a, p) => a + p.bytes);
}

class _Partial {
  _Partial(this.count, this.first) : parts = List.filled(count, null);

  final int count;
  final DateTime first;
  final List<Uint8List?> parts;

  int get bytes => parts.fold(0, (a, e) => a + (e?.length ?? 0));
}
