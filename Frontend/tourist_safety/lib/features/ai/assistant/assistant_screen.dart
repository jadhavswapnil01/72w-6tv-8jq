import '../../../core/ui/route_cover.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart' show RenderAbstractViewport, ScrollDirection;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';

import '../../chat/ui/chat_header.dart';
import '../../chat/ui/chat_sections.dart';
import '../../../core/notifications/app_event.dart';
import '../../../core/notifications/app_events.dart';
import '../../../core/push/push_channels.dart';
import 'assistant_session.dart' show AssistantSession;
import '../../../app/router.dart' show closeOnTop;
import '../../../app/routes.dart';
import '../../../app/shell/header_room.dart';
import '../../../app/shell/shell_tabs.dart';
import '../../../app/theme/app_layout.dart';
import '../../../app/theme/tokens.dart';
import '../../feedback/helpful_bar.dart';
import '../../feedback/thumbs.dart';
import '../../../app/tour/spots.dart';
import '../../../app/tour/tour.dart';
import '../../../core/net/connectivity_service.dart';
import '../../../core/ui/keyboard_intent.dart';
import '../../../main_screen.dart';
import '../../../utils/app_colors.dart';
import '../engine/active_model.dart';
import '../engine/model_lifecycle.dart';
import '../models/model_download_manager.dart';
import '../rag/city_guides_service.dart';
import '../rag/guide_vectors.dart' show GuideNotes;
import '../ui/offline_setup_sheet.dart';
import 'alone.dart';
import 'assistant_export.dart';
import 'assistant_language.dart';
import 'assistant_models.dart';
import 'assistant_prefs.dart';
import 'assistant_privacy.dart';
import 'assistant_router.dart';
import 'assistant_sheets.dart';
import 'assistant_store.dart';
import 'assistant_suggestions.dart';
import 'assistant_tools.dart';
import 'build_in.dart';
import 'chat_deck.dart';
import 'chat_memory.dart';
import 'chat_cards.dart';
import 'chat_v2.dart';
import 'chat_v2_api.dart';
import 'city_context.dart';
import 'follow_up.dart' show questionIn;
import 'hand_over.dart' show answeredHere;
import 'known.dart' show ChatSoFar;
import 'local_llm.dart';
import 'offline_strip.dart';
import 'forgotten_chats.dart';
import 'online_assistant.dart';
import 'photo_picker.dart';
import '../../../core/photos/photo_editor.dart';
import '../../me/me_question.dart';
import '../../reminders/remind_on_phone.dart';
import 'streaming_markdown.dart';
import 'think_filter.dart' show sameStart, takeBack, withPiece;
import 'user_context.dart';
import 'voice_io.dart';

/// Saarthi, the travel assistant: online through the backend (streamed), offline on the phone's own
/// model with the downloaded city guides. Conversations are kept on the phone, follow-ups use the
/// conversation so far, and answers can be regenerated, questions edited, chats exported.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key, this.online});

  /// In tests: a server of their own.
  @visibleForTesting
  final OnlineAssistant? online;

  /// A question another screen wants asked (Home's "Explore" ideas). The screen sends it once the
  /// saved chat is back and nothing is being answered, then clears it.
  static final pending = ValueNotifier<String?>(null);

  /// Opens the Saarthi chat and asks [question] there.
  static void ask(BuildContext context, String question) {
    pending.value = question;
    final router = GoRouter.of(context);
    closeOnTop(router); // the chat would open behind a page opened by hand
    router.go(Routes.assistant);
  }

  /// True while [pending] is only a start for the traveller to finish ("Safest way to "), not sent.
  static bool pendingDraft = false;

  /// Opens the chat with [start] in the box and the keyboard up, for the traveller to finish.
  static void draft(BuildContext context, String start) {
    pendingDraft = true;
    ask(context, start);
  }

  /// True while [pending] wants a photo taken first ("Check prices": a menu or a price board).
  static bool pendingPhoto = false;

  /// Opens the chat, asks for a photo (camera or gallery) and sends it with [question].
  static void askWithPhoto(BuildContext context, String question) {
    pendingPhoto = true;
    ask(context, question);
  }

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

/// The answer being asked for again, and how.
typedef _Again = ({AnswerWant want, AssistantMessage old});

