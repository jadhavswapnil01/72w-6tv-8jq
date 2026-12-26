import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';

import '../engine/active_model.dart';
import '../engine/backend_policy.dart';
import '../engine/model_lifecycle.dart';
import '../engine/model_stats.dart';
import '../models/model_bench.dart';
import '../models/model_download_manager.dart';
import '../models/model_entry.dart';
import '../models/model_presets.dart';
import '../models/model_profile.dart' show profileOf;
import '../rag/city_guides_service.dart';
import '../rag/kb_chunker.dart';
import '../reader/phone_reader.dart';
import 'alone.dart' show byName;
import 'assistant_language.dart';
import 'assistant_prompt.dart';
import 'assistant_router.dart';
import 'city_context.dart';
import 'guide_answer.dart';
import 'assistant_prefs.dart';
import 'assistant_tools.dart';
import 'photo_picker.dart' show localModelSees;
import 'think_filter.dart';
import 'user_context.dart';

/// What goes to the model. LiteRT-LM and llama.cpp take a system instruction;
/// MediaPipe has none, so there the system text leads the prompt.
({String? system, String text}) modelInput(
  ModelFileType type,
  String prompt,
  String? system,
) => type == ModelFileType.task && system != null
    ? (system: null, text: '$system\n\n$prompt')
    : (system: system, text: prompt);

/// Room kept for the question (instructions, guide passages, chat lines) when sizing an answer.
const _promptRoom = 640;

/// How a turn is run with [entry] in a context of [contextTokens].
///
/// A model that reasons before it answers needs room for both: with the short budget DeepSeek R1
/// ran out mid-reasoning, so no answer came at all. DeepSeek always reasons, so its reasoning is
/// streamed apart (and the app can tell when it ran out); a model that only reasons when asked
/// (Qwen3) is asked not to, which is faster, and keeps the room in case its template reasons anyway.
({int maxOutputTokens, bool enableThinking}) turnFor(
  ModelEntry entry, {
  required int contextTokens,
}) {
  final alwaysThinks = entry.modelType == ModelType.deepSeek;
  final canThink =
      alwaysThinks ||
      entry.caps.contains(ModelCap.thinking) ||
      entry.modelType == ModelType.qwen3;
  if (!canThink)
    return (
      maxOutputTokens: presetFor(entry).answerTokens,
      enableThinking: false,
    );
  final room = math.max(contextTokens - _promptRoom, contextTokens ~/ 4);
  return (maxOutputTokens: room, enableThinking: alwaysThinks);
}

/// Whether tools can be offered to [entry]: it must say it can call functions.
bool toolsUsable(ModelEntry entry) => entry.caps.contains(ModelCap.tools);

/// A model that cannot look things up by itself: what the phone knows is said without it, and its instructions stay short.
bool isSmall(ModelEntry entry) => !toolsUsable(entry);

/// The answer room for [style]: brief answers stop early, detailed ones may use half as much again. A
/// model that reasons keeps all of [room] (its reasoning shares it).
int answerBudget(int room, AnswerStyle style, {bool thinking = false}) {
  if (thinking) return room;
  return switch (style) {
    AnswerStyle.brief => math.max(96, (room * 0.4).round()),
    AnswerStyle.balanced => room,
    AnswerStyle.detailed => (room * 1.5).round(),
  };
}

const thoughtTooLongText =
    'Saarthi thought for too long and could not finish an answer. Ask a shorter question, or choose a faster model in On-device AI.';

/// What the assistant shows when an answer failed before any of it was written.
String answerFailureText(Object error) => error is ThoughtTooLong
    ? thoughtTooLongText
    : isPhotoFailure(error)
    ? 'Saarthi could not read that photo. Try a clearer or smaller one, or ask without it.'
    : 'Saarthi could not answer that. Try again.';

/// Whether [error] came from reading an attached photo (the engine words these with "image" or "vision").
bool isPhotoFailure(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('image') || text.contains('vision');
}

/// The model reasoned until it ran out of room and wrote no answer.
class ThoughtTooLong implements Exception {
  const ThoughtTooLong();

