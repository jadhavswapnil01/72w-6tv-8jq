import 'dart:math' as math;

typedef MemberFix = ({String id, String name, double lat, double lon, DateTime at});

enum ProximityKind { far, backTogether, lostContact }

class ProximityEvent {
  const ProximityEvent(this.kind, this.member, this.meters);

  final ProximityKind kind;
  final MemberFix member;

  /// Distance in metres (null for lost contact).
  final double? meters;
}

double distanceM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a.toDouble()));
}

/// Tells, update by update, who just went beyond [limitM] from the user, who came back, and who went silent.
class ProximityMonitor {
  ProximityMonitor({
    required this.limitM,
    this.deadBand = 0.15,
    this.confirmations = 2,
    this.staleAfter = const Duration(minutes: 5),
  });

  final double limitM;
  final double deadBand;
  final int confirmations;
  final Duration staleAfter;

  final _beyond = <String, int>{};
  final _alerted = <String>{};
  final _silent = <String>{};
  final _heardAt = <String, DateTime>{};

  /// A member's Bluetooth presence tag was heard: they are near, so their last server fix being old is not lost contact.
  void heard(String memberId, DateTime now) {
    _heardAt[memberId] = now;
    _silent.remove(memberId);
  }

  List<ProximityEvent> update(({double lat, double lon}) me, Iterable<MemberFix> members, DateTime now) {
    final out = <ProximityEvent>[];
    final seen = <String>{};
    for (final m in members) {
      seen.add(m.id);
      final heardAt = _heardAt[m.id];
      final heardRecently = heardAt != null && now.difference(heardAt) <= staleAfter;
      if (now.difference(m.at) > staleAfter && !heardRecently) {
        if (_silent.add(m.id)) out.add(ProximityEvent(ProximityKind.lostContact, m, null));
        _beyond.remove(m.id);
        continue;
      }
      _silent.remove(m.id);
      final d = distanceM(me.lat, me.lon, m.lat, m.lon);
      if (d > limitM) {
        final n = (_beyond[m.id] ?? 0) + 1;
        _beyond[m.id] = n;
        if (n >= confirmations && _alerted.add(m.id)) out.add(ProximityEvent(ProximityKind.far, m, d));
      } else if (d <= limitM * (1 - deadBand)) {
        _beyond.remove(m.id);
        if (_alerted.remove(m.id)) out.add(ProximityEvent(ProximityKind.backTogether, m, d));
      }
    }
    _beyond.removeWhere((id, _) => !seen.contains(id));
    _alerted.removeWhere((id) => !seen.contains(id));
    _silent.removeWhere((id) => !seen.contains(id));
    return out;
  }
}
