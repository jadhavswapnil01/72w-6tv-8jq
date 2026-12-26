import 'dart:typed_data';

import 'package:flutter_edge_ai/flutter_edge_ai.dart' show ModelFileType, ModelType;
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart' show DeviceStats;
import 'package:tourist_safety/features/ai/assistant/assistant_models.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_privacy.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_prompt.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_router.dart';
import 'package:tourist_safety/features/ai/assistant/chat_memory.dart';
import 'package:tourist_safety/features/ai/assistant/follow_up.dart';
import 'package:tourist_safety/features/ai/assistant/hand_over.dart';
import 'package:tourist_safety/features/ai/assistant/local_llm.dart';
import 'package:tourist_safety/features/ai/assistant/user_context.dart';
import 'package:tourist_safety/features/ai/engine/memory_room.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';

var _n = 0;
List<AssistantMessage> said(String question, String answer, {AnswerSource by = AnswerSource.online}) => [
  AssistantMessage(id: 'q${++_n}', conversationId: 'c', role: AssistantRole.user, text: question, createdAt: _n * 1000),
  AssistantMessage(id: 'a$_n', conversationId: 'c', role: AssistantRole.assistant, text: answer, source: by, createdAt: _n * 1000 + 1),
];

DeviceStats phone(int freeMb) => DeviceStats(
  totalRamBytes: 6 << 30,
  availRamBytes: freeMb << 20,
  totalStorageBytes: 64 << 30,
  freeStorageBytes: 16 << 30,
  batteryPercent: 80,
  charging: false,
  powerSave: false,
  dataSaver: false,
  sdkInt: 31,
  manufacturer: 'Any',
  model: 'Phone',
  bleSupported: true,
  bleExtendedAdvertising: false,
  bleCodedPhy: false,
  bleMaxAdvertisingDataLength: 31,
);

ModelEntry model(int mb) => ModelEntry(
  id: 'm',
  displayName: 'M',
  family: 'f',
  variantId: 'm/1',
  sizeBytes: mb << 20,
  fileType: ModelFileType.litertlm,
  modelType: ModelType.general,
  gated: false,
  sha256: 'a',
  url: 'u',
  installFilename: 'f',
  caps: const {},
);

void main() {
  test('what was said is found by meaning, helped by rare words; the later word counts', () {
    final all = exchangesOf([
      ...said('hi', 'Namaste!'),
      ...said('budget is 2000 a night', 'That works.'),
      ...said('suggest a hotel in Jaipur', '**Pearl Haveli**, near the station.\n\n_From the Jaipur guide on your phone._', by: AnswerSource.local),
      ...said('budget is 2500 a night now', 'Noted.'),
    ]);
    expect(all.map((e) => e.answered), [['That works.'], ['Pearl Haveli, near the station.'], ['Noted.']]);
    Float32List at(double x, double y) => Float32List.fromList([x, y]);
    final marks = {all[0].id: smallMarks(at(0.8, 0.6)), all[1].id: smallMarks(at(0, 1)), all[2].id: smallMarks(at(0.8, 0.6))};
    expect(recall('what is our budget', all, numbers: at(1, 0), marks: marks).map((r) => r.exchange.asked), ['budget is 2500 a night now', 'budget is 2000 a night']);
    expect(recall('which hotel in Jaipur', all).single.exchange.id, all[1].id, reason: 'not filed yet: by its words');
    expect(recall('is the sea warm', all, numbers: at(-1, 0), marks: marks), isEmpty);
  });

  test('a short question is made whole only when it leans on the one before', () {
    const before = [('is it cold in Shimla in January', 'Yes, around zero at night.')];
    expect(inFull('nearest atm', before, const []), (full: 'nearest atm', leans: false, whole: true));
    expect(inFull('and in February?', before, const []).full, 'is it cold in Shimla in January in February?');
    expect(looksBack('which hotel did you suggest'), isTrue);
    expect(looksBack('suggest a hotel'), isFalse);
  });

  test('the fullest prompt that fits and is read in time is sent; a pasted page loses its middle', () async {
    Future<int> size(int i) async => const [3000, 1200, 300][i];
    expect(await firstThatFits(3, size, room: 3500), 0);
    expect(await firstThatFits(3, size, room: 3500, soon: 1500), 1);
    expect(await firstThatFits(3, size, room: 200), 2);
    final cut = cutMiddle('What does this say? ${'word ' * 600}Answer in one line.', 500);
    expect(cut.length, lessThan(520));
    expect(cut, allOf(startsWith('What does this say?'), endsWith('Answer in one line.')));
  });

  test('a model is opened by the memory that is free', () {
    final m = model(500); // needs about 945 MB
    expect(memoryRoom(m, phone(2000)), MemoryRoom.enough);
    expect(memoryRoom(m, phone(2000), ranOut: true), MemoryRoom.tight);
    expect(memoryRoom(m, phone(800)), MemoryRoom.tight);
    expect(memoryRoom(m, phone(400)), MemoryRoom.none);
  });

  test('of what the phone answered only what they share goes to the server', () {
    const me = UserContext(conditions: ['Diabetes'], contacts: [(name: 'Asha', relationship: 'Sister', phone: '1')]);
    const open = HandOver(always: {...ShareCategory.values}, me: me), shut = HandOver(me: me);
    expect(shut.may('who built the fort', 'A king, in 1592.'), isTrue);
    expect(shut.may('what sweets are famous here', 'With diabetes take only a little.'), isFalse);
    expect(open.may('what sweets are famous', 'With diabetes take only a little.'), isTrue);
    expect(open.may('call my sister', 'Asha: 1'), isFalse, reason: 'contacts never leave the phone');
    expect(shut.may('when is my train', 'At 6:30 am.'), isFalse);
    final chat = [...said('a', 'b', by: AnswerSource.local), ...said('c', 'd'), ...said('who built the fort', 'A king.', by: AnswerSource.local), ...said('when is my train', '6:30', by: AnswerSource.local)];
    final here = answeredHere(chat, upTo: chat.length);
    expect(here.map((x) => x.$1.text), ['who built the fort', 'when is my train'], reason: 'the server has what came before its own answer');
    expect(shut.aside(here).map((t) => t['text']), ['who built the fort', 'A king.']);
    expect(shut.history(historyFor(chat)).last.text, keptHere);
  });
}
