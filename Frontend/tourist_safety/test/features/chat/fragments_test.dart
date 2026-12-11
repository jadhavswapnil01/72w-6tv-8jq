import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/transport/fragments.dart';

void main() {
  Uint8List bytes(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) i % 251]);

  test('96 KiB splits into 12 fragments', () => expect(FragmentSplitter.split(Uint8List(96 * 1024)).length, 12));

  test('a small message is one piece', () => expect(FragmentSplitter.split(bytes(100)).length, 1));

  test('reassembles in any order', () {
    final whole = bytes(30000);
    final parts = FragmentSplitter.split(whole);
    final a = FragmentAssembler();
    Uint8List? out;
    for (final i in [3, 0, 2, 1].where((i) => i < parts.length)) {
      out = a.add('item', i, parts.length, parts[i]);
    }
    expect(out, whole);
  });

  test('drops a message idle for 30 min', () {
    var now = DateTime(2026, 12, 10, 12);
    final a = FragmentAssembler(now: () => now);
    final parts = FragmentSplitter.split(bytes(20000)); // 3 pieces
    expect(a.add('x', 0, 3, parts[0]), isNull);
    now = now.add(const Duration(minutes: 31));
    expect(a.add('x', 1, 3, parts[1]), isNull);
    expect(a.add('x', 2, 3, parts[2]), isNull, reason: 'the first piece is gone, so it never completes');
  });

  test('refuses a 17th message in progress', () {
    final a = FragmentAssembler();
    for (var i = 0; i < 16; i++) {
      expect(a.add('m$i', 0, 2, bytes(10)), isNull);
    }
    expect(a.add('m16', 0, 2, bytes(10)), isNull);
    expect(a.add('m16', 1, 2, bytes(10)), isNull, reason: 'm16 was refused, so it cannot complete');
    expect(a.add('m0', 1, 2, bytes(10)), isNotNull, reason: 'an admitted message still completes');
  });
}
