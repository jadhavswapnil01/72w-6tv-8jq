// lib/features/chat/typing.dart
//
// "Abhinav is typing" (spec §5.21): who is typing where, heard from the backend's live stream or from
// phones nearby, and a throttle so typing sends a signal at most every few seconds.
import 'dart:async';

/// Who is typing in which conversation: conversation id -> member id -> name.
typedef Typists = Map<String, Map<String, String>>;

/// Remembers who is typing. A signal counts for [ttl] (or the ttl it came with: a beacon tag is heard
/// every second or so, so it lapses sooner); a "stopped", or that person's message arriving ([stopped]),
/// ends it at once.
class TypingTracker {
  TypingTracker({this.ttl = const Duration(seconds: 6)});

  final Duration ttl;
  final _who = <String, Map<String, ({String name, Timer timer})>>{};
  final _out = StreamController<Typists>.broadcast();

  Stream<Typists> get changes => _out.stream;

  Typists get now => {
    for (final e in _who.entries)
      if (e.value.isNotEmpty)
        e.key: {for (final p in e.value.entries) p.key: p.value.name},
  };

  void heard(
    String conversationId,
    String memberId, {
    String? name,
    Duration? ttl,
  }) {
    final people = _who[conversationId] ??= {};
    final before = people.remove(memberId);
    before?.timer.cancel();
    final shown = (name == null || name.trim().isEmpty)
        ? (before?.name ?? 'Someone')
        : name.trim();
    people[memberId] = (
      name: shown,
      timer: Timer(ttl ?? this.ttl, () => stopped(conversationId, memberId)),
    );
    if (before == null || before.name != shown) _emit();
  }

  void stopped(String conversationId, String memberId) {
    final people = _who[conversationId];
    final gone = people?.remove(memberId);
    if (gone == null) return;
    gone.timer.cancel();
    if (people!.isEmpty) _who.remove(conversationId);
    _emit();
  }

  void _emit() {
    if (!_out.isClosed) _out.add(now);
  }

  void dispose() {
    for (final people in _who.values) {
      for (final p in people.values) {
        p.timer.cancel();
      }
    }
    _who.clear();
    unawaited(_out.close());
  }
}

/// Turns keystrokes into "typing" signals: at most one per conversation every [every], and one
/// "stopped" when the user pauses for [idle], clears the box, sends or leaves after having said "typing".
class TypingThrottle {
  TypingThrottle(
    this._send, {
    this.every = const Duration(seconds: 3),
    this.idle = const Duration(seconds: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Future<void> Function(String conversationId, bool on) _send;
  final Duration every;
  final Duration idle;
  final DateTime Function() _clock;
  final _last = <String, DateTime>{};
  final _pause = <String, Timer>{};

  void keystroke(String conversationId) {
    _pause.remove(conversationId)?.cancel();
    _pause[conversationId] = Timer(idle, () {
      _pause.remove(conversationId);
      stop(conversationId);
    });
    final now = _clock();
    final last = _last[conversationId];
    if (last != null && now.difference(last) < every) return;
    _last[conversationId] = now;
    unawaited(_send(conversationId, true));
  }

  void stop(String conversationId) {
    _pause.remove(conversationId)?.cancel();
    if (_last.remove(conversationId) == null) return; // never said "typing"
    unawaited(_send(conversationId, false));
  }

  void dispose() {
    for (final t in _pause.values) {
      t.cancel();
    }
    _pause.clear();
  }
}

/// The words before the dots: "typing" in a direct chat; "Abhinav is typing", "Abhinav and Riya are
/// typing" or "3 people are typing" in a group. Null when nobody is.
String? typingLabel(Iterable<String> names, {required bool group}) {
  final list = names.toList();
  if (list.isEmpty) return null;
  if (!group) return 'typing';
  return switch (list.length) {
    1 => '${list.single} is typing',
    2 => '${list[0]} and ${list[1]} are typing',
    _ => '${list.length} people are typing',
  };
}
