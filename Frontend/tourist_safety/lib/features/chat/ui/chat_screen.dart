import '../../../app/auth_state.dart';
import '../../people/person_avatar.dart';
import 'widgets/group_avatar.dart';
import '../../../core/ui/route_cover.dart';
import '../../../core/ui/shared_avatar.dart';
import '../mentions.dart' show ChatPerson, MentionTextController, mentionMark;
import 'widgets/mention_suggestions.dart';
import '../../../widgets/loading_skeleton.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';

import '../../../app/shell/saarthi_top_bar.dart';
import '../../../app/theme/tokens.dart';
import '../chat_service.dart';
import '../data/chat_models.dart';
import '../transport/chat_transport_selector.dart';
import '../voice/voice_player.dart';
import '../voice/voice_recorder.dart';
import '../../tracking/live_share_consent_sheet.dart';
import '../../tracking/live_share_controller.dart';
import 'chat_format.dart';
import 'chat_view.dart';
import 'widgets/chat_composer.dart';
import 'widgets/message_bubble.dart';
import 'widgets/nearby_chip.dart';
import 'widgets/typing_bubble.dart';
import 'widgets/voice_bubble.dart';
import '../typing.dart';
import '../saarthi/mention.dart' show mentionsSaarthi;
import '../../ai/assistant/photo_picker.dart';
import '../../../core/photos/photo_editor.dart';
import '../../ai/engine/active_model.dart';
import '../../ai/models/model_download_manager.dart';

/// Opening a conversation is mostly to read it: the keyboard comes up only when the user is
/// about to write (a draft waits, nothing is there to read yet, or they chose "Message").
bool chatKeyboardOnArrival({
  required bool hasDraft,
  required bool empty,
  required bool startWriting,
}) => hasDraft || empty || startWriting;

