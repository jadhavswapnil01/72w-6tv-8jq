import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/assistant/danger.dart';

void main() {
  // The server is tried with the same sentences (Backend/test/test_chat_route.py).
  test('danger is heard without internet in the words people use, and a request for help is not danger', () {
    final said = jsonDecode(File('../../Backend/test/danger.json').readAsStringSync()) as Map<String, dynamic>;
    expect([for (final s in said['yes'] as List) if (!inDanger(s as String)) s], isEmpty);
    expect([for (final s in said['no'] as List) if (inDanger(s as String)) s], isEmpty);
  });
}
