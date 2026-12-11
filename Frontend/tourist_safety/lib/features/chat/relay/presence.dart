import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;

/// Presence (spec §5.22): while offline with group proximity on, a phone shows a 4-byte tag in its chat beacon.
/// The tag is keyed by the group's key and changes every 15 minutes, so only group members can tell who it is.
Uint8List presenceTag(List<int> groupKey, String memberId, int window) {
  final mac = hash.Hmac(hash.sha256, groupKey).convert(utf8.encode('presence|$memberId|$window'));
  return Uint8List.fromList(mac.bytes.sublist(0, 4));
}

int presenceWindow(DateTime utc) => utc.millisecondsSinceEpoch ~/ 900000;

/// Who a heard tag belongs to, among [members] of the groups in [groupKeys] (group id to key). Windows `w-1..w+1`
/// are tried so a tag heard near a boundary, or from a slightly wrong clock, still matches.
String? whoIs(Uint8List tag, Map<String, List<int>> groupKeys, List<String> members, DateTime now) {
  final w = presenceWindow(now.toUtc());
  for (final key in groupKeys.values) {
    for (final m in members) {
      for (final dw in const [0, -1, 1]) {
        final t = presenceTag(key, m, w + dw);
        if (t[0] == tag[0] && t[1] == tag[1] && t[2] == tag[2] && t[3] == tag[3]) return m;
      }
    }
  }
  return null;
}

/// How close a phone heard by Bluetooth is, in words (never a distance: signal strength is not one).
String presenceBand(int rssi) => rssi > -70 ? 'very near' : (rssi >= -85 ? 'near' : 'in range');