  @override
  String toString() =>
      'The model used all its room thinking and wrote no answer.';
}

/// Little pictures some models like to add; the app has icons.
final _pictures = RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{E0020}-\u{E007F}]', unicode: true);

/// The answer text of a turn: reasoning is left out, whether the engine streams it apart or the
/// model writes it inline. Throws [ThoughtTooLong] when there was reasoning and no answer.
Stream<String> answerOf(Stream<ModelResponse> responses) async* {
  var thought = false;
  var answered = false;
  final text = responses
      .where((r) {
        if (r is ThinkingResponse) thought = true;
        return r is TextResponse;
      })
      .map((r) {
        final token = (r as TextResponse).token;
        if (token.contains('<think>')) thought = true;
        return token;
      });
  await for (final t in withoutSpeakerLabel(withoutThinking(text))) {
    answered = true;
    yield t.replaceAll(_pictures, '');
  }
  if (thought && !answered) throw const ThoughtTooLong();
}

/// The active on-device model, one question at a time.
///
/// The assistant tab and the `@saarthi` chat responder share this instance. Turns run strictly one
/// after another (a second question waits for the first), and [stop] stops the running turn and
/// drops the ones still waiting that were started before it.
/// What the model is at: it is taken into memory, reads what it was given, writes.
enum ModelStep { waking, reading, writing }

class LocalLlm {
  LocalLlm({ActiveModel? active}) : _active = active ?? ActiveModel.instance;

  static final instance = LocalLlm();

  final ActiveModel _active;
  InferenceChat? _chat;
  Future<void> _tail = Future.value();
  var _epoch = 0;

  /// Waits for earlier turns; the returned function lets the next one go.
  Future<void Function()> _acquire() {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return previous.then((_) => done.complete);
  }

  /// Streams the answer to [prompt], loading the active model first if needed.
  /// Thinking blocks are left out. Cancelling the subscription ends the turn.
  ///
  /// [tools] lets a model that supports function calls use them (see [AssistantTools]); [images] go
  /// to a model that can see; [style] sets how long the answer may run; [exact] keeps it close to the
  /// notes it was given, with little choice of words.
  Stream<String> generate(
    String prompt, {
    String? system,
    AssistantTools? tools,
    List<Tool>? toolSpecs,
    List<Uint8List> images = const [],
    AnswerStyle style = AnswerStyle.balanced,
    bool exact = false,
    void Function(ModelStep step)? onStep,
  }) async* {
    final epoch = _epoch;
    final release = await _acquire();
    ModelLifecycle.instance.attach(_active.unload);
    ModelLifecycle.instance.begin();
    try {
      if (epoch != _epoch) return; // stopped while waiting
      if (_active.state.value.status != ActiveStatus.ready) onStep?.call(ModelStep.waking);
      final loaded = await _active.load();
      if (epoch != _epoch) return;
      final entry = _active.state.value.entry!;
      final input = modelInput(entry.fileType, prompt, system);
      final turn = turnFor(entry, contextTokens: loaded.maxTokens);
      final preset = presetFor(entry);
      final useImages =
          images.isNotEmpty && entry.caps.contains(ModelCap.vision);
      // A photo turn is about the photo: tool declarations would crowd it out of a small model's attention.
      final useTools = tools != null && toolsUsable(entry) && !useImages;
      final chat = await loaded.model.openChat(
        systemInstruction: input.system,
        tools: useTools ? (toolSpecs ?? AssistantTools.specs) : const [],
        supportsFunctionCalls: useTools ? true : null,
        supportImage: useImages ? true : null,
        maxOutputTokens: answerBudget(
          turn.maxOutputTokens,
          style,
          thinking: turn.enableThinking,
        ),
        enableThinking: turn.enableThinking,
        temperature: exact ? math.min(preset.temperature, 0.2) : preset.temperature,
        topK: exact && isSmall(entry) ? 1 : preset.topK,
        topP: preset.topP,
      );
      _chat = chat;
      onStep?.call(ModelStep.reading);
      debugPrint(
        '[ai] turn with ${entry.variantId}: ${useImages ? images.length : 0} photo(s), tools $useTools, style ${style.name}',
      );
      final watch = Stopwatch()..start();
      int? firstMs;
      var pieces = 0;
      try {
        await chat.addQueryChunk(
          useImages
              ? Message.withImages(
                  text: input.text,
                  imageBytes: images,
                  isUser: true,
                )
              : Message.text(text: input.text, isUser: true),
        );
        final responses = useTools
            ? chat.generateChatResponseWithTools(
                onToolCall: tools.runShown,
                maxToolTurns: 4,
                isCancelled: () => epoch != _epoch,
              )
            : chat.generateChatResponseAsync();
        await for (final t in answerOf(responses)) {
          if (firstMs == null) {
            firstMs = watch.elapsedMilliseconds;
            onStep?.call(ModelStep.writing);
            // A GPU/NPU attempt that got this far has not crashed the process.
            unawaited(BackendPolicy.instance.confirmed());
          }
          pieces++;
          yield t;
        }
        final total = watch.elapsedMilliseconds;
        debugPrint(
          '[ai] answered with ${entry.variantId}: $pieces pieces in $total ms (first after ${firstMs ?? total} ms)',
        );
        if (firstMs != null) {
          unawaited(
            ModelStats.instance.record(
              entry.variantId,
              ttftMs: firstMs,
              pieces: pieces,
              writeMs: total - firstMs,
            ),
          );
        }
      } finally {
        _chat = null;
        await chat.close();
      }
    } finally {
      ModelLifecycle.instance.end();
      release();
    }
  }

