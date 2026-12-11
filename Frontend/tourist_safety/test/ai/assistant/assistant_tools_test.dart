import 'package:flutter_edge_ai/flutter_edge_ai.dart' show FunctionCallResponse;
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_prefs.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_tools.dart';
import 'package:tourist_safety/features/ai/assistant/local_llm.dart';

void main() {
  final dialed = <String>[];
  final tools = AssistantTools(
    ToolHost(
      searchGuide: (q) async => q == 'nothing' ? [] : ['Ruby Hall is a hospital.'],
      currentCity: () async => 'Pune',
      dial: (n) async {
        dialed.add(n);
        return true;
      },
      openMap: (d) async => true,
    ),
  );
  FunctionCallResponse call(String name, Map<String, dynamic> args) => FunctionCallResponse(name: name, args: args);

  test('only listed emergency numbers get a call card, and only a tap dials', () async {
    expect((await tools.run(call('call_emergency_number', {'number': '9876543210'})))['error'], isNotNull);
    final outcome = await tools.execute(call('call_emergency_number', {'number': '112'}));
    expect(outcome.card!.actionLabel, 'Call');
    expect(dialed, isEmpty, reason: 'nothing is dialed until the traveller taps');
    await outcome.card!.action();
    expect(dialed, ['112']);
  });

  test('a lookup returns passages, or says the guide has nothing', () async {
    expect((await tools.run(call('search_city_guide', {'query': 'hospital'})))['passages'], isNotEmpty);
    expect((await tools.run(call('search_city_guide', {'query': 'nothing'})))['result'], contains('nothing'));
    expect((await tools.run(call('search_city_guide', {'query': ' '})))['error'], isNotNull);
  });

  test('an unknown tool comes back as an error the model can read', () async {
    expect((await tools.run(call('delete_everything', {})))['error'], contains('Unknown'));
  });

  test('a shown run leaves a finished step for the traveller', () async {
    ToolActivity.instance.begin();
    await tools.runShown(call('get_current_city', {}));
    final step = ToolActivity.instance.steps.value.single;
    expect(step.done, isTrue);
    expect(step.label, 'Checked where you are');
  });

  test('answer length follows the style, and a reasoning model keeps its room', () {
    expect(answerBudget(400, AnswerStyle.brief), 160);
    expect(answerBudget(400, AnswerStyle.balanced), 400);
    expect(answerBudget(400, AnswerStyle.detailed), 600);
    expect(answerBudget(400, AnswerStyle.brief, thinking: true), 400);
  });
}
