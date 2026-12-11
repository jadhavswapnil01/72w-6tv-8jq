import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/voice/voice_player.dart';

class FakeOut implements AudioOut {
  final calls = <String>[];
  final _position = StreamController<Duration>.broadcast();
  final _done = StreamController<void>.broadcast();

  @override
  Stream<Duration> get position => _position.stream;

  @override
  Stream<void> get completed => _done.stream;

  void at(Duration d) => _position.add(d);
  void finish() => _done.add(null);

  @override
  Future<void> play(String path) async => calls.add('play $path');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> resume() async => calls.add('resume');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> dispose() async {}
}

ChatMessage voice(String id, {String? path}) => ChatMessage(
  id: id,
  conversationId: 'g-1',
  senderId: 'ravi',
  kind: ChatKind.voice,
  mediaId: 'media-$id',
  mediaPath: path,
  durationMs: 8000,
  origin: ChatOrigin.online,
  createdAt: 1,
  state: DeliveryState.received,
);

void main() {
  late FakeOut out;
  late VoicePlayer player;
  late List<String> fetched;

  setUp(() {
    out = FakeOut();
    fetched = [];
    player = VoicePlayer(
      out: out,
      file: (m) async {
        if (m.mediaPath != null) return m.mediaPath;
        if (m.id == 'gone') return null;
        fetched.add(m.id);
        return '/cache/${m.id}.m4a';
      },
    );
    addTearDown(player.dispose);
  });

  test('tap plays, tap again pauses, and again carries on', () async {
    await player.toggle(voice('a', path: '/a.m4a'));
    expect(
      player.now.value,
      isA<VoicePlayback>().having((p) => p.playing, 'playing', isTrue),
    );
    await player.toggle(voice('a', path: '/a.m4a'));
    expect(player.now.value!.playing, isFalse);
    await player.toggle(voice('a', path: '/a.m4a'));
    expect(out.calls, ['play /a.m4a', 'pause', 'resume']);
  });

  test('a note not on the phone is fetched once, then played', () async {
    await player.toggle(voice('b'));
    expect(fetched, ['b']);
    expect(out.calls, ['play /cache/b.m4a']);
  });

  test('one note at a time: starting another stops the first', () async {
    await player.toggle(voice('a', path: '/a.m4a'));
    await player.toggle(voice('c', path: '/c.m4a'));
    expect(out.calls, ['play /a.m4a', 'stop', 'play /c.m4a']);
    expect(player.now.value!.messageId, 'c');
  });

  test(
    'progress follows playback and the note goes back to the start when it ends',
    () async {
      await player.toggle(voice('a', path: '/a.m4a'));
      out.at(const Duration(seconds: 3));
      await pumpEventQueue();
      expect(player.now.value!.position, const Duration(seconds: 3));
      out.finish();
      await pumpEventQueue();
      expect(player.now.value, isNull);
    },
  );

  test('a note that cannot be fetched says so instead of playing', () async {
    await player.toggle(voice('gone'));
    expect(out.calls, isEmpty);
    expect(player.failed.value, 'gone');
  });
}