  /// Stops the answer being written, and any turn still waiting its turn.
  Future<void> stop() async {
    _epoch++;
    await _chat?.stopGeneration();
  }
}

const lookingOnPhone = 'Looking on your phone';

String byTheModel(String language, {required bool small}) => switch (language) {
  'hi' => small ? 'फ़ोन के मॉडल ने लिखा, ग़लती हो सकती है' : 'फ़ोन के मॉडल ने गाइड से लिखा',
  'hi-Latn' => small ? 'Phone ke model ne likha, galti ho sakti hai' : 'Phone ke model ne guide se likha',
  _ => small ? 'By the model on your phone, may be wrong' : 'From the guide, by the model on your phone',
};

/// "The guide does not say this", as a small model words it.
final _saysNo = RegExp(r"\b(?:guide|notes?) (?:does not|doesn['’]t|do not|don['’]t) (?:say|mention|provide|contain|tell|answer)", caseSensitive: false);

/// The small model said no, or nothing that the notes bear out. That tells something about the model and not about the guide: its
/// statements above may well hold the answer.
String nothingToAdd(String language) => switch (language) {
  'hi' => '_फ़ोन के मॉडल के पास इससे ज़्यादा कुछ नहीं है_',
  'hi-Latn' => '_Phone ke model ke paas isse zyada kuch nahi hai_',
  _ => '_The model on your phone has nothing to add_',
};

/// Offline answers: the city guide passages that fit the question, the conversation so far and what
/// the phone knows about the traveller, then the phone's model.
class LocalAssistant implements LocalBackend {
  LocalAssistant({LocalLlm? llm, this.tools, this.style = AnswerStyle.balanced})
    : _llm = llm ?? LocalLlm.instance;

  final LocalLlm _llm;

  /// Set for the assistant tab only: a reply written into a chat never dials or opens maps.
  AssistantTools? tools;
  AnswerStyle style;

  /// What the phone is doing for the answer that is being written, in a few words; null when it is not at work.
  final doing = ValueNotifier<String?>(null);

  Stream<String> _told(Stream<String> words) async* {
    doing.value = lookingOnPhone;
    try {
      yield* words;
    } finally {
      doing.value = null;
    }
  }

  /// Photos for the next answer (a model that can see reads them).
  List<Uint8List> images = const [];

  /// The model in use is a small one ([isSmall]).
  bool get small => switch (ActiveModel.instance.state.value.entry) {
    final entry? => isSmall(entry),
    null => false,
  };

