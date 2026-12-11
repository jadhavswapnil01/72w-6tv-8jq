import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/relay/relay_duty.dart';

/// Phones meeting at random (Poisson, 6 an hour per pair) for a day, carrying one message under
/// [RelayDutyPolicy] with DONE and the native 2 h duty cap: it must arrive, cost little battery, and stop.
class _Phone {
  _Phone(this.id);
  final String id;
  bool holds = false;
  bool isSender = false;
  Set<String> have = {};
  Set<String>? remaining;
  DateTime? dutyStart;
  Duration dutyTotal = Duration.zero;
  bool doneKnown = false;
  bool onDuty = false;

  void startDuty(DateTime t) {
    if (!onDuty) {
      onDuty = true;
      dutyStart = t;
    }
  }

  void stopDuty(DateTime t) {
    if (onDuty) {
      onDuty = false;
      dutyTotal += t.difference(dutyStart!);
    }
  }
}

({double delivery, double meanDutyMin, bool stopped}) simulate(int n, int seed) {
  final rnd = Random(seed);
  final t0 = DateTime(2026, 12, 10);
  final end = t0.add(const Duration(hours: 24));
  final phones = [for (var i = 0; i < n; i++) _Phone('p$i')];
  final sender = phones[0]
    ..holds = true
    ..isSender = true
    ..have = {}
    ..startDuty(t0);
  final recipients = {for (final p in phones.skip(1)) p.id};
  const rate = 6.0; // per hour per pair
  final events = <(DateTime, int, int)>[];
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      var t = t0;
      while (true) {
        t = t.add(Duration(milliseconds: (-log(1 - rnd.nextDouble()) / rate * 3600000).round()));
        if (t.isAfter(end)) break;
        events.add((t, i, j));
      }
    }
  }
  events.sort((a, b) => a.$1.compareTo(b.$1));
  var doneAt = DateTime(0);
  var anyDone = false;
  final metDoneKnower = <String>{};

  void refresh(_Phone p, DateTime t) {
    if (!p.holds) return;
    if (p.dutyStart != null && p.onDuty && t.difference(p.dutyStart!) > const Duration(hours: 2)) p.stopDuty(t);
    final off = p.doneKnown ||
        !RelayDutyPolicy.onDuty(recipients: recipients, have: p.have, remainingAtReceipt: p.remaining, isSender: p.isSender);
    if (off) p.stopDuty(t);
    if (!anyDone && RelayDutyPolicy.complete(recipients, p.have)) {
      anyDone = true;
      doneAt = t;
      p.doneKnown = true;
      p.stopDuty(t);
    }
  }

  for (final (t, i, j) in events) {
    final a = phones[i], b = phones[j];
    // They compare notes: who has it, and whether it is finished.
    final merged = {...a.have, ...b.have};
    if (a.holds) a.have = {...merged};
    if (b.holds) b.have = {...merged};
    if (a.doneKnown || b.doneKnown) {
      for (final p in [a, b]) {
        if (!p.doneKnown && p.holds) {
          p.doneKnown = true;
          p.stopDuty(t);
        }
        if (p.holds && anyDone) metDoneKnower.add(p.id);
      }
    }
    for (final (from, to) in [(a, b), (b, a)]) {
      if (from.holds && from.onDuty && !to.holds && !from.doneKnown) {
        to.holds = true;
        to.have = {...from.have, to.id};
        from.have = {...from.have, to.id};
        to.remaining = {for (final r in recipients) r}..removeAll(to.have);
        to.startDuty(t);
      }
    }
    refresh(a, t);
    refresh(b, t);
  }
  for (final p in phones) {
    p.stopDuty(end);
  }
  final got = phones.skip(1).where((p) => p.holds).length;
  final stopped = phones.where((p) => p.holds && metDoneKnower.contains(p.id)).every((p) => !p.onDuty);
  expect(sender.holds, isTrue);
  return (
    delivery: got / (n - 1),
    meanDutyMin: phones.fold<int>(0, (s, p) => s + p.dutyTotal.inMinutes) / n,
    stopped: stopped,
  );
}

void main() {
  for (final n in [2, 5, 10, 30]) {
    test('relay with $n members delivers, stays cheap and stops after DONE', () {
      final r = simulate(n, 7 + n);
      expect(r.delivery, greaterThanOrEqualTo(0.95));
      expect(r.meanDutyMin, lessThanOrEqualTo(120));
      expect(r.stopped, isTrue);
    });
  }
}
