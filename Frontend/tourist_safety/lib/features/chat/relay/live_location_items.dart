import 'dart:convert';
import 'dart:typed_data';

/// A group member's position as a small sealed item (type `loc`), carried over Bluetooth for [ttl] and [hops] hops.
class LiveLocationItem {
  const LiveLocationItem({
    required this.sender,
    required this.seq,
    required this.lat,
    required this.lon,
    required this.acc,
    required this.t,
  });

  static const ttl = Duration(minutes: 15);
  static const hops = 3;

  final String sender;
  final int seq;
  final double lat;
  final double lon;
  final double acc;
  final int t;

  Uint8List encode() => Uint8List.fromList(
    utf8.encode(jsonEncode({'v': 3, 'type': 'loc', 'sender': sender, 'seq': seq, 'lat': lat, 'lon': lon, 'acc': acc, 't': t})),
  );

  static LiveLocationItem? decode(List<int> bytes) {
    try {
      final j = jsonDecode(utf8.decode(bytes));
      if (j is! Map || j['v'] != 3 || j['type'] != 'loc') return null;
      return LiveLocationItem(
        sender: j['sender'] as String,
        seq: (j['seq'] as num).toInt(),
        lat: (j['lat'] as num).toDouble(),
        lon: (j['lon'] as num).toDouble(),
        acc: (j['acc'] as num).toDouble(),
        t: (j['t'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  bool expired(DateTime now) => now.millisecondsSinceEpoch - t > ttl.inMilliseconds;
}

/// Latest position per sender: a newer `seq` replaces the older, an older or equal one is ignored.
class LiveLocationBoard {
  final _latest = <String, LiveLocationItem>{};

  /// True when [item] was kept (new sender or a newer seq).
  bool offer(LiveLocationItem item) {
    final have = _latest[item.sender];
    if (have != null && have.seq >= item.seq) return false;
    _latest[item.sender] = item;
    return true;
  }

  List<LiveLocationItem> current(DateTime now) => _latest.values.where((i) => !i.expired(now)).toList();
}