  /// It makes sense of questions in [language]. The smallest ones do so in English only.
  bool reads(AssistantLanguage language) => switch (ActiveModel.instance.state.value.entry) {
    final entry? => language.isEnglish || profileOf(entry).hindi > 0,
    null => false,
  };

  /// It writes soon and fast enough on this phone to be waited for, as measured on its answers here, else by the speed test.
  Future<bool> quick() async {
    final entry = ActiveModel.instance.state.value.entry;
    if (entry == null) return false;
    await ModelBench.instance.load();
    final stat = await ModelStats.instance.of(entry.variantId);
    return quickEnough(stat?.tokensPerSec ?? ModelBench.instance.tpsMap[entry.variantId], stat?.ttftMs);
  }

  /// Faster than people read, and the first word within some seconds.
  static bool quickEnough(double? perSecond, int? firstMs) => (perSecond ?? 0) >= 8 && (firstMs ?? 0) <= 4000;

  /// A photo needs a model that sees: another one would answer without having looked at it.
  @override
  Future<bool> available() async => await _ready() && (images.isEmpty || localModelSees);

  Future<bool> _ready() async {
    await ActiveModel.instance.restore();
    // The list of installed models is read on first use; without this, a question asked before the model
    // hub was ever opened in this run found no model and got the "download a model" reply.
    try {
      await ModelDownloadManager.instance.initialize();
    } catch (e) {
      debugPrint('[assistant] downloads not ready: $e');
    }
    final manager = ModelDownloadManager.instance;
    final entry = ActiveModel.instance.state.value.entry;
    if (entry != null && manager.readyIds.contains(entry.variantId))
      return true;
    // A model is downloaded but none is chosen (or the chosen one was deleted): use a downloaded one rather than
    // answering "no model" (a group's @saarthi offline did, 2026-12-10).
    final ready = manager.readyEntries;
    if (ready.isEmpty) return false;
    try {
      await ActiveModel.instance.select(ready.first);
      return true;
    } catch (e) {
      debugPrint('[assistant] no downloaded model could be chosen: $e');
      return false;
    }
  }

  @override
  Stream<String> answer(
    String question, {
    List<HistoryTurn> history = const [],
    bool personal = true,
    AssistantLanguage? replyLanguage,
  }) => _told(_answer(question, history: history, personal: personal, replyLanguage: replyLanguage));

  /// What the guide says to [question] already stands there in its own words; this is the model's answer from it, said to be that.
  Stream<String> fuller(String question, {AssistantLanguage? replyLanguage}) => _told(_answer(question, replyLanguage: replyLanguage, fuller: true));

