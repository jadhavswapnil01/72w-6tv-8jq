// lib/features/ai/assistant/known.dart
//
// What the phone has on a question before any model is asked: what the guides say and what was said in this chat, and which of the two
// answers it. Used for the words shown at once and for what a model gets to read, so both speak of the same.
import 'assistant_tools.dart';
import 'chat_memory.dart';
import 'follow_up.dart';
import 'guide_answer.dart';
import '../rag/guide_vectors.dart' show GuideFound;

/// The chat a question is asked in.
class ChatSoFar {
  const ChatSoFar({this.id, this.exchanges = const [], this.memory});

  final String? id;

  /// Oldest first, without the question that is being answered.
  final List<Exchange> exchanges;

  /// In tests: a memory of their own.
  final ChatMemory? memory;

  List<Asked> get asked => [for (final e in exchanges) (e.asked, e.whole)];

  Future<List<Recalled>> find(String question, {int most = 3}) => (memory ?? ChatMemory.instance).find(question, id, exchanges, most: most);
}

/// [guide]: null when the guides cannot be searched by meaning yet. [said]: what was said about it in the chat, best first. [fromChat]: that
/// answers it, not the guide.
typedef Known = ({Meant meant, GuideFound? guide, List<Recalled> said, bool fromChat});

Future<Known> whatIsKnown(String question, ToolHost host, {ChatSoFar chat = const ChatSoFar()}) async {
  final packs = await host.packs(), meant = inFull(question, chat.asked, packs);
  final guide = await askGuides(meant.full, host);
  // "Train times change, I can look them up with internet" is no answer beside one that was given here.
  final sure = guide != null && guide.sure && guide.notes.isNotEmpty && guide.notes.first.part != 'online';
  final said = chat.exchanges.isEmpty && !looksBack(question) || sure && !_ofBefore(question)
      ? const <Recalled>[]
      : [
          for (final r in await chat.find(meant.full))
            // "Ticket price?" asked again after another place: the old one was about something else.
            if (!meant.leans || looksBack(question) || !leans(r.exchange.asked, packs)) r,
        ];
  return (meant: meant, guide: guide, said: said, fromChat: chatAnswers(question, guideSure: sure, best: said.firstOrNull?.score ?? 0));
}

/// Asked for what was said, about themselves or in the past.
bool _ofBefore(String question) => looksBack(question) || ofThemselves(question) || ofThen(question);

/// Whether what was said in the chat is the answer. Asked for it ("which hotel did you suggest"), it always is; otherwise the guide goes
/// first, and the chat has to fit better than any question about something new did (0.765).
bool chatAnswers(String question, {required bool guideSure, required double best}) {
  if (best < recallsFrom) return false;
  if (looksBack(question)) return true;
  if (guideSure) return _ofBefore(question) && best >= recallsSurely;
  return best >= (_ofBefore(question) ? 0.75 : recallsSurely);
}
