import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/ui/glance.dart';
import '../../../utils/app_colors.dart';
import '../../ai/assistant/assistant_language.dart';
import '../../ai/assistant/assistant_privacy.dart';
import '../../ai/assistant/assistant_router.dart' show HistoryTurn;
import '../../ai/assistant/chat_cards.dart';
import '../../ai/assistant/chat_v2.dart';
import '../../ai/assistant/online_assistant.dart';
import '../../ai/assistant/photo_picker.dart';
import '../../../core/photos/photo_editor.dart';
import '../../ai/assistant/streaming_markdown.dart' show ChunkPump;
import '../../ai/assistant/think_filter.dart' show takeBack, withPiece;
import '../../ai/assistant/voice_io.dart';
import 'tour.dart';

/// "Ask the guide": a short conversation with Saarthi standing beside the traveller at [place].
/// Questions can be spoken (answers are then read aloud) or a photo ("What is this?").
/// Only the place and the stop go with the question: no location, trip or health.
Future<void> showGuideAsk(
  BuildContext context, {
  required TourPlace place,
  required Tour tour,
  int? stop,
  String? question,
  bool photo = false,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _GuideAsk(place: place, tour: tour, stop: stop, question: question, photo: photo),
);

class _Turn {
  _Turn.user(this.text, {this.image}) : user = true;
  _Turn.guide() : user = false, text = '', image = null;

  final bool user;
  String text;
  final Uint8List? image;
  bool done = false;
  bool failed = false;
  RichTurn? rich;

  /// When all the words were there: its cards are built then.
  DateTime? builtAt;
}

class _GuideAsk extends StatefulWidget {
  const _GuideAsk({required this.place, required this.tour, this.stop, this.question, this.photo = false});

  final TourPlace place;
  final Tour tour;
  final int? stop;
  final String? question;
  final bool photo;

  @override
  State<_GuideAsk> createState() => _GuideAskState();
}

class _GuideAskState extends State<_GuideAsk> {
  final _online = OnlineAssistant()..live = true;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _turns = <_Turn>[];
  late final _conversation = 'guide-${widget.place.id}-${DateTime.now().millisecondsSinceEpoch}';
  Uint8List? _photo;
  StreamSubscription<String>? _answer;
  ChunkPump? _pump;
  bool _voice = false;
  int? _speakingTurn;

  bool get _busy => _answer != null;

  @override
  void initState() {
    super.initState();
    VoiceIo.instance.speaking.addListener(_onSpeaking);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.photo) {
        unawaited(_pickPhoto(thenAsk: true));
      } else if (widget.question case final q?) {
        _send(q);
      }
    });
  }

  @override
  void dispose() {
    unawaited(_answer?.cancel());
    _pump?.dispose();
    VoiceIo.instance.speaking.removeListener(_onSpeaking);
    if (_speakingTurn != null) unawaited(VoiceIo.instance.stopSpeaking());
    unawaited(VoiceIo.instance.stopListening());
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSpeaking() {
    if (!VoiceIo.instance.speaking.value && _speakingTurn != null && mounted) setState(() => _speakingTurn = null);
  }

  Future<void> _pickPhoto({bool thenAsk = false}) async {
    final bytes = await pickPhotoForSaarthi(context);
    if (!mounted || bytes == null) return;
    setState(() => _photo = bytes);
    if (thenAsk) _send('');
  }

  void _send(String raw) {
    if (_busy) return;
    final photo = _photo;
    var q = raw.trim();
    if (q.isEmpty && photo == null) return;
    if (q.isEmpty) q = 'What is this? Tell me about it as my guide here.';
    final history = [
      for (final t in _turns)
        if (t.text.isNotEmpty && !t.failed) HistoryTurn(user: t.user, text: t.text),
    ];
    final answer = _Turn.guide()..rich = RichTurn(conversationId: _conversation);
    setState(() {
      _turns
        ..add(_Turn.user(raw.trim().isEmpty ? 'What is this?' : raw.trim(), image: photo))
        ..add(answer);
      _photo = null;
      _text.clear();
    });
    _toEnd();
    _online
      ..turn = answer.rich
      ..extra = {
        'guide': {'place_id': widget.place.id, 'stop': ?widget.stop},
        if (photo != null) 'image': {'mime': imageMime(photo), 'data': base64Encode(photo)},
      };
    final spoken = _voice;
    _voice = false;
    final pump = _pump = ChunkPump(
      onFlush: (words) {
        if (!mounted) return;
        setState(() => answer.text += words);
        _toEnd();
      },
    );
    // The words first, then what belongs to them.
    answer.rich!.addListener(() {
      if (!pump.begun) return;
      unawaited(
        pump.finish().then((_) {
          if (mounted) setState(() => answer.builtAt ??= DateTime.now());
        }),
      );
    });
    _answer = _online
        .ask(q, history: history, share: ShareDecision.none, replyLanguage: AssistantLanguage.detect(q))
        .listen(
          (delta) {
            if (!delta.startsWith(takeBack)) return pump.add(delta);
            pump.clear();
            if (mounted) setState(() => answer.text = withPiece('', delta));
          },
          onError: (Object e) {
            debugPrint('[guide] ask failed: $e');
            pump.dispose();
            if (!mounted) return;
            setState(() {
              answer
                ..failed = true
                ..done = true
                ..text = 'The guide needs the internet for questions. The tour above works without it.';
              _answer = null;
            });
          },
          onDone: () async {
            await pump.finish();
            if (!mounted) return;
            setState(() {
              answer
                ..builtAt ??= DateTime.now()
                ..done = true;
              _answer = null;
            });
            if (spoken && answer.text.isNotEmpty) _speak(_turns.indexOf(answer));
          },
          cancelOnError: true,
        );
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) {
      unawaited(
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        ),
      );
    }
  });

  Future<void> _speak(int i) async {
    if (_speakingTurn == i) {
      await VoiceIo.instance.stopSpeaking();
      return;
    }
    await VoiceIo.instance.stopSpeaking();
    if (!mounted) return;
    setState(() => _speakingTurn = i);
    await VoiceIo.instance.speak(_turns[i].text);
  }

  Future<void> _listen() async {
    if (VoiceIo.instance.listening.value) {
      await VoiceIo.instance.stopListening();
      return;
    }
    try {
      await VoiceIo.instance.listen(
        onText: (text, last) {
          if (!mounted) return;
          _text.text = text;
          if (last && text.trim().isNotEmpty) {
            _voice = true;
            _send(text);
          }
        },
      );
    } on VoiceUnavailable catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  List<String> get _ideas => [
    if (widget.stop case final s? when s < widget.tour.stops.length) 'Tell me more about ${widget.tour.stops[s].title}',
    'What should I not miss here?',
    'The story of this place in one minute',
    'Is photography allowed inside?',
    'What is nearby after this?',
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.82,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
              child: Row(
                children: [
                  const IconDisc(Icons.record_voice_over_outlined, size: 40),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Ask your guide', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                        Text(
                          widget.stop == null
                              ? widget.place.name
                              : '${widget.place.name}  ·  stop ${widget.stop! + 1}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
            Expanded(
              child: _turns.isEmpty
                  ? _Ideas(ideas: _ideas, onPick: _send, onPhoto: () => unawaited(_pickPhoto(thenAsk: true)))
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      itemCount: _turns.length,
                      itemBuilder: (context, i) {
                        final t = _turns[i];
                        return t.user
                            ? _Asked(turn: t)
                            : _Answered(
                                turn: t,
                                speaking: _speakingTurn == i,
                                onListen: () => unawaited(_speak(i)),
                                onReply: _send,
                              );
                      },
                    ),
            ),
            if (_photo case final p?)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () async {
                        final out = await PhotoEditor.editBytes(context, p);
                        if (out != null && mounted) setState(() => _photo = out);
                      },
                      child: ClipRRect(
                        borderRadius: AppRadii.smAll,
                        child: Image.memory(p, width: 52, height: 52, fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'Photo added. Tap it to crop or mark it up.',
                        style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove the photo',
                      onPressed: () => setState(() => _photo = null),
                      icon: const Icon(Iconsax.close_circle, size: 20),
                    ),
                  ],
                ),
              ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.sm, AppSpacing.sm, AppSpacing.sm),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Ask with a photo',
                      onPressed: _busy ? null : () => unawaited(_pickPhoto()),
                      icon: const Icon(Iconsax.camera),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _text,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: _send,
                        decoration: InputDecoration(
                          hintText: 'Ask about anything here',
                          filled: true,
                          fillColor: scheme.surfaceContainer,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
                          border: OutlineInputBorder(borderRadius: AppRadii.pillAll, borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    ValueListenableBuilder(
                      valueListenable: _text,
                      builder: (context, v, _) => ValueListenableBuilder(
                        valueListenable: VoiceIo.instance.listening,
                        builder: (context, listening, _) => v.text.trim().isEmpty && _photo == null
                            ? IconButton.filledTonal(
                                tooltip: listening ? 'Stop listening' : 'Ask by voice',
                                onPressed: _busy ? null : () => unawaited(_listen()),
                                icon: Icon(listening ? Iconsax.stop : Iconsax.microphone_2),
                              )
                            : IconButton.filled(
                                tooltip: 'Ask',
                                onPressed: _busy ? null : () => _send(_text.text),
                                icon: const Icon(Iconsax.send_1),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Ideas extends StatelessWidget {
  const _Ideas({required this.ideas, required this.onPick, required this.onPhoto});

  final List<String> ideas;
  final void Function(String) onPick;
  final VoidCallback onPhoto;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(AppSpacing.lg),
    children: [
      InkWell(
        onTap: onPhoto,
        borderRadius: AppRadii.mdAll,
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.08),
            borderRadius: AppRadii.mdAll,
          ),
          child: Row(
            children: [
              const IconDisc(Iconsax.camera, size: 40),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'What is this?',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    Text(
                      'Take a photo of a carving, an object or a sign',
                      style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.primary),
            ],
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      Text(
        'OR ASK',
        style: TextStyle(
          fontSize: 10.5,
          letterSpacing: 0.8,
          fontWeight: FontWeight.w700,
          color: AppColors.textSecondary,
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final q in ideas)
            ActionChip(
              avatar: const Icon(Iconsax.message_question, size: 16),
              label: Text(q),
              onPressed: () => onPick(q),
            ),
        ],
      ),
    ],
  );
}

class _Asked extends StatelessWidget {
  const _Asked({required this.turn});

  final _Turn turn;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md, left: 48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (turn.image case final img?)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: ClipRRect(
                borderRadius: AppRadii.mdAll,
                child: Image.memory(img, width: 160, height: 160, fit: BoxFit.cover),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm + 2),
            decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(4),
              ),
            ),
            child: Text(
              turn.text,
              style: TextStyle(fontSize: 14, height: 1.35, color: Theme.of(context).colorScheme.onPrimary),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Answered extends StatelessWidget {
  const _Answered({required this.turn, required this.speaking, required this.onListen, required this.onReply});

  final _Turn turn;
  final bool speaking;
  final VoidCallback onListen;
  final ValueChanged<String> onReply;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rich = turn.rich;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md, right: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IconDisc(Icons.record_voice_over_outlined, size: 30, iconSize: 16),
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm + 2),
                  decoration: BoxDecoration(
                    color: turn.failed ? AppColors.warning.withValues(alpha: 0.1) : scheme.surfaceContainer,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(4),
                      topRight: Radius.circular(16),
                      bottomLeft: Radius.circular(16),
                      bottomRight: Radius.circular(16),
                    ),
                  ),
                  child: turn.text.isEmpty
                      ? const SizedBox(
                          width: 36,
                          height: 18,
                          child: Center(child: LinearProgressIndicator(minHeight: 3)),
                        )
                      : Text(turn.text, style: TextStyle(fontSize: 14, height: 1.45, color: AppColors.textPrimary)),
                ),
                if (rich != null && rich.cards.isNotEmpty && turn.builtAt != null)
                  ChatCards(
                    cards: rich.cards,
                    actions: rich.actions,
                    onChanged: (_, {summary}) {},
                    onReply: onReply,
                    since: turn.builtAt,
                  ),
                if (turn.done && !turn.failed && turn.text.isNotEmpty)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                    ),
                    onPressed: onListen,
                    icon: Icon(speaking ? Iconsax.pause : Iconsax.volume_high, size: 16),
                    label: Text(speaking ? 'Pause' : 'Listen'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