/// One group or direct conversation (`/chat/:conversationId`).
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.conversationId,
    this.view,
    this.startWriting = false,
    this.now,
    this.player,
    this.recorder,
    this.onOpenGroup,
  });

  final String conversationId;

  /// Opens a group's page from the header (the group's route when left out).
  final ValueChanged<String>? onOpenGroup;
  final ChatView? view;

  /// Opened to write (e.g. "Message" on a group member).
  final bool startWriting;
  final DateTime Function()? now;
  final VoicePlayer? player;
  final VoiceRecorder Function()? recorder;

  /// The conversation on screen, if any (its messages do not notify).
  static String? onScreen;
  static void forgetDrafts() => _ChatScreenState._drafts.clear();
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  /// Unsent text per conversation, kept while the app runs.
  static final _drafts = <String, String>{};

  final _input = MentionTextController();
  final _focus = FocusNode();
  /// The chat this screen shows. Opened from a notification on a cold start, the screen can come up before
  /// chat has started (it starts once the signed-in session is restored): it then attaches when chat does.
  ChatView? _view;
  StreamSubscription<List<ChatMessage>>? _sub;
  StreamSubscription<Set<String>>? _aiSub;
  StreamSubscription<ChatRoute>? _routeSub;
  StreamSubscription<Typists>? _typingSub;

  /// Who is typing here (member id -> name), and the text last seen in the box (so a cursor move is not typing).
  Map<String, String> _typists = const {};
  String _lastText = '';
  List<ChatMessage>? _messages;
  bool _answering = false;
  ChatRoute _route = ChatRoute.internet;
  String? _title;
  // Known from the id before the conversation loads (direct ids are `dm-…`), so a direct chat never flashes the
  // group layout (names and photos beside messages) while it loads.
  late ConversationKind _kind = widget.conversationId.startsWith('dm-') ? ConversationKind.direct : ConversationKind.group;
  String? _peerId;
  String? _groupId;
  bool _arrived = false;

  /// Everyone else here, for @mentions.
  /// Everyone in the conversation but the user; null until read.
  List<ChatPerson>? _people;
  Timer? _arrival;

  String get _cid => widget.conversationId;
  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Whether this phone's Saarthi can look at photos is known once the model list is read.
    unawaited(() async {
      await ActiveModel.instance.restore();
      await ModelDownloadManager.instance.initialize();
      if (mounted) setState(() {});
    }().catchError((Object _) {}));
    _input.text = _drafts[_cid] ?? '';
    _lastText = _input.text;
    final view = widget.view ?? ChatService.instance.current.value;
    if (view == null) {
      ChatService.instance.current.addListener(_chatStarted);
      return;
    }
    _attach(view);
  }

  void _chatStarted() {
    final view = ChatService.instance.current.value;
    if (view == null || !mounted || _view != null) return;
    ChatService.instance.current.removeListener(_chatStarted);
    setState(() => _attach(view));
  }

  void _attach(ChatView view) {
    _view = view;
    _here(true);
    _typists = view.typingNow[_cid] ?? const {};
    _typingSub = view.typingChanges.listen(
      (t) => mounted ? setState(() => _typists = t[_cid] ?? const {}) : null,
    );
    _input.addListener(_onInput);
    _route = view.route;
    _answering = view.answeringNow.contains(_cid);
    _sub = view.watchMessages(_cid).listen((list) {
      if (!mounted) return;
      setState(() => _messages = list);
      if (!_arrived) {
        _arrived = true;
        _arrive(list.isEmpty);
      }
    });
    _aiSub = view.aiAnswering.listen(
      (s) => mounted ? setState(() => _answering = s.contains(_cid)) : null,
    );
    _routeSub = view.routes.listen(
      (r) => mounted ? setState(() => _route = r) : null,
    );
    unawaited(
      view.watchConversations().first.then((list) {
        final c = list.where((c) => c.id == _cid).firstOrNull;
        if (c != null && mounted) {
          setState(() {
            _title = c.title;
            _kind = c.kind;
            _peerId = c.peerId;
            _groupId =
                c.groupId ?? (c.kind == ConversationKind.group ? c.id : null);
          });
        }
      }),
    );
    unawaited(view.loadLatest(_cid));
    unawaited(
      view.members(_cid).then((p) {
        if (!mounted) return;
        setState(() => _people = p);
        _input.names = [for (final x in p) x.name];
      }),
    );
  }

  void _here(bool shown) {
    _view?.opened(shown ? _cid : null);
    _view?.onScreen(this, visible: shown);
    ChatScreen.onScreen = shown
        ? _cid
        : (ChatScreen.onScreen == _cid ? null : ChatScreen.onScreen);
  }

  void _arrive(bool empty) {
    final want = chatKeyboardOnArrival(
      hasDraft: _input.text.trim().isNotEmpty,
      empty: empty,
      startWriting: widget.startWriting,
    );
    if (!want) return;
    // After the page has slid in, so the keyboard does not fight the transition.
    _arrival = Timer(AppMotion.medium, () {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true))
        _focus.requestFocus();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // In the background the conversation is not being read: new messages notify and count.
    if (state == AppLifecycleState.paused) {
      _here(false);
      _view?.typing(_cid, on: false);
    }
    if (state == AppLifecycleState.resumed) _here(true);
  }

  /// Typing tells the others (spec §5.21); clearing the box or sending says "stopped".
  void _onInput() {
    final text = _input.text;
    if (text == _lastText) return; // the cursor moved, nothing was typed
    _lastText = text;
    _view?.typing(_cid, on: text.trim().isNotEmpty);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ChatService.instance.current.removeListener(_chatStarted);
    _arrival?.cancel();
    _drafts[_cid] = _input.text;
    if (_input.text.trim().isEmpty) _drafts.remove(_cid);
    _here(false);
    _input.removeListener(_onInput);
    _view?.typing(_cid, on: false);
    unawaited(_sub?.cancel());
    unawaited(_aiSub?.cancel());
    unawaited(_routeSub?.cancel());
    unawaited(_typingSub?.cancel());
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Sign-out: unsent drafts of the previous user must not show for the next one.

  Future<void> _send() async {
    final text = _input.text.trim();
    final view = _view;
    if (text.isEmpty || view == null) return;
    HapticFeedback.selectionClick();
    final photos = _canAttachPhoto() ? List.of(_photos) : const <Uint8List>[];
    _input.clear();
    _drafts.remove(_cid);
    setState(_photos.clear);
    await view.send(ChatDraft.text(_cid, text, photos: photos));
  }

  /// Photos for Saarthi answering on this phone: only offline (the online Saarthi cannot see them), only with a
  /// model that can see, and only in a message that asks Saarthi.
  final _photos = <Uint8List>[];

  bool _canAttachPhoto() =>
      (_view?.route ?? ChatRoute.internet) == ChatRoute.mesh && mentionsSaarthi(_input.text) && localModelSees;

  Future<void> _editPhoto(int i) async {
    if (i >= _photos.length) return;
    final out = await PhotoEditor.editBytes(context, _photos[i]);
    if (out != null && mounted && i < _photos.length) setState(() => _photos[i] = out);
  }

  Future<void> _attachPhoto() async {
    final bytes = await pickPhotoForSaarthi(context);
    if (bytes != null && mounted && _photos.length < maxSaarthiPhotos) setState(() => _photos.add(bytes));
  }

  Future<void> _sendVoice(VoiceClip clip) async {
    await _view?.send(
      ChatDraft.voice(
        _cid,
        clip.path,
        durationMs: clip.durationMs,
        waveform: clip.waveform,
      ),
    );
  }

  /// A group's members by first name, the user last ("Abhinav, Riya, You"). Typing and Saarthi writing
  /// show as bubbles in the conversation, and going to members nearby as the Nearby pill: never here.
  String? get _subtitle {
    if (_kind != ConversationKind.group) return null;
    final people = _people;
    if (people == null) return 'Group';
    if (people.isEmpty) return 'Only you';
    return [
      for (final p in people) p.name.trim().split(RegExp(r'\s+')).first,
      'You',
    ].join(', ');
  }

  /// Shares the user's live location with this chat's group (or opens the group map when already
  /// sharing), and tells the chat so members know where to look.
  Future<void> _liveLocation() async {
    final group = _groupId;
    if (group == null) return;
    HapticFeedback.selectionClick();
    final live = LiveShareController.instance;
    if (live.isSharingWith(group)) {
      unawaited(context.push(Routes.groupMap(group)));
      return;
    }
    final choice = await showLiveShareSheet(context, _title ?? 'this group');
    if (choice == null || !mounted) return;
    try {
      await live.start(groupId: group, withAuthorities: choice.withPolice, duration: choice.duration);
    } on LiveShareException catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!mounted) return;
    setState(() {});
    final ends = live.value.endsAt;
    final until = ends == null ? '' : ' until ${TimeOfDay.fromDateTime(ends).format(context)}';
    await _view?.send(ChatDraft.text(_cid, '$liveShareMessagePrefix$until.'));
  }

  /// "@saarthi " (chosen, so it asks) where the user is writing, ready for the question.
  void _askSaarthi() {
    HapticFeedback.selectionClick();
    final v = _input.value;
    final at = v.selection.isValid ? v.selection.baseOffset : v.text.length;
    final before = v.text.substring(0, at);
    final lead = before.isEmpty || before.endsWith(' ') || before.endsWith('\n')
        ? ''
        : ' ';
    final insert = '$lead@${mentionMark}saarthi ';
    _input.value = TextEditingValue(
      text: v.text.replaceRange(at, at, insert),
      selection: TextSelection.collapsed(offset: at + insert.length),
    );
    _focus.requestFocus();
  }

  /// The header: a group chat opens the group, a direct chat opens the person.
  void _openHeader() {
    final group = _groupId;
    final peer = _peerId;
    if (group != null) {
      HapticFeedback.selectionClick();
      (widget.onOpenGroup ?? (id) => context.push(Routes.group(id)))(group);
    } else if (_kind == ConversationKind.direct && peer != null) {
      HapticFeedback.selectionClick();
      context.push(Routes.person(peer, name: _title, conversation: _cid));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final padding = MediaQuery.paddingOf(context);
    final top = padding.top + AppBars.gap + AppBars.topHeight + AppSpacing.sm;
    final view = _view;
    final subtitle = _subtitle;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                Expanded(
                  child: view == null
                      ? Center(
                          // Signed in: chat is starting (a cold start from a notification), a moment away.
                          child: AuthState.instance.isSignedIn
                              ? const SizedBox.square(
                                  dimension: 24,
                                  child: CircularProgressIndicator(strokeWidth: 2.5),
                                )
                              : Text(
                                  'Sign in to chat',
                                  style: theme.textTheme.bodyLarge,
                                ),
                        )
                      : _MessageList(
                          messages: _messages,
                          meId: view.meId,
                          group: _kind == ConversationKind.group,
                          onLiveMap: _groupId == null ? null : () => context.push(Routes.groupMap(_groupId!)),
                          now: _now(),
                          top: top,
                          player: widget.player,
                          onRetry: view.retry,
                          typists: _typists,
                          answering: _answering,
                          names: [
                            for (final p in _people ?? const <ChatPerson>[])
                              p.name,
                          ],
                        ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.xs,
                      AppSpacing.md,
                      AppSpacing.sm,
                    ),
                    // A screen opened over this one: closing it brings the keyboard back only for a draft.
                    child: RouteCover(
                      onCovered: () => _arrival?.cancel(),
                      onUncovered: () {
                        if (mounted && _input.text.trim().isNotEmpty)
                          _focus.requestFocus();
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MentionSuggestions(
                            controller: _input,
                            focus: _focus,
                            // With one person, @ is for asking Saarthi.
                            people: _kind == ConversationKind.group
                                ? _people ?? const []
                                : const [],
                            saarthi: true,
                          ),
                          ChatComposer(
                            controller: _input,
                            focus: _focus,
                            hint: 'Message',
                            onAskSaarthi: _askSaarthi,
                            onLiveLocation: _groupId == null ? null : _liveLocation,
                            sharingLive: _groupId != null && LiveShareController.instance.isSharingWith(_groupId!),
                            route: () => _view?.route ?? ChatRoute.internet,
                            onSend: _send,
                            onVoice: _sendVoice,
                            canAttachPhoto: _canAttachPhoto,
                            onAttachPhoto: _attachPhoto,
                            photos: _photos,
                            onRemovePhoto: (i) => setState(() => _photos.removeAt(i)),
                            onEditPhoto: (i) => unawaited(_editPhoto(i)),
                            recorder: widget.recorder,
                          ),
                        ],
                      ),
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
            child: SaarthiTopBar(
              title: _title ?? 'Chat',
              leading: IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              fitTitle: false,
              statusChip: _route == ChatRoute.mesh
                  ? NearbyChip(conversationId: _cid)
                  : null,
              titleWidget: _TitleTap(
                onTap: (_groupId == null && _peerId == null)
                    ? null
                    : _openHeader,
                child: Row(
                  children: [
                    if (_title != null) ...[
                      if (_kind == ConversationKind.direct && _peerId != null)
                        SharedAvatar(
                          tag: AvatarTags.person(_peerId!),
                          size: 36,
                          builder: (s) => PersonAvatar(
                            id: _peerId!,
                            name: _title!,
                            radius: s / 2,
                          ),
                        )
                      else
                        SharedAvatar(
                          tag: AvatarTags.group(
                            _groupId ?? widget.conversationId,
                          ),
                          size: 36,
                          builder: (s) => GroupAvatar(
                            id: _groupId ?? widget.conversationId,
                            name: _title!,
                            radius: s / 2,
                          ),
                        ),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _title ?? 'Chat',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (subtitle != null)
                            AnimatedSwitcher(
                              duration: AppMotion.short,
                              layoutBuilder: (current, previous) => Stack(
                                alignment: Alignment.centerLeft,
                                children: [...previous, ?current],
                              ),
                              child: Text(
                                subtitle,
                                key: ValueKey(subtitle),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How a live-share announcement starts: the conversation shows "Open group map" under it.
const liveShareMessagePrefix = 'Sharing my live location';

class _LiveMapLink extends StatelessWidget {
  const _LiveMapLink({required this.mine, required this.onTap});

  final bool mine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.only(left: mine ? 0 : 36, top: 2, bottom: AppSpacing.xs),
          child: TextButton.icon(
            onPressed: onTap,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            icon: const Icon(Icons.map_outlined, size: 18),
            label: const Text('Open group map'),
          ),
        ),
      );
}

class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.messages,
    required this.meId,
    required this.group,
    required this.now,
    required this.top,
    required this.onRetry,
    this.player,
    this.names = const [],
    this.typists = const {},
    this.answering = false,
    this.onLiveMap,
  });

  /// Opens the group map: offered under a "sharing my live location" message.
  final VoidCallback? onLiveMap;

  final List<ChatMessage>? messages;

  /// Who is typing here (member id -> name), and Saarthi writing an answer: bubbles at the newest end.
  final Map<String, String> typists;
  final bool answering;
  final String meId;
  final List<String> names;
  final bool group;
  final DateTime now;
  final double top;
  final Future<void> Function(String id) onRetry;
  final VoicePlayer? player;

  @override
  Widget build(BuildContext context) {
    final list = messages;
    if (list == null) {
      // Shapes only: a few bubbles each way while the phone reads the conversation.
      final at = now.millisecondsSinceEpoch;
      ChatMessage shape(String id, String from, String body) => ChatMessage(
        id: id,
        conversationId: '',
        senderId: from,
        kind: ChatKind.text,
        body: body,
        origin: ChatOrigin.online,
        createdAt: at,
        state: DeliveryState.sent,
      );
      return LoadingSkeleton(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          reverse: true,
          padding: EdgeInsets.fromLTRB(
            AppSpacing.md,
            top,
            AppSpacing.md,
            AppSpacing.sm,
          ),
          children: [
            for (final m in [
              shape('a', meId, 'On my way, ten minutes'),
              shape(
                'b',
                'other',
                'We are at the main gate near the ticket counter',
              ),
              shape('c', 'other', 'Where are you?'),
              shape('d', meId, 'Reached the fort'),
            ])
              MessageBubble(message: m, meId: meId, showName: false),
          ],
        ),
      );
    }
    final typing = TypingSlot(
      typists: typists,
      group: group,
      saarthi: answering,
    );
    if (list.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Text(
                    group ? 'Say hello to the group.' : 'Say hello.',
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.sm,
              ),
              child: typing,
            ),
          ],
        ),
      );
    }
    // Newest at the bottom: the list is built reversed so it opens at the latest message.
    final items = <Widget>[];
    for (var i = 0; i < list.length; i++) {
      final m = list[i];
      final prev = i > 0 ? list[i - 1] : null;
      final newDay =
          prev == null ||
          dayHeader(prev.createdAt, now) != dayHeader(m.createdAt, now);
      if (newDay) items.add(DayDivider(label: dayHeader(m.createdAt, now)));
      final sameRun =
          !newDay &&
          prev.senderId == m.senderId &&
          prev.kind != ChatKind.system &&
          (prev.kind == ChatKind.ai) == (m.kind == ChatKind.ai);
      final showName = group && m.senderId != meId && !sameRun;
      final next = i + 1 < list.length ? list[i + 1] : null;
      final lastOfRun =
          next == null ||
          dayHeader(next.createdAt, now) != dayHeader(m.createdAt, now) ||
          next.senderId != m.senderId ||
          next.kind == ChatKind.system ||
          (next.kind == ChatKind.ai) != (m.kind == ChatKind.ai);
      final theirs =
          group &&
          m.kind != ChatKind.system &&
          (m.senderId != meId || m.kind == ChatKind.ai);
      final Widget? avatar = !theirs || !lastOfRun
          ? null
          : m.kind == ChatKind.ai
          ? const SaarthiMark(radius: 14)
          : PersonAvatar(
              id: m.senderId,
              name: m.senderName ?? 'Someone',
              radius: 14,
            );
      items.add(
        MessageBubble(
          key: ValueKey(m.id),
          message: m,
          meId: meId,
          showName: showName,
          indent: theirs,
          avatar: avatar,
          first: !sameRun,
          last: lastOfRun,
          mentionNames: names,
          onRetry: () => onRetry(m.id),
          voice: m.kind == ChatKind.voice
              ? _Voice(message: m, mine: m.senderId == meId, player: player)
              : null,
        ),
      );
      if (onLiveMap != null && m.kind == ChatKind.text && (m.body ?? '').startsWith(liveShareMessagePrefix)) {
        items.add(_LiveMapLink(mine: m.senderId == meId, onTap: onLiveMap!));
      }
    }
    items.add(typing);
    final reversed = items.reversed.toList();
    return ListView.builder(
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      // Visual edges even though reversed: room under the header at the top, a little above the field.
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        top,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      itemCount: reversed.length,
      itemBuilder: (context, i) => reversed[i],
    );
  }
}

class _Voice extends StatelessWidget {
  const _Voice({required this.message, required this.mine, this.player});

  final ChatMessage message;
  final bool mine;
  final VoicePlayer? player;

  @override
  Widget build(BuildContext context) {
    final p = player ?? ChatService.instance.voice;
    return ValueListenableBuilder<VoicePlayback?>(
      valueListenable: p.now,
      builder: (context, now, _) => ValueListenableBuilder<String?>(
        valueListenable: p.failed,
        builder: (context, failed, _) => VoiceBubble(
          message: message,
          mine: mine,
          playback: now?.messageId == message.id ? now : null,
          unavailable: failed == message.id,
          onToggle: () => p.toggle(message),
        ),
      ),
    );
  }
}

/// The header's name and photo: a tap opens the group.
class _TitleTap extends StatelessWidget {
  const _TitleTap({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => onTap == null
      ? child
      : Semantics(
          button: true,
          hint: 'Open the profile',
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadii.mdAll,
            child: child,
          ),
        );
}
