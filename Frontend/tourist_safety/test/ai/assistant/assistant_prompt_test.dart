import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_prompt.dart';
import 'package:tourist_safety/features/ai/rag/kb_chunker.dart';

KbChunk c(int i, String text) => KbChunk(id: 'pune-$i', city: 'Pune', section: 's', text: text);

void main() {
  test('the system prompt names Saarthi, keeps answers short and points to 112', () {
    final s = localSystemPrompt();
    expect(s, contains('Saarthi'));
    expect(s, contains('112'));
    expect(s, isNot(contains(RegExp(r'[\u{1F300}-\u{1FAFF}]', unicode: true))));
  });

  test('guide passages come before the question, numbered', () {
    final p = localPrompt('Where is a hospital?', [c(0, 'Ruby Hall Clinic is open 24 hours.'), c(1, 'Call 108 for an ambulance.')]);
    expect(p, contains('[1] Ruby Hall Clinic is open 24 hours.'));
    expect(p, contains('[2] Call 108 for an ambulance.'));
    expect(p.indexOf('[1]'), lessThan(p.indexOf('Where is a hospital?')));
  });

  test('without passages the prompt is the question', () {
    expect(localPrompt('  Hello  ', const []), 'Hello');
  });

  test('passages stop at the context budget, whole passages only', () {
    final long = List.generate(10, (i) => c(i, 'x' * 900));
    final p = localPrompt('q', long);
    expect(p.length, lessThanOrEqualTo(localContextBudgetChars + 200));
    expect(p, contains('[2]'));
    expect(p, isNot(contains('[3]')));
  });
}