class _AssistantScreenState extends State<AssistantScreen>
    with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _focus = FocusNode();

  /// What the tour writes into the empty field, to show what can be asked.
  final _shown = ValueNotifier<String?>(null);
  final _scroll = ScrollController();
  final _messages = <AssistantMessage>[];
  final _store = AssistantStore.instance;
  final _local = LocalAssistant(tools: const AssistantTools());
  late final _online = (widget.online ?? OnlineAssistant())..live = true;
  late final _router = AssistantRouter(
    online: _online,
    local: _local,
    isOnline: () => !ConnectivityService.instance.current.offline,
    onPhone: (question, language) async {
      _local.doing.value = lookingOnPhone;
      try {
        return await _alone(question, language);
      } finally {
        _local.doing.value = null;
      }
    },
  );

  /// What the phone knows without a model: null when a model has to be asked.
  Future<String?> _alone(String question, AssistantLanguage? language) async {
    final code = language?.code ?? 'en';
    // The connection broke after the server had already set it: once is enough.
    if (_turn?.cards.where((c) => c['type'] == 'did').firstOrNull case final sent?) {
      sent[madeHere] = true;
      return reminderSet(code);
    }
    if (await remindOnPhone(questionIn(question), language: code) case final done?) {
      if (done.card case final card?) _turn?.addCard(card);
      return done.text;
    }
    final hasModel = await _local.available() && _local.reads(language ?? AssistantLanguage.english);
    final alone = await answerAlone(question, language: code, before: _before(), chat: _soFar(), hasModel: hasModel, small: _local.small, quick: hasModel && !_local.small && await _local.quick());
    if (alone == null) {
      _ofGuide = hasModel ? byModel : null;
      return null;
    }
    _ofGuide = alone.nothing
        ? (alone.more ? guideKnowsNot : noAnswer)
        : alone.more
        ? ofGuide(model: hasModel, further: alone.further)
        : null;
    _judge = alone.more && !alone.sure && hasModel;
    alone.actions.forEach(_turn?.addAction ?? (_) {});
    alone.cards.forEach(_turn?.addCard ?? (_) {});
    return alone.text;
  }

  /// The chat up to the question that is being answered.
  ChatSoFar _soFar() {
    final at = _running == null ? _messages.length : _messages.indexOf(_running!) - 1;
    return ChatSoFar(id: _conversationId, exchanges: exchangesOf(_messages, upTo: at < 0 ? null : at));
  }

  /// While the phone answers, what was said is filed by its meaning, so that it can be found again however long the chat has grown. Quietly:
  /// not while an answer is written, a question typed or the battery saved. Nothing depends on it: until then words find it.
  void _fileChat() {
    final id = _conversationId;
    if (id == null || !ModelLifecycle.instance.wanted || _messages.length < 4) return;
    unawaited(
      ChatMemory.instance.file(
        id,
        () => exchangesOf(_messages),
        go: () => mounted && _conversationId == id && ModelLifecycle.instance.wanted && !_busy && _input.text.isEmpty,
      ),
    );
  }

  /// The last question and its answer, before the one that is being answered.
  (String, String)? _before() {
    final said = [
      for (final m in _messages)
        if (m != _running && m.text.trim().isNotEmpty) m,
    ];
    if (said.length < 3) return null;
    final [q, a, _] = said.sublist(said.length - 3);
    return q.role == AssistantRole.user && a.role == AssistantRole.assistant ? (q.text, a.text) : null;
  }

  /// Somebody may be in danger: the two buttons stand there at once, however long the server takes.
  Future<void> _alarm(String question, RichTurn turn) async {
    if (await soundsLikeDanger(question, before: _before()) && _turn == turn) urgentButtons.forEach(turn.addAction);
  }

  /// Photos attached to the question being written.
  final _images = <Uint8List>[];
  VoidCallback? _stepsListener;

  /// Cards, buttons and suggestions of the online answer being written.
  RichTurn? _turn;
  VoidCallback? _turnListener;

  /// Where the answer being written comes from when the phone answers: what can follow the guide's words ([ofGuide]), or [byModel].
  String? _ofGuide;

  /// The guide's words are about it and may still not answer it: the phone's model reads them and writes below by itself.
  bool _judge = false;

  /// The answer the model is adding to by itself; a new question does not wait for it.
  AssistantMessage? _adding;

  /// The answer that "Shorter" or "More" is asking again; it comes back when nothing better does.
  _Again? _again;

  /// A photo can be looked at: by the server, or without internet by a model on this phone that sees.
  bool get _canSee =>
      !ConnectivityService.instance.current.offline || localModelSees;

  String? _conversationId;
  StreamSubscription<AssistantChunk>? _answer;
  AssistantMessage? _running;
  ChunkPump? _pump;
  bool _preparing = false;

  /// They kept where they are to themselves in this conversation: the server is not told to ask for it again.
  bool _placeKept = false;
  Timer? _focusTimer;
  Timer? _suggestTimer;
  StreamSubscription<NetState>? _netSub;
  bool _keyboardOpen = false;

  /// Follow the answer as it grows, unless the user scrolled up to read.
  bool _follow = true;

  /// Only as far as its beginning stays in view: at [_held].
  bool _hold = false;
  double? _held;

  /// The answer to what was asked just now. When it began with buttons for an emergency, its words are written into free room below them, so
  /// that nothing moves under a finger. All others grow at the end of the chat.
  AssistantMessage? _fresh;

  /// In a chat that was opened, what came before this message stands in a list of its own that grows upwards and is only built where they
  /// scroll to. One list would build every message on the way to the last: an old phone stood still for seconds.
  int _from = 0;
  static const _middle = ValueKey('from here on');

  /// There is more below what the screen shows.
  final _below = ValueNotifier<bool>(false);

  List<String> _suggestions = const ['Emergency numbers'];
  AssistantLanguage _voiceLanguage = AssistantLanguage.english;

  /// Brings the keyboard up only when the user is likely to type (see [KeyboardIntent]).
  final _intent = KeyboardIntent();
  bool _onChatTab = false;

  /// The keyboard as it was when the app last stopped being in front.
  bool _keyboardOpenWhenLeft = false;

  bool get _busy => _answer != null || _preparing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    MainShell.currentTab.addListener(_onTab);
    ChatSections.current.addListener(_onTab);
    _scroll.addListener(_onScroll);
    _netSub = ConnectivityService.instance.states.listen((_) {
      _refreshSuggestions();
      _warmGuides();
      _tellModels();
    });
    _input.addListener(_warmModel);
    CityGuidesService.instance.states.addListener(_refreshSuggestions);
    ActiveModel.instance.state.addListener(_refreshSuggestions);
    unawaited(AssistantPrivacy.instance.load());
    unawaited(AssistantPrefs.instance.load());
    AssistantScreen.pending.addListener(_askPending);
    unawaited(_restore().then((_) => _askPending()));
    _refreshSuggestions();
    _onTab();
  }

  bool _restored = false;

  void _askPending() {
    final q = AssistantScreen.pending.value;
    if (q == null || !_restored || !mounted) return;
    if (_busy) {
      // Asked again when the running answer ends.
      Future<void>.delayed(const Duration(milliseconds: 600), _askPending);
      return;
    }
    AssistantScreen.pending.value = null;
    if (AssistantScreen.pendingDraft) {
      AssistantScreen.pendingDraft = false;
      _input.value = TextEditingValue(
        text: q,
        selection: TextSelection.collapsed(offset: q.length),
      );
      _focus.requestFocus();
      return;
    }
    if (AssistantScreen.pendingPhoto) {
      AssistantScreen.pendingPhoto = false;
      unawaited(_sendWithPhoto(q));
      return;
    }
    unawaited(_send(q));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ModelLifecycle.instance.wanted = false;
    AssistantScreen.pending.removeListener(_askPending);
    MainShell.currentTab.removeListener(_onTab);
    ChatSections.current.removeListener(_onTab);
    CityGuidesService.instance.states.removeListener(_refreshSuggestions);
    ActiveModel.instance.state.removeListener(_refreshSuggestions);
    _netSub?.cancel();
    _focusTimer?.cancel();
    _suggestTimer?.cancel();
    _pump?.flush();
    _answer?.cancel();
    unawaited(VoiceIo.instance.stopListening());
    unawaited(VoiceIo.instance.stopSpeaking());
    _scroll.removeListener(_onScroll);
    _input.dispose();
    _focus.dispose();
    _shown.dispose();
    _scroll.dispose();
    _below.dispose();
    super.dispose();
  }

  // --- Conversations ------------------------------------------------------------------------

  /// Reopens the conversation from the last day, if any.
  Future<void> _restore() async {
    try {
      await _store.purgeOld();
      unawaited(ForgottenChats.send());
      final id = await _store.latest();
      if (id == null ||
          !mounted ||
          _messages.isNotEmpty ||
          _conversationId != null)
        return;
      final saved = await _store.messages(id);
      if (!mounted || _messages.isNotEmpty || _conversationId != null) return;
      setState(() {
        _conversationId = id;
        _messages.addAll(saved);
        _from = _fromHere();
      });
      _hold = false;
      _follow = true;
      _toBottom();
      _fileChat();
    } catch (e) {
      debugPrint('[assistant] could not restore the chat: $e');
    } finally {
      _restored = true;
    }
  }

  Future<String> _ensureConversation() async =>
      _conversationId ??= await _store.createConversation();

  Future<void> _openConversation(String id) async {
    await _stop();
    final saved = await _store.messages(id);
    if (!mounted) return;
    _headerBack();
    setState(() {
      _conversationId = id;
      _placeKept = false;
      _messages
        ..clear()
        ..addAll(saved);
      _from = _fromHere();
    });
    _hold = false;
    _follow = true;
    _toBottom();
    _fileChat();
  }

  Future<void> _history() async {
    final picked = await showHistorySheet(context, currentId: _conversationId);
    if (picked == null || !mounted) return;
    if (picked.isEmpty) {
      _newChat();
    } else if (picked != _conversationId) {
      await _openConversation(picked);
    }
  }

  /// A question that needs a photo: the photo is taken first, then both are sent. Without a model
  /// that can see (offline), the question waits in the box with a short note.
  Future<void> _sendWithPhoto(String question) async {
    if (!_canSee) {
      _input.text = question;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Photos need the internet, or an offline model that can see.',
          ),
        ),
      );
      return;
    }
    final bytes = await pickPhotoForSaarthi(context);
    if (bytes == null || !mounted) return;
    setState(
      () => _images
        ..clear()
        ..add(bytes),
    );
    await _send(question);
  }

  /// Adds a photo for a model that can see: from the camera or the gallery.
  Future<void> _editImage(int i) async {
    if (i >= _images.length) return;
    final out = await PhotoEditor.editBytes(context, _images[i]);
    if (out != null && mounted && i < _images.length) setState(() => _images[i] = out);
  }

  Future<void> _attach() async {
    final bytes = await pickPhotoForSaarthi(context);
    if (bytes != null && mounted && _images.length < maxSaarthiPhotos)
      setState(() => _images.add(bytes));
  }

  /// The header that went out of the way comes back: what is on the screen now is new.
  void _headerBack() => HeaderRoomScope.of(context)?.show();

  void _newChat() {
    unawaited(_stop());
    _headerBack();
    setState(() {
      _messages.clear();
      _from = 0;
      _conversationId = null;
      _placeKept = false;
    });
    _focus.requestFocus();
  }

  Future<void> _export() async {
    if (_messages.isEmpty) return;
    final title =
        (await _store.conversations())
            .where((c) => c.id == _conversationId)
            .firstOrNull
            ?.title ??
        'Saarthi chat';
    // Copies the text; to open the share sheet instead, hand this string to share_plus.
    await Clipboard.setData(
      ClipboardData(text: conversationAsText(title, _messages)),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Conversation copied')));
  }

  // --- Suggestions --------------------------------------------------------------------------

  void _refreshSuggestions() {
    unawaited(_refreshStrip());
    _suggestTimer?.cancel();
    _suggestTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final where = await CityContext.instance.current();
        final me = await UserContextService.instance.load();
        final hasModel = await _local.available();
        final next = suggestionsFor(
          SuggestionContext(
            online: !ConnectivityService.instance.current.offline,
            hasLocalModel: hasModel,
            city: where.townNow(),
            guideCities: CityGuidesService.instance.states.value.keys.toSet(),
            nextStop: me.trip.isEmpty ? null : me.trip.first.split(' (').first,
            hasHealthConditions: me.conditions.isNotEmpty,
            hour: DateTime.now().hour,
          ),
        );
        if (mounted) setState(() => _suggestions = next);
      } catch (e) {
        debugPrint('[assistant] suggestions: $e');
      }
    });
  }

  // --- Keyboard ------------------------------------------------------------------------------

  /// A screen opened over the chat (offline models, an alert): closing it must not bring the
  /// keyboard back by itself; only an unfinished message does (see [RouteCover]).
  void _covered() {
    _focusTimer?.cancel();
    ModelLifecycle.instance.wanted = false;
    _intent.left(keyboardOpen: false);
  }

  /// In front: the Chat tab on its Saarthi section, no screen pushed over it, the app in the foreground.
  bool get _inFront =>
      _onChatTab &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed => true,
        _ => false,
      };

  /// The shell's Scaffold removes the keyboard from this page's MediaQuery, and
  /// pages stay alive across tabs, so the keyboard is read from the window.
  @override
  void didChangeMetrics() {
    final open = View.of(context).viewInsets.bottom > 0;
    if (open == _keyboardOpen) return;
    setState(() => _keyboardOpen = open);
    if (!_inFront || !_focus.hasFocus) return;
    if (open) {
      _intent.openedByUser();
    } else {
      // Put away by the user (back button, dragging the messages): let go of the input too,
      // or Android brings the keyboard back on resume or when a screen on top closes.
      _intent.closedByUser();
      _focus.unfocus();
    }
  }

  /// Writes a few questions and takes them back, as if somebody typed them.
  Future<void> _typeForTour(TourStage tour) async {
    if (_input.text.isNotEmpty) return; // their own words stay as they are
    const asks = ['Is it safe to walk here tonight?', 'A good thali near me', 'When should I leave for my train?'];
    try {
      for (var i = 0; tour.on; i++) {
        final ask = asks[i % asks.length];
        for (var n = tour.still ? ask.length : 1; n <= ask.length; n++) {
          _shown.value = ask.substring(0, n);
          if (!await tour.wait(const Duration(milliseconds: 48))) return;
        }
        if (!await tour.wait(Duration(milliseconds: tour.still ? 2600 : 1200))) return;
        for (var n = tour.still ? 0 : ask.length - 1; n >= 0; n--) {
          _shown.value = ask.substring(0, n);
          if (!await tour.wait(const Duration(milliseconds: 20))) return;
        }
        if (!await tour.wait(const Duration(milliseconds: 350))) return;
      }
    } finally {
      if (mounted) _shown.value = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_onChatTab) return;
    if (state == AppLifecycleState.inactive) {
      // Before Android hides the keyboard for the background, remember whether it was up.
      _keyboardOpenWhenLeft = _keyboardOpen && _focus.hasFocus;
    } else if (state == AppLifecycleState.paused) {
      _intent.left(keyboardOpen: _keyboardOpenWhenLeft);
    } else if (state == AppLifecycleState.resumed) {
      _keyboardOpenWhenLeft = false;
      _arrive();
      _refreshSuggestions();
    }
  }

  /// Arrived at the chat (tab settled, or back in the app): keyboard up only if the user is
  /// likely to type; otherwise make sure nothing brings it up.
  void _arrive() {
    if (!mounted || !_inFront) return;
    _tellModels();
    AssistantSession.instance.markSeen(); // the answer is on screen: no dot, no notification
    final want =
        // Offline with nothing to answer: the keyboard would hide the note that says so.
        (_strip != OfflineStripState.setUp || _input.text.trim().isNotEmpty) &&
        _intent.openOnArrival(
          hasDraft: _input.text.trim().isNotEmpty,
          answering: _busy,
        );
    if (!want) {
      _focus.unfocus();
    } else if (_focus.hasFocus) {
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));
    } else {
      _focus.requestFocus();
    }
  }

  /// Waits for the page to settle on this tab (a swipe passing through does nothing), and
  /// lets go of the keyboard when the user leaves.
  void _onTab() {
    _focusTimer?.cancel();
    final here =
        MainShell.currentTab.value == ShellTabs.chat &&
        ChatSections.current.value == ChatSection.saarthi;
    if (here == _onChatTab) return;
    _onChatTab = here;
    if (here) {
      _focusTimer = Timer(AppMotion.medium, _arrive);
      _warmGuides();
    } else {
      ModelLifecycle.instance.wanted = false;
      _intent.left(keyboardOpen: _keyboardOpen && _focus.hasFocus);
      _focus.unfocus();
    }
  }

  /// While somebody is here without internet the phone's models stay in memory ([ModelLifecycle]).
  void _tellModels() {
    if (!mounted) return;
    ModelLifecycle.instance.wanted = _inFront && ConnectivityService.instance.current.offline;
    _warmModel();
    _fileChat();
  }

  /// The first letters of a question (typed or spoken): the model that may have to write the answer is loaded meanwhile. Only looking
  /// into the chat does not load it, and most answers come from the plan and the guides without it.
  void _warmModel() {
    if (ModelLifecycle.instance.wanted && _input.text.trim().isNotEmpty) unawaited(ActiveModel.instance.warm());
  }

  /// Without internet the guides on the phone answer: what searches them takes a slow phone some seconds to open, so it opens while they type.
  void _warmGuides() {
    if (_onChatTab && ConnectivityService.instance.current.offline) unawaited(GuideNotes.instance.warm());
  }

  // --- Asking -------------------------------------------------------------------------------

  /// What this question may carry to the server, asking the traveller when it needs details they
  /// have not yet decided about. Nothing is shared when the phone is offline (the phone answers).
  Future<ShareDecision> _resolveShare(String text) async {
    if (ConnectivityService.instance.current.offline) return ShareDecision.none;
    final privacy = AssistantPrivacy.instance;
    await privacy.load();
    final plan = privacy.plan(text);
    final agreed = plan.toAsk.isNotEmpty && mounted && await _agreed(plan.toAsk);
    return plan.decide(grantedNow: agreed ? plan.toAsk : const {}, ceiling: privacy.ceiling);
  }

  /// Asks whether [what] may go to the server; "always" is kept.
  Future<bool> _agreed(Set<ShareCategory> what) async {
    final choice = await showConsentSheet(context, what);
    if (choice == ConsentChoice.always) {
      for (final c in what) {
        await AssistantPrivacy.instance.setMode(c, ShareMode.always);
      }
    }
    final yes = choice == ConsentChoice.once || choice == ConsentChoice.always;
    if (what.contains(ShareCategory.location)) _placeKept = !yes;
    return yes;
  }

  /// Whether the server can still get to know better where they are than from [share].
  bool _mayLocate(ShareDecision share) {
    if (share.location == LocationDetail.precise) return true;
    final privacy = AssistantPrivacy.instance;
    return share.location.index < privacy.ceiling.index &&
        privacy.ceiling.index > LocationDetail.city.index &&
        switch (privacy.modeOf(ShareCategory.location)) {
          ShareMode.always => true,
          ShareMode.ask => !_placeKept,
          ShareMode.never => false,
        };
  }

  /// The server has to know where they are for this answer, which no word of the question showed: what goes along then, or
  /// null when they do not want that.
  Future<ShareDecision?> _locate(ShareDecision share) async {
    final privacy = AssistantPrivacy.instance;
    await privacy.load();
    if (!_mayLocate(share)) return null;
    if (share.location == LocationDetail.precise) return share;
    if (privacy.modeOf(ShareCategory.location) == ShareMode.ask) {
      // They went on to something else meanwhile: no question over that; the answer does without.
      if (!mounted || !_inFront || !await _agreed(const {ShareCategory.location})) return null;
    }
    return ShareDecision(categories: share.categories, location: privacy.ceiling);
  }

  Future<void> _send([String? preset]) async {
    var text = (preset ?? _input.text).trim();
    if (text.isEmpty && _images.isNotEmpty) text = 'What is this?';
    // What the model adds by itself steps aside for the next question.
    if (text.isNotEmpty && _adding != null && _adding == _running) await _stop();
    if (text.isEmpty || _busy) return;
    HapticFeedback.selectionClick();
    setState(() => _preparing = true);
    final ShareDecision share;
    try {
      share = await _resolveShare(text);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
    if (!mounted) return;
    _input.clear();
    _focus.unfocus(); // room for the answer, as after the keyboard's own send key
    final cid = await _ensureConversation();
    final now = DateTime.now().millisecondsSinceEpoch;
    final user = AssistantMessage(
      id: AssistantStore.newId(),
      conversationId: cid,
      role: AssistantRole.user,
      text: text,
      images: List.of(_images),
      createdAt: now,
    );
    setState(() => _messages.add(user));
    unawaited(_store.save(user));
    _start(text, userIndex: _messages.length - 1, share: share);
  }

  /// Adds an empty answer after the user message at [userIndex] and starts writing it. [again]: the answer it takes the
  /// place of; a shorter one keeps its cards.
  void _start(
    String question, {
    required int userIndex,
    required ShareDecision share,
    _Again? again,
  }) {
    final cid = _conversationId!;
    final offline = ConnectivityService.instance.current.offline;
    // Without internet the phone writes on under what it found: that stays where it is.
    final below = again != null && isOfGuide(again.old.depth) && offline;
    final old = again?.want == AnswerWant.shorter || below ? again!.old : null;
    _ofGuide = null;
    _judge = false;
    final answer = AssistantMessage(
      id: again?.old.id ?? AssistantStore.newId(),
      conversationId: cid,
      role: AssistantRole.assistant,
      streaming: true,
      text: below ? '${again.old.text}\n\n' : '',
      source: below ? AnswerSource.local : AnswerSource.online,
      cards: old?.cards ?? const [],
      actions: old?.actions ?? const [],
      steps: old?.steps ?? const [],
      createdAt: again?.old.createdAt ?? _messages[userIndex].createdAt + 1,
    )..urgent = old?.urgent ?? 0;
    _again = again;
    final history = historyFor(_messages, upTo: userIndex);
    final photos = _messages[userIndex].images;
    // This answer's settings, photos and tool steps.
    _local
      ..images = photos
      ..chat = ChatSoFar(id: cid, exchanges: exchangesOf(_messages, upTo: userIndex))
      ..style = AssistantPrefs.instance.style.value
      ..tools = AssistantPrefs.instance.tools.value
          ? const AssistantTools()
          : null;
    if (_images.isNotEmpty) setState(_images.clear);
    ToolActivity.instance.begin();
    _stepsListener = () =>
        answer.update(steps: List.of(ToolActivity.instance.steps.value));
    ToolActivity.instance.steps.addListener(_stepsListener!);
    final turn = _turn = RichTurn(conversationId: cid)
      ..cards.addAll(answer.cards)
      ..actions.addAll(answer.actions);
    final pump = _pump = ChunkPump(
      onFlush: (t) {
        answer.append(t);
        _toBottom();
      },
    );
    var sent = share;
    _online
      ..turn = turn
      ..locate = _mayLocate(share)
          ? () async {
              final more = await _locate(share);
              if (more != null) sent = more;
              return more;
            }
          : null
      ..aside = answeredHere(_messages, upTo: userIndex)
      ..extra = {
        if (photos.isNotEmpty)
          'images': [
            for (final p in photos)
              {'mime': imageMime(p), 'data': base64Encode(p)},
          ],
        if (again != null) ...{
          'want': (again.want == AnswerWant.shorter ? again.want : AnswerWant.more).name,
          'previous': again.old.text.length > 8000
              ? again.old.text.substring(0, 8000)
              : again.old.text,
          if (!isOfGuide(again.old.depth)) 'depth': ?again.old.depth,
        },
      };
    _turnListener = () {
      if (pump.begun) {
        // Cards come after the last word: they are built once all of the answer can be read.
        unawaited(
          pump.finish().then((_) {
            if (_running == answer) _build(answer, turn);
          }),
        );
      } else if (turn.actions.length > answer.actions.length && turn.cards.length == answer.cards.length) {
        // Buttons before the first word are for an emergency: they do not wait.
        answer
          ..urgent = turn.actions.length
          ..update(actions: List.of(turn.actions));
        if (mounted) setState(() {}); // the list makes room below them
        _toBottom();
      }
    };
    turn.addListener(_turnListener!);
    if (again == null) unawaited(_alarm(question, turn));
    setState(() => _messages.add(_fresh = answer));
    _headerBack();
    _hold = true;
    _toBottom(force: true);
    _running = answer;
    final language = AssistantLanguage.detect(question);
    _answer =
        // Only the server can change the answer it gave: the phone's own model does not step in here.
        (below && again.want == AnswerWant.further
                ? Stream.fromFuture(guideGoesOnWith(question, language.code, const AssistantTools())).map((t) => AssistantChunk(t, AnswerSource.local))
                : below
                ? _local.fuller(question, replyLanguage: language).map((t) => AssistantChunk(t, AnswerSource.local))
                : again == null
                ? _router.ask(
                    question,
                    history: history,
                    share: share,
                    replyLanguage: language,
                  )
                : _online
                      .ask(
                        question,
                        history: history,
                        share: share,
                        replyLanguage: language,
                      )
                      .map((t) => AssistantChunk(t, AnswerSource.online)))
        .listen(
          (chunk) {
            if (chunk.source != answer.source)
              answer.update(source: chunk.source);
            if (chunk.source == AnswerSource.online && answer.shared.isEmpty)
              answer.update(
                shared: old?.shared ??
                    [
                      ...sent.summary,
                      if (photos.isNotEmpty)
                        photos.length == 1 ? 'photo' : 'photos',
                    ],
              );
            if (chunk.text.startsWith(takeBack)) {
              // What stays the same does not move; the rest comes in like any other words.
              final now = withPiece('', chunk.text), same = sameStart(answer.text, now);
              pump.clear();
              answer.update(text: now.substring(0, same));
              pump.add(now.substring(same));
            } else {
              pump.add(chunk.text);
            }
          },
          onError: (Object e) {
            debugPrint('[assistant] answer failed: $e');
            pump.flush();
            if (below) answer.update(text: '');
            answer.update(
              failed: true,
              text: answer.text.isEmpty ? answerFailureText(e) : null,
            );
            _finish(answer);
          },
          onDone: () async {
            await pump.finish();
            // It wrote nothing: what stood there is all there is.
            if (below && answer.text.trim() == again.old.text.trim()) answer.update(text: '');
            if (_running == answer) _finish(answer);
          },
          cancelOnError: true,
        );
  }

  /// The words are all there: the cards and buttons that came with them build themselves under them.
  void _build(AssistantMessage answer, RichTurn turn) {
    answer
      ..builtAt ??= DateTime.now()
      ..update(cards: List.of(turn.cards), actions: List.of(turn.actions));
    _toBottom();
  }

  /// The answer is complete (or failed): stop streaming and keep it.
  void _finish(AssistantMessage answer) {
    if (_stepsListener != null) {
      ToolActivity.instance.steps.removeListener(_stepsListener!);
      _stepsListener = null;
    }
    final turn = _turn;
    if (turn != null && _turnListener != null) {
      turn.removeListener(_turnListener!);
      _turnListener = null;
    }
    _turn = null;
    _online
      ..turn = null
      ..locate = null
      ..extra = const {};
    final again = _again;
    _again = null;
    if (again != null && (answer.failed || answer.text.trim().isEmpty)) {
      _putBack(answer, again);
      return;
    }
    if (turn != null) _build(answer, turn);
    // Cards from an answer that fell back to the phone's own model would not match its text.
    if (answer.source != AnswerSource.online &&
        (answer.cards.isNotEmpty || answer.actions.isNotEmpty))
      answer.update(cards: [...answer.cards.where((c) => c[madeHere] == true)], actions: answer.actions.where((a) => urgentButtons.any(a.same)).toList());
    _local.images = const [];
    if (_running == answer) {
      _pump?.dispose();
      _pump = null;
      _running = null;
    }
    // Asked again once: the buttons for it are used up.
    if (answer.source == AnswerSource.online && !answer.failed) {
      answer.flow = turn?.flow;
      if (again == null) answer.depth = turn?.depth;
    } else if (again != null && !answer.failed) {
      // One of the two has been written; the other one can still follow.
      answer.depth = again.old.depth == guideKnowsNot
          ? byModel
          : ofGuide(
              model: again.want != AnswerWant.more && again.old.depth != guideGoesOn,
              further: again.want != AnswerWant.further && again.old.depth != fromGuide,
            );
    } else if (_ofGuide != null && !answer.failed) {
      answer.depth = _ofGuide;
    }
    answer.update(streaming: false);
    if (mounted) setState(() => _answer = null);
    unawaited(_store.save(answer));
    _adding = null;
    if (_judge && !answer.failed && mounted) {
      _judge = false;
      final i = _messages.indexOf(answer);
      if (i > 0 && i == _messages.length - 1 && ConnectivityService.instance.current.offline) {
        setState(() => _messages.removeLast());
        _start(_messages[i - 1].text, userIndex: i - 1, share: ShareDecision.none, again: (want: AnswerWant.more, old: answer));
        _adding = _running;
        return;
      }
    }
    _fileChat();
    // Asked, then went elsewhere: the answer was written all the same; say so, with a tap back.
    if (!mounted || !_inFront) _announce(answer);
    if (again?.want == AnswerWant.shorter) return; // the follow-ups still fit
    final next = turn?.suggestions ?? const <String>[];
    if (next.isNotEmpty &&
        answer.source == AnswerSource.online &&
        !answer.failed) {
      // Follow-ups that fit this answer ("How do I get there?"), until something else changes.
      _suggestTimer?.cancel();
      if (mounted) setState(() => _suggestions = next);
    } else {
      _refreshSuggestions();
    }
  }

  /// Nothing better came: the answer they had returns, and the phone says so.
  void _putBack(AssistantMessage answer, _Again again) {
    _local.images = const [];
    _pump?.dispose();
    _pump = null;
    _running = null;
    final i = _messages.indexOf(answer);
    if (!mounted) return;
    setState(() {
      _answer = null;
      if (i >= 0) _messages[i] = again.old;
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          again.want == AnswerWant.shorter
              ? 'Saarthi could not shorten it just now. Try again in a moment.'
              : 'Saarthi could not add more just now. Try again in a moment.',
        ),
      ),
    );
  }

  void _announce(AssistantMessage answer) {
    if (answer.text.trim().isEmpty && answer.cards.isEmpty) return;
    ChatSections.assistantUnread.value = true;
    final plain = answer.text.replaceAll(RegExp(r'[*_`#>\[\]]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    unawaited(
      AppEvents.instance.emit(
        AppEvent(
          id: 'assistant-answer',
          kind: AppEventKind.assistant,
          severity: answer.failed ? AppEventSeverity.warning : AppEventSeverity.success,
          title: answer.failed ? 'Saarthi could not finish answering' : 'Saarthi answered',
          body: answer.failed
              ? 'Open the chat to see where it stopped, then ask again.'
              : (plain.length <= 140 ? plain : '${plain.substring(0, 139).trimRight()}...'),
          channelId: PushChannels.assistant,
          route: AssistantSession.actionOpen,
        ),
      ),
    );
  }

  /// The traveller changed a card (ticked an item, edited the day plan): keep it, and tell the
  /// server in words when the next answer should know.
  void _cardChanged(
    AssistantMessage m,
    Map<String, Object?> card, {
    String? summary,
  }) {
    m.update(
      cards: [for (final c in m.cards) c['id'] == card['id'] ? card : c],
    );
    unawaited(_store.save(m));
    if (summary != null && card['id'] != null)
      unawaited(
        ChatV2Api.instance.cardChanged(
          m.conversationId,
          '${card['id']}',
          summary,
          card: card['type'] == 'day_timeline' ? card : null,
        ),
      );
  }

  Future<void> _stop() async {
    final answer = _running;
    final running = _answer;
    _pump?.flush();
    _pump?.dispose();
    _pump = null;
    _running = null;
    if (_turn != null && _turnListener != null)
      _turn!.removeListener(_turnListener!);
    if (_turn case final turn? when answer != null && answer.source == AnswerSource.online) _build(answer, turn);
    _turn = null;
    _turnListener = null;
    _online
      ..turn = null
      ..locate = null
      ..extra = const {};
    if (_stepsListener != null) {
      ToolActivity.instance.steps.removeListener(_stepsListener!);
      _stepsListener = null;
    }
    final again = _again;
    _again = null;
    final kept = again == null || answer == null ? -1 : _messages.indexOf(answer);
    if (mounted)
      setState(() {
        _answer = null;
        if (kept >= 0) _messages[kept] = again!.old;
      });
    if (answer != null && kept < 0) {
      answer.update(
        streaming: false,
        text: answer.text.trim().isEmpty ? stoppedText : null,
      );
      unawaited(_store.save(answer));
    }
    // The screen updates at once; the model can take a moment to stop.
    await running?.cancel();
    await _local.stop();
  }

  /// Writes the last answer again from the same question.
  Future<void> _regenerate() async {
    if (_busy || _messages.length < 2) return;
    final last = _messages.last;
    final asked = _messages[_messages.length - 2];
    if (last.fromUser || !asked.fromUser) return;
    final cid = _conversationId;
    if (cid != null) await _store.truncate(cid, last.createdAt);
    setState(() => _messages.removeLast());
    setState(() => _preparing = true);
    final ShareDecision share;
    try {
      share = await _resolveShare(asked.text);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
    if (!mounted) return;
    _start(asked.text, userIndex: _messages.length - 1, share: share);
  }

  /// "Shorter" and "More" under the last answer: the same question with the answer they stand under. The old answer is
  /// back at once when nothing better comes.
  Future<void> _askAgain(AnswerWant want) async {
    if (_busy || _messages.length < 2) return;
    final old = _messages.last;
    final asked = _messages[_messages.length - 2];
    if (old.fromUser || !asked.fromUser) return;
    HapticFeedback.selectionClick();
    if (ConnectivityService.instance.current.offline) {
      if (isOfGuide(old.depth)) {
        setState(() => _messages.removeLast());
        _start(asked.text, userIndex: _messages.length - 1, share: ShareDecision.none, again: (want: want, old: old));
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This needs the internet.')),
      );
      return;
    }
    if (!isOfGuide(old.depth)) {
      unawaited(
        AssistantPrefs.instance.tapped(longer: want == AnswerWant.more),
      );
    }
    setState(() => _preparing = true);
    ShareDecision share = ShareDecision.none;
    try {
      // Saying the same in fewer words needs nothing more of theirs.
      if (want == AnswerWant.more) share = await _resolveShare(asked.text);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
    if (!mounted || _messages.lastOrNull != old) return;
    setState(() => _messages.removeLast());
    _start(
      asked.text,
      userIndex: _messages.length - 1,
      share: share,
      again: (want: want, old: old),
    );
  }

  /// Puts a question back in the input to change it; it and everything after it is dropped.
  Future<void> _edit(AssistantMessage m) async {
    if (_busy) return;
    final i = _messages.indexOf(m);
    if (i < 0) return;
    final cid = _conversationId;
    if (cid != null) await _store.truncate(cid, m.createdAt);
    setState(() {
      _messages.removeRange(i, _messages.length);
      // What stood above is the end of the chat now.
      if (i <= _from) {
        _from = _fromHere();
        _follow = true;
        _hold = false;
        _toBottom();
      }
    });
    _input.text = m.text;
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
    _focus.requestFocus();
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Copied')));
  }

  // --- Voice --------------------------------------------------------------------------------

  Future<void> _mic() async {
    final voice = VoiceIo.instance;
    if (voice.listening.value) {
      await voice.stopListening();
      return;
    }
    HapticFeedback.selectionClick();
    try {
      await voice.listen(
        language: _voiceLanguage,
        offline: ConnectivityService.instance.current.offline,
        onText: (text, isFinal) {
          if (!mounted) return;
          _input.text = text;
          _input.selection = TextSelection.collapsed(offset: text.length);
        },
      );
    } on VoiceUnavailable catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      debugPrint('[assistant] voice input failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not listen. Check the microphone permission and, offline, the offline speech pack.',
            ),
          ),
        );
      }
    }
  }

  static const _voiceLanguages = [
    AssistantLanguage.english,
    AssistantLanguage.hindi,
    AssistantLanguage('bn', 'Bengali', speechLocale: 'bn-IN'),
    AssistantLanguage('ta', 'Tamil', speechLocale: 'ta-IN'),
    AssistantLanguage('te', 'Telugu', speechLocale: 'te-IN'),
    AssistantLanguage('mr', 'Marathi', speechLocale: 'mr-IN'),
    AssistantLanguage('gu', 'Gujarati', speechLocale: 'gu-IN'),
    AssistantLanguage('kn', 'Kannada', speechLocale: 'kn-IN'),
    AssistantLanguage('ml', 'Malayalam', speechLocale: 'ml-IN'),
    AssistantLanguage('pa', 'Punjabi', speechLocale: 'pa-IN'),
  ];

  Future<void> _pickVoiceLanguage() async {
    final picked = await showModalBottomSheet<AssistantLanguage>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: Text(
                'Voice language',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            for (final l in _voiceLanguages)
              ListTile(
                title: Text(l.name),
                trailing: l.code == _voiceLanguage.code
                    ? const Icon(Icons.check, size: 18)
                    : null,
                onTap: () => Navigator.pop(ctx, l),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _voiceLanguage = picked);
  }

  // --- No internet --------------------------------------------------------------------------

  /// The note on the text bar while there is no internet; null for none (or closed this week).
  OfflineStripState? _strip;

  Future<void> _refreshStrip() async {
    final manager = ModelDownloadManager.instance;
    OfflineStripState? next;
    try {
      final offline = ConnectivityService.instance.current.offline;
      if (offline) {
        next = OfflineStripState.of(
          offline: true,
          hasModel: await _local.available(),
          downloading: manager.activeDownloads.isNotEmpty,
        );
        if (next != null && await OfflineStripMemory.closed(next)) next = null;
      }
    } catch (e) {
      debugPrint('[assistant] offline note: $e');
    }
    if (mounted && next != _strip) setState(() => _strip = next);
  }

  Future<void> _closeStrip(OfflineStripState s) async {
    setState(() => _strip = null);
    await OfflineStripMemory.close(s);
  }

  /// The text bar with the note joined to its top edge. While someone types the note steps aside.
  Widget _withStrip(Widget bar) => ListenableBuilder(
    listenable: _focus,
    builder: (context, _) {
      final strip = _focus.hasFocus ? null : _strip;
      return Stack(
        children: [
          if (strip != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: OfflineStrip(
                state: strip,
                onSetUp: () async {
                  await showOfflineSetupSheet(context);
                  await _refreshStrip();
                },
                onClose: () => unawaited(_closeStrip(strip)),
              ),
            ),
          AnimatedPadding(
            duration: AppLayout.motion(context, AppMotion.short),
            curve: AppMotion.standard,
            padding: EdgeInsets.only(top: strip == null ? 0 : OfflineStrip.visible),
            child: bar,
          ),
        ],
      );
    },
  );

  // --- Scrolling ----------------------------------------------------------------------------

  double get _left => _scroll.hasClients ? _scroll.position.maxScrollExtent - _scroll.position.pixels : 0;

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.userScrollDirection == ScrollDirection.forward) {
      _follow = false; // up, to what was said before
    } else if (p.userScrollDirection == ScrollDirection.reverse && _left < 120) {
      _follow = true;
      if (p.pixels > (_held ?? 0) + 1) _hold = false; // to the end of a long answer
    }
    _below.value = _left > 80;
  }

  /// The list became longer or shorter without being scrolled: a card is building itself, the keyboard came.
  bool _onLength(ScrollMetricsNotification _) {
    _below.value = _left > 80;
    _toBottom();
    return false;
  }

  void _toBottom({bool force = false}) {
    if (force) _follow = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_scroll.hasClients || !_follow) return;
      final p = _scroll.position;
      if (!force && p.isScrollingNotifier.value) return; // on its way, or under their finger
      _held = _hold ? _newest : null;
      final to = math.min(p.maxScrollExtent, math.max(p.pixels, _held ?? double.infinity));
      if ((to - p.pixels).abs() < 0.5) return;
      // What is opened stands at its end at once; while an answer is written, each new line comes up gently.
      final last = _messages.lastOrNull, written = last != null && last.streaming && last.text.isNotEmpty;
      if (!force && !written || MediaQuery.disableAnimationsOf(context)) return _scroll.jumpTo(to);
      await _scroll.animateTo(to, duration: force ? AppMotion.long : AppMotion.short, curve: force ? AppMotion.enter : Curves.linear);
      _toBottom();
    });
  }

  /// Where the newest question stands at the top; of a very long one only its end, so that there is room for the answer.
  double? get _newest {
    if (_messages.length < 2 || _messages.last.fromUser) return null;
    double? at(AssistantMessage m) {
      final box = GlobalObjectKey(m).currentContext?.findRenderObject();
      return box == null || !box.attached ? null : RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
    }

    final (question, answer) = (at(_messages[_messages.length - 2]), at(_messages.last));
    if (question == null || answer == null) return null;
    final top = ChatHeader.heightOf(context) + AppSpacing.md;
    return math.max(question, answer - (_scroll.position.viewportDimension - top) * 0.3) - top;
  }

  /// To the end of the chat, by their own wish.
  void _jumpDown() {
    _hold = false;
    _toBottom(force: true);
  }

  // --- Build --------------------------------------------------------------------------------

  /// The first of the messages that surely fill the screen, however short their lines turn out to be.
  int _fromHere() {
    final enough = 1.2 * MediaQuery.sizeOf(context).height;
    var at = _messages.length, high = 0.0;
    while (at > 0 && (high < enough || !_messages[at].fromUser)) {
      final m = _messages[--at];
      high += (m.fromUser ? 44 : 72) + 18 * (m.text.length ~/ 60);
    }
    return at;
  }

  /// The chat, [top] of it under the header. It ends where the last answer ends and grows with it; the newest question and its answer are
  /// one item.
  Widget _list(double top, double height) {
    final turn = math.max(0, _messages.lastIndexWhere((m) => m.fromUser)), from = math.min(_from, turn);
    return CustomScrollView(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      center: _middle,
      slivers: [
        if (from > 0)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(AppSpacing.lg, top, AppSpacing.lg, 0),
            sliver: SliverList.builder(itemCount: from, itemBuilder: (context, i) => _bubble(from - 1 - i)),
          ),
        SliverPadding(
          key: _middle,
          padding: EdgeInsets.fromLTRB(AppSpacing.lg, from > 0 ? 0 : top, AppSpacing.lg, AppSpacing.md),
          sliver: SliverList.builder(
            itemCount: turn - from + 1,
            itemBuilder: (context, i) => from + i < turn
                ? _bubble(from + i)
                : ConstrainedBox(
                    constraints: BoxConstraints(minHeight: _messages.last == _fresh && _fresh!.urgent > 0 ? math.max(0, height - top - AppSpacing.md) : 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [for (var j = turn; j < _messages.length; j++) _bubble(j)],
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _bubble(int i) {
    final m = _messages[i];
    return _Bubble(
      key: GlobalObjectKey(m), // keeps what is open in it when the next question makes it an item of its own
      message: m,
      asked: _messages.take(i).where((x) => x.fromUser).lastOrNull?.text,
      isLast: i == _messages.length - 1,
      doing: m == _running ? _local.doing : null,
      lastAsked: m.fromUser && !_messages.skip(i + 1).any((x) => x.fromUser),
      busy: _busy,
      onCopy: () => _copy(m.text),
      onEdit: m.fromUser ? () => _edit(m) : null,
      onRegenerate: _regenerate,
      onAgain: _askAgain,
      onReply: (t) => AssistantScreen.pending.value = t,
      onCardChanged: (card, {summary}) => _cardChanged(m, card, summary: summary),
    );
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    // The shell hides its bottom bar while the keyboard is up.
    final barClearance = _keyboardOpen
        ? AppSpacing.sm
        : AppBars.bottomSpace(padding) + AppSpacing.xs;
    final top = ChatHeader.heightOf(context) + AppSpacing.md;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                Expanded(
                  child: _messages.isEmpty
                      ? _Welcome(
                          top: top,
                          suggestions: _suggestions,
                          onAsk: _send,
                        )
                      : Stack(
                          children: [
                            NotificationListener<ScrollMetricsNotification>(
                              onNotification: _onLength,
                              child: LayoutBuilder(builder: (context, box) => _list(top, box.maxHeight)),
                            ),
                            // In the middle: the cards have their buttons and ticks at the right edge.
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: AppSpacing.xs,
                              child: Center(
                                heightFactor: 1,
                                child: _JumpDown(below: _below, onTap: _jumpDown),
                              ),
                            ),
                          ],
                        ),
                ),
                AnimatedPadding(
                  duration: AppMotion.medium,
                  curve: AppMotion.standard,
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.xs,
                    AppSpacing.md,
                    barClearance,
                  ),
                  child: RouteCover(
                    onCovered: _covered,
                    onUncovered: _arrive,
                    child: TourSpot(
                      Spots.ask,
                      show: _typeForTour,
                      child: _withStrip(_InputBar(
                        controller: _input,
                        shown: _shown,
                        focus: _focus,
                        busy: _busy,
                        waits: _adding == null || _adding != _running,
                        onSend: _send,
                        onStop: _stop,
                        onMic: _mic,
                        onMicLong: _pickVoiceLanguage,
                        images: _images,
                        onAttach: _canSee ? _attach : null,
                        onRemoveImage: (i) => setState(() => _images.removeAt(i)),
                        onEditImage: (i) => unawaited(_editImage(i)),
                      )),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ChatHeader(
              title: 'Saarthi',
              actions: [
                IconButton(
                  tooltip: 'On-device AI',
                  icon: const Icon(Iconsax.cpu),
                  onPressed: () => context.push(Routes.models),
                ),
                IconButton(
                  tooltip: 'New chat',
                  icon: const Icon(Iconsax.message_add_1),
                  onPressed: _messages.isEmpty ? null : _newChat,
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (v) {
                    switch (v) {
                      case 'history':
                        unawaited(_history());
                      case 'export':
                        unawaited(_export());
                      case 'privacy':
                        unawaited(showPrivacySheet(context));
                      case 'offline':
                        unawaited(showOfflineSetupSheet(context));
                    }
                  },
                  itemBuilder: (_) => [
                    _menuItem('history', Iconsax.clock, 'Chat history'),
                    _menuItem(
                      'export',
                      Iconsax.copy,
                      'Copy conversation',
                      enabled: _messages.isNotEmpty,
                    ),
                    _menuItem(
                      'offline',
                      Iconsax.cpu_charge,
                      'Set up offline answers',
                    ),
                    const PopupMenuDivider(),
                    _menuItem('privacy', Iconsax.setting_2, 'Saarthi settings'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.top,
    required this.suggestions,
    required this.onAsk,
  });

  final double top;
  final List<String> suggestions;
  final ValueChanged<String> onAsk;

  @override
  Widget build(BuildContext context) => ListView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: EdgeInsets.fromLTRB(
      AppSpacing.lg,
      top + AppSpacing.xl,
      AppSpacing.lg,
      AppSpacing.lg,
    ),
    children: [
      Text(
        'Ask Saarthi',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
      ),
      const SizedBox(height: AppSpacing.xs),
      Text(
        'Safety, places, transport and emergencies. With no internet, Saarthi answers on this phone '
        'using your offline model and city guides. You can type or speak, in English, Hindi and more.',
        style: TextStyle(
          fontSize: 14,
          height: 1.45,
          color: AppColors.textSecondary,
        ),
      ),
      const OpenQuestion(padding: EdgeInsets.only(top: AppSpacing.lg)),
      const SizedBox(height: AppSpacing.lg),
      AnimatedSize(
        duration: AppMotion.short,
        alignment: Alignment.topLeft,
        child: Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final s in suggestions)
              ActionChip(label: Text(s), onPressed: () => onAsk(s)),
          ],
        ),
      ),
    ],
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.message,
    required this.asked,
    required this.isLast,
    required this.lastAsked,
    required this.busy,
    this.doing,
    required this.onCopy,
    required this.onRegenerate,
    required this.onAgain,
    required this.onReply,
    required this.onCardChanged,
    this.onEdit,
  });

  final AssistantMessage message;

  /// To the answer with this id, further up or in another chat.

  /// The question before it.
  final String? asked;
  final bool isLast;

  /// The traveller's newest question.
  final bool lastAsked;
  final bool busy;

  /// What the phone is doing for this answer while it is written.
  final ValueListenable<String?>? doing;
  final VoidCallback onCopy;
  final VoidCallback onRegenerate;
  final ValueChanged<AnswerWant> onAgain;
  final ValueChanged<String> onReply;
  final CardChanged onCardChanged;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    // Only this bubble rebuilds while its answer streams in.
    return ListenableBuilder(
      listenable: message,
      builder: (context, _) => _content(context),
    );
  }

  Widget _content(BuildContext context) {
    final user = message.fromUser;
    final waiting = message.streaming && message.text.isEmpty;
    final sources = user ? const <Map<String, Object?>>[] : _sources(message);
    // What was looked up stands above the answer while it is written; pages alone come with its cards.
    final deckBelow = message.steps.isEmpty;
    Widget deck() => TourSpot(
      Spots.sources,
      ready: isLast && !busy && !message.streaming,
      child: ThinkingDeck(steps: message.steps, sources: sources, working: message.streaming),
    );
    final bubble = Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.84,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: user ? AppColors.primary : AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(user ? 18 : 4),
          bottomRight: Radius.circular(user ? 4 : 18),
        ),
        border: user
            ? null
            : Border.all(
                color: message.failed ? AppColors.error : AppColors.border,
              ),
      ),
      child: waiting
          ? _Working(doing: doing)
          : user
          ? Text(
              message.text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                height: 1.45,
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StreamingMarkdown(
                  text: message.text,
                  streaming: message.streaming,
                ),
                AnimatedSize(
                  duration: AppLayout.motion(context, AppMotion.medium),
                  curve: AppMotion.standard,
                  alignment: Alignment.topLeft,
                  child: message.streaming
                      ? _Working(doing: doing, below: true, apart: message.text.endsWith('\n\n'))
                      : const SizedBox.shrink(),
                ),
              ],
            ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: user
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (user && message.images.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.end,
                children: [
                  for (final bytes in message.images)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        bytes,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                        cacheWidth: 168,
                        gaplessPlayback: true,
                      ),
                    ),
                ],
              ),
            ),
          if (!user) ...[
            if (!deckBelow) deck(),
            // For an emergency: at once, and where they stay while the answer is written below them.
            if (message.urgent > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: ActionButtons(actions: message.actions.take(message.urgent).toList()),
              ),
            _ToolCards(steps: message.steps, urgent: true),
          ],
          TourSpot(
            Spots.question,
            ready: lastAsked && !busy,
            child: GestureDetector(
              onLongPress: waiting ? null : () => _menu(context),
              child: bubble,
            ),
          ),
          if (!user && !message.streaming) _ToolCards(steps: message.steps, since: message.builtAt),
          if (deckBelow && sources.isNotEmpty)
            BuildIn(
              since: message.builtAt,
              child: Padding(padding: const EdgeInsets.only(top: AppSpacing.xs), child: deck()),
            ),
          if (!user && (message.cards.any((c) => c['type'] != 'earlier') || message.actions.length > message.urgent))
            ChatCards(
              cards: [for (final c in message.cards) if (c['type'] != 'earlier') c],
              actions: message.actions.skip(message.urgent).toList(),
              onChanged: onCardChanged,
              onReply: onReply,
              showSources: false,
              since: message.builtAt,
            ),
          if (!user && !message.streaming)
            BuildIn(
              since: message.builtAt,
              place: math.min(message.cards.length + 1, 5),
              child: TourSpot(
                Spots.answer,
                ready: isLast && !busy && (canShorten(message.depth) || canSayMore(message.depth)),
                child: _Footer(
                  message: message,
                  asked: asked,
                  isLast: isLast,
                  busy: busy,
                  onCopy: onCopy,
                  onRegenerate: onRegenerate,
                  onAgain: onAgain,
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _menu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy, size: 20),
              title: const Text('Copy'),
              onTap: () {
                Navigator.pop(ctx);
                onCopy();
              },
            ),
            if (onEdit != null && !busy)
              ListTile(
                leading: const Icon(Icons.edit_outlined, size: 20),
                title: const Text('Edit and ask again'),
                subtitle: const Text(
                  'Removes this question and the answers after it',
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  onEdit!();
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// The web pages and guides an answer leaned on, for the deck above the reply.
List<Map<String, Object?>> _sources(AssistantMessage message) => [
  for (final c in message.cards)
    if (c['type'] == 'source_list')
      for (final s in (c['sources'] as List? ?? const []).whereType<Map>()) s.cast<String, Object?>(),
];

/// The actions Saarthi offers while answering (directions, share), under the reply once it is written; those for an
/// emergency ([urgent]) above it, at once.
class _ToolCards extends StatelessWidget {
  const _ToolCards({required this.steps, this.urgent = false, this.since});

  final List<ToolStep> steps;
  final bool urgent;
  final DateTime? since;

  @override
  Widget build(BuildContext context) {
    final cards = [
      for (final s in steps)
        for (final card in s.cards)
          if (card.urgent == urgent) card,
    ];
    if (cards.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: urgent ? AppSpacing.sm : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, card) in cards.indexed) BuildIn(since: since, place: i, child: _ToolCardView(card: card)),
        ],
      ),
    );
  }
}