  Stream<String> _answer(
    String question, {
    List<HistoryTurn> history = const [],
    bool personal = true,
    AssistantLanguage? replyLanguage,
    bool fuller = false,
  }) async* {
    final entry = ActiveModel.instance.state.value.entry;
    final language = replyLanguage ?? AssistantLanguage.detect(question);
    final budget = PromptBudget.forContext(
      entry == null ? 2048 : contextFor(entry),
      indic: !language.isEnglish && !language.code.endsWith('-Latn'),
    );
    final where = await CityContext.instance.current();
    // A question about a photo is about the photo: guide passages picked from words like "what is this"
    // would only pull the model away from it.
    final withPhotos =
        images.isNotEmpty &&
        entry != null &&
        entry.caps.contains(ModelCap.vision);
    final small = entry != null && isSmall(entry);
    // By meaning; null while the phone cannot do that yet. Words alone find too much that does not belong for a small model to sort out.
    final found = withPhotos ? null : await askGuides(retrievalQuery(question, history), tools?.host ?? const ToolHost());
    // "This temple" by its name for the model as well.
    final meant = found == null ? question : await byName(question, tools?.host ?? const ToolHost());
    final said = found?.forModel(math.min(budget.guideChars, small ? 650 : 2400)) ?? '';
    final passages = said.isNotEmpty
        ? [KbChunk(id: 'found', city: where.city ?? '', section: '', text: said)]
        : withPhotos || small || found != null
        ? const <KbChunk>[]
        : await CityGuidesService.instance.search(
            retrievalQuery(question, history),
            preferCity: where.city,
          );
    final me = personal
        ? await UserContextService.instance.load()
        : UserContext.empty;
    final notes = me.notes(
      includeContacts: asksAboutContacts(question),
      maxChars: budget.notesChars,
    );
    debugPrint(
      '[assistant] offline answer: ${passages.length} guide passages, ${history.length} earlier turns, '
      'notes ${notes?.length ?? 0} chars (city ${where.city ?? 'unknown'}, ${language.code})',
    );
    final useTools =
        !withPhotos && tools != null && entry != null && toolsUsable(entry);
    // The few tools this question needs (and the one before it, for "yes, call them").
    final offered = useTools
        ? AssistantTools.pick(
            retrievalQuery(question, history),
            compact: contextFor(entry) < 4096,
            asked: (await PhoneReader.instance.read(question))?.what,
          )
        : null;
    if (offered != null) {
      debugPrint(
        '[assistant] tools offered: ${offered.map((t) => t.name).join(', ')}',
      );
    }
    // A slow phone reads for some time before the first word: it says how long that usually takes.
    final firstMs = entry == null ? 0 : (await ModelStats.instance.of(entry.variantId))?.ttftMs ?? 0;
    final wait = firstMs < 5000 ? '' : ', about ${(firstMs / 5000).ceil() * 5} s';
    final written = _llm.generate(
      // Earlier turns stay out of a photo question: a small model copies an earlier "please send the
      // photo" instead of looking at the one it was given.
      localPrompt(
        meant,
        passages,
        history: withPhotos
            ? const []
            // The notes are what a small model shall look at; what was said before only where the question leans on it.
            : small && said.isNotEmpty && retrievalQuery(question, history) == question
            ? const []
            : small && history.length > 2
            ? history.sublist(history.length - 2)
            : history,
        budget: budget,
        small: small,
        // Told how to say no, the smallest ones say little else.
        sure: (found?.sure ?? true) || (entry?.sizeBytes ?? 0) < 300 * 1000 * 1000,
      ),
      system: localSystemPrompt(
        where: where.sentence(),
        notes: notes,
        // Asked in Hindi, Hinglish or Marathi, models below two billion understand the question but mix up prices and hours when they
        // write in it; in English they get them right (measured on 26 December 2026).
        languageInstruction: language.isEnglish || entry == null || profileOf(entry).hindi >= 2
            ? language.instruction
            : 'Answer in English.',
        tools: useTools,
        style: style,
        compact: entry != null && contextFor(entry) < 2048,
        small: small,
        noted: said.isNotEmpty,
        photos: withPhotos,
      ),
      tools: tools,
      toolSpecs: offered,
      images: withPhotos ? images : const [],
      style: fuller ? AnswerStyle.detailed : style,
      exact: said.isNotEmpty,
      onStep: (step) => doing.value = switch (step) {
        ModelStep.waking => 'Waking the model on your phone',
        ModelStep.reading => '${withPhotos ? 'Looking at the photo' : said.isNotEmpty ? 'Reading the guide' : 'Thinking'}$wait',
        ModelStep.writing => 'Writing',
      },
    );
    if (!small || said.isEmpty) {
      // Where no guide speaks of it the line below the answer says whose words these are.
      if (fuller && said.isNotEmpty) yield '_${byTheModel(language.code, small: false)}_\n\n';
      yield* written;
      return;
    }
    // A small model puts in prices and hours of its own and likes to say yes: what no note says does not come out.
    var any = false;
    await for (final s in onlyFromNotes(
      written,
      '$said $meant ${where.sentence() ?? ''} ${notes ?? ''} ${DateTime.now().year}',
      strange: language.code == 'en' ? notInNotes(meant, said) : const {},
    )) {
      if (_saysNo.hasMatch(s)) {
        if (any) continue;
        break;
      }
      if (!any && fuller) yield '_${byTheModel(language.code, small: true)}_\n\n';
      any = true;
      yield s;
    }
    if (!any) yield fuller ? nothingToAdd(language.code) : found!.notes.first.text;
  }

  Future<void> stop() => _llm.stop();
}