/// An action Saarthi offers (call, directions, share): nothing happens until the traveller taps it.
class _ToolCardView extends StatelessWidget {
  const _ToolCardView({required this.card});

  final ToolCard card;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 6),
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.md,
      AppSpacing.sm,
      AppSpacing.sm,
      AppSpacing.sm,
    ),
    constraints: BoxConstraints(
      maxWidth: MediaQuery.sizeOf(context).width * 0.84,
    ),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: AppRadii.mdAll,
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(card.icon, size: 18, color: AppColors.primary),
        ),
        const SizedBox(width: AppSpacing.md),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                card.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                card.subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        if (card.second case final second?) ...[
          IconButton.outlined(
            tooltip: second.label,
            onPressed: () => unawaited(second.run()),
            visualDensity: VisualDensity.compact,
            icon: Icon(second.icon, size: 18),
          ),
          const SizedBox(width: 4),
        ],
        FilledButton.tonal(
          onPressed: () => unawaited(card.action()),
          style: FilledButton.styleFrom(
            visualDensity: VisualDensity.compact,
            minimumSize: const Size(0, 34),
          ),
          child: Text(card.actionLabel),
        ),
      ],
    ),
  );
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.message,
    required this.asked,
    required this.isLast,
    required this.busy,
    required this.onCopy,
    required this.onRegenerate,
    required this.onAgain,
  });

  final AssistantMessage message;
  final String? asked;
  final bool isLast;
  final bool busy;
  final VoidCallback onCopy;
  final VoidCallback onRegenerate;
  final ValueChanged<AnswerWant> onAgain;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 11.5, color: AppColors.textSecondary);
    final voice = VoiceIo.instance;
    final Widget? note = switch (message.source) {
      AnswerSource.local => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Iconsax.cpu, size: 12, color: AppColors.textSecondary),
          const SizedBox(width: AppSpacing.xxs),
          Flexible(
            child: Text(message.depth == byModel ? 'Written by the model on this phone, it can be wrong' : 'Answered on this phone', style: style),
          ),
        ],
      ),
      AnswerSource.none => TextButton.icon(
        onPressed: () => context.push(Routes.models),
        icon: const Icon(Iconsax.cpu, size: 16),
        label: const Text('Open On-device AI'),
      ),
      AnswerSource.online when message.shared.isNotEmpty => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.privacy_tip_outlined,
            size: 12,
            color: AppColors.textSecondary,
          ),
          const SizedBox(width: AppSpacing.xxs),
          Flexible(
            child: Text(
              'Shared: ${message.shared.join(', ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
      AnswerSource.online => null,
    };
    Widget action(IconData icon, String tip, VoidCallback onTap) => IconButton(
      tooltip: tip,
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
      iconSize: 17,
      color: AppColors.textSecondary,
      icon: Icon(icon),
    );
    final said = message.text.isNotEmpty && message.text != stoppedText;
    final last = isLast && !busy;
    final actions = [
      if (said) ...[
        action(Icons.copy, 'Copy', onCopy),
        ValueListenableBuilder<bool>(
          valueListenable: voice.speaking,
          builder: (context, speaking, _) => action(
            speaking ? Icons.stop_circle_outlined : Icons.volume_up_outlined,
            speaking ? 'Stop reading' : 'Read aloud',
            () => speaking ? voice.stopSpeaking() : voice.speak(plainForSpeech(message.text)),
          ),
        ),
        if (!message.failed && message.source != AnswerSource.none)
          HelpfulBar(
            place: SmartPlace.answer,
            subject: message.flow ?? message.id,
            flowId: message.flow,
            // Written on the phone: the server has not seen it.
            shown: message.flow != null
                ? null
                : () => {'asked': ?asked, 'said': message.text, 'by': message.source.name},
          ),
      ],
      if (last) ...[
        action(Icons.refresh, message.failed ? 'Try again' : 'Write again', onRegenerate),
        if (canShorten(message.depth)) _LengthChip('Shorter', () => onAgain(AnswerWant.shorter)),
        if (!isOfGuide(message.depth)) ...[
          if (canSayMore(message.depth)) _LengthChip('More', () => onAgain(AnswerWant.more)),
        ] else if (!ConnectivityService.instance.current.offline)
          _LengthChip('Write a fuller answer', () => onAgain(AnswerWant.more))
        else if (message.depth == guideKnowsNot)
          _LengthChip('Let the model try', () => onAgain(AnswerWant.more))
        else ...[
          if (message.depth != guideGoesOn) _LengthChip('Write an answer', () => onAgain(AnswerWant.more)),
          if (message.depth != fromGuide) _LengthChip('More from the guide', () => onAgain(AnswerWant.further)),
        ],
      ],
    ];
    // Under the newest answer the buttons have their own line; under older ones a short note stands beside them.
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.xs),
      child: note != null && (last || message.source == AnswerSource.local && message.depth == byModel)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (actions.isNotEmpty)
                  Transform.translate(
                    offset: const Offset(-AppSpacing.sm, 0),
                    child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: actions),
                  ),
                note,
                if (!last) const SizedBox(height: AppSpacing.sm),
              ],
            )
          : Row(
              children: [
                if (note != null) Flexible(child: note),
                if (note != null) const SizedBox(width: AppSpacing.xxs),
                ...actions,
              ],
            ),
    );
  }
}

/// "Shorter" or "More" under the last answer.
class _LengthChip extends StatelessWidget {
  const _LengthChip(this.label, this.onTap);

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: AppSpacing.xs),
    // A button of its own for a screen reader, not one text with the line below it.
    child: Semantics(
      container: true,
      button: true,
      child: Material(
        color: AppColors.primary.withValues(alpha: 0.1),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A way down to what is below the screen: more of a long answer, its cards.
class _JumpDown extends StatelessWidget {
  const _JumpDown({required this.below, required this.onTap});

  final ValueListenable<bool> below;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: below,
    builder: (context, more, _) => IgnorePointer(
      ignoring: !more,
      child: AnimatedScale(
        scale: more ? 1 : 0.6,
        duration: AppLayout.motion(context, AppMotion.medium),
        curve: AppMotion.enter,
        child: AnimatedOpacity(
          opacity: more ? 1 : 0,
          duration: AppLayout.motion(context, AppMotion.short),
          child: IconButton(
            tooltip: 'Go to the end',
            onPressed: onTap,
            style: IconButton.styleFrom(
              backgroundColor: AppColors.surface,
              side: BorderSide(color: AppColors.border),
              elevation: 3,
              shadowColor: Colors.black54,
              minimumSize: const Size.square(40),
            ),
            icon: Icon(Iconsax.arrow_down_1, size: 18, color: AppColors.primary),
          ),
        ),
      ),
    ),
  );
}

/// The answer is on its way. When the phone itself answers, a quiet line says what it is doing: loading a model and reading the
/// guide take a slow phone half a minute, and three dots tell nobody whether that is still going on.
class _Working extends StatefulWidget {
  const _Working({this.doing, this.below = false, this.apart = false});

  final ValueListenable<String?>? doing;

  /// Under words that stand there already.
  final bool below;

  /// What comes is the model's, set off from the guide's words above it as it will be once it is written ([StreamingMarkdown]).
  final bool apart;

  @override
  State<_Working> createState() => _WorkingState();
}

class _WorkingState extends State<_Working> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: 1);

  /// What is found at once needs no explaining.
  bool _late = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 450), () => setState(() => _late = true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    _c.dispose();
    super.dispose();
  }

  /// The last words are still on their way when the model has ended.
  String? _last;

  Widget _line(BuildContext context, String? now) {
    final doing = _last = now ?? _last;
    if (doing == null || !_late && !widget.below) {
      return Padding(padding: EdgeInsets.only(top: widget.below ? 6 : 0), child: _Typing(dot: widget.below ? 5 : 7));
    }
    final line = Semantics(
      key: const ValueKey('line'),
      liveRegion: true,
      label: doing,
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.only(top: widget.below && !widget.apart ? 8 : 1, bottom: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeTransition(
              opacity: Tween(begin: 0.35, end: 1.0).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
              child: Icon(Iconsax.cpu, size: 14, color: AppColors.primary),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: AnimatedSwitcher(
                duration: AppLayout.motion(context, AppMotion.medium),
                layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                child: Text(
                  doing,
                  key: ValueKey(doing),
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return widget.apart ? SetApart(child: line) : line;
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: AppLayout.motion(context, AppMotion.medium),
    curve: AppMotion.standard,
    alignment: Alignment.topLeft,
    child: widget.doing == null
        ? _line(context, null)
        : ValueListenableBuilder(valueListenable: widget.doing!, builder: (context, doing, _) => _line(context, doing)),
  );
}

/// Saarthi is writing: alone before the first word, smaller under the words while more are to come.
class _Typing extends StatefulWidget {
  const _Typing({this.dot = 7});

  final double dot;

  @override
  State<_Typing> createState() => _TypingState();
}

class _TypingState extends State<_Typing> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.dot + (widget.dot < 7 ? 3 : 13),
    child: AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Opacity(
                opacity:
                    0.3 + 0.7 * (1 - ((_c.value * 3 - i) % 3).clamp(0.0, 1.0)),
                child: Container(
                  width: widget.dot,
                  height: widget.dot,
                  decoration: BoxDecoration(
                    color: AppColors.textSecondary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.shown,
    required this.focus,
    required this.busy,
    required this.onSend,
    this.waits = true,
    required this.onStop,
    required this.onMic,
    required this.onMicLong,
    this.images = const [],
    this.onAttach,
    this.onRemoveImage,
    this.onEditImage,
  });

  final TextEditingController controller;

  /// Written into the empty field by the tour.
  final ValueListenable<String?> shown;
  final FocusNode focus;
  final bool busy;
  final VoidCallback onSend;
  /// The next question waits until the answer is written; not when only the phone's model adds to it by itself.
  final bool waits;
  final VoidCallback onStop;
  final VoidCallback onMic;
  final VoidCallback onMicLong;
  final List<Uint8List> images;

  /// Null when nothing could look at a photo (offline without such a model).
  final VoidCallback? onAttach;
  final ValueChanged<int>? onRemoveImage;

  /// Tap a photo: open it in the editor again.
  final ValueChanged<int>? onEditImage;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.md,
      AppSpacing.xxs,
      AppSpacing.xxs,
      AppSpacing.xxs,
    ),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppBars.radius),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (images.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (var i = 0; i < images.length; i++)
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      GestureDetector(
                        onTap: onEditImage == null ? null : () => onEditImage!(i),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            images[i],
                            width: 56,
                            height: 56,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                      Positioned(
                        top: -6,
                        right: -6,
                        child: GestureDetector(
                          onTap: () => onRemoveImage?.call(i),
                          child: CircleAvatar(
                            radius: 10,
                            backgroundColor: AppColors.textPrimary,
                            child: const Icon(
                              Icons.close,
                              size: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (onAttach != null)
              IconButton(
                tooltip: 'Add a photo',
                onPressed: busy ? null : onAttach,
                icon: Icon(
                  Iconsax.gallery_add,
                  size: 22,
                  color: AppColors.textSecondary,
                ),
              ),
            Expanded(
              child: ValueListenableBuilder<String?>(
                valueListenable: shown,
                builder: (context, words, _) => TextField(
                  controller: controller,
                  focusNode: focus,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 1000,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  style: TextStyle(fontSize: 15, color: AppColors.textPrimary),
                  decoration: InputDecoration(
                    hintText: words == null ? 'Ask Saarthi' : null,
                    hint: words == null ? null : _Typed(words),
                    counterText: '',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    hintStyle: TextStyle(color: AppColors.textSecondary),
                    contentPadding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.md,
                    ),
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: VoiceIo.instance.listening,
              builder: (context, listening, _) => GestureDetector(
                onLongPress: onMicLong,
                child: IconButton(
                  tooltip: listening
                      ? 'Stop listening'
                      : 'Speak (hold to change language)',
                  onPressed: busy ? null : onMic,
                  icon: Icon(
                    listening ? Icons.mic : Icons.mic_none,
                    size: 22,
                    color: listening
                        ? AppColors.error
                        : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.xxs),
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) => busy && (waits || value.text.trim().isEmpty)
                    ? IconButton.filledTonal(
                        tooltip: 'Stop',
                        onPressed: onStop,
                        icon: const Icon(Iconsax.stop, size: 20),
                      )
                    : IconButton.filled(
                        tooltip: 'Send',
                        onPressed: value.text.trim().isEmpty && images.isEmpty
                            ? null
                            : onSend,
                        icon: const Icon(Iconsax.send_1, size: 20),
                      ),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

/// Words being typed, with the caret behind them.
class _Typed extends StatelessWidget {
  const _Typed(this.words);

  final String words;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      text: words,
      children: [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Container(width: 2, height: 18, margin: const EdgeInsets.only(left: 1), color: AppColors.primary),
        ),
      ],
    ),
    maxLines: 1,
    overflow: TextOverflow.clip,
    softWrap: false,
    style: TextStyle(fontSize: 15, color: AppColors.textPrimary),
  );
}

PopupMenuItem<String> _menuItem(
  String value,
  IconData icon,
  String label, {
  bool enabled = true,
}) => PopupMenuItem(
  value: value,
  enabled: enabled,
  child: Row(
    children: [
      Icon(icon, size: 18),
      const SizedBox(width: AppSpacing.md),
      Text(label),
    ],
  ),
);
