// lib/features/me/me_question.dart
//
// The one question that is open now (Backend/server/intel/me/questions.py): the same on Home, in the trip, on the empty chat and in the
// notification, and gone everywhere once it is answered. Its words come from the server; without internet the phone asks the simple
// ones itself.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../ai/assistant/assistant_screen.dart';
import '../dev/dev_access.dart';
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../trips/rail_card.dart';
import '../trips/trip_editor.dart';
import '../trips/trip_plan.dart';
import 'me_state.dart';
import 'me_store.dart';

/// Something to tap. With [open] it is not an answer yet: the app opens that (add_stay, rail, chat with [ask]).
@immutable
class MeAnswer {
  const MeAnswer(this.word, this.label, {this.open, this.ask});

  MeAnswer.of(Map<String, Object?> j) : this('${j['word']}', '${j['label']}', open: j['open'] as String?, ask: j['ask'] as String?);

  final String word, label;
  final String? open, ask;

  Map<String, Object?> toJson() => {'word': word, 'label': label, 'open': ?open, 'ask': ?ask};
}

@immutable
class MeQuestion {
  const MeQuestion(this.kind, this.item, this.text, this.answers, {this.line});

  MeQuestion.of(Map<String, Object?> j)
    : this(
        '${j['kind']}',
        j['item'] as String?,
        '${j['text']}',
        [for (final a in j['answers'] as List? ?? const []) MeAnswer.of((a as Map).cast<String, Object?>())],
        line: j['line'] as String?,
      );

  /// What the phone can ask by itself; [name] is the thing on the plan it is about.
  static MeQuestion? own(MeAsk a, String? name) {
    MeQuestion q(String text, List<MeAnswer> answers) => MeQuestion(a.kind, a.item, text, answers);
    return switch (a.kind) {
      'arrived' => q('Have you arrived?', const [MeAnswer('arrived', 'Yes'), MeAnswer('aboard', 'Running late'), MeAnswer('missed', 'I did not take it')]),
      'aboard' => q(name == null ? 'Are you on your way?' : 'Are you on $name?', const [MeAnswer('aboard', 'Yes'), MeAnswer('missed', 'No')]),
      'went' when name != null => q('Did you go to $name?', const [MeAnswer('done', 'Yes'), MeAnswer('skipped', 'Skipped it'), MeAnswer('later', 'Later today')]),
      'over' => q('Is your trip over?', const [MeAnswer('over', 'Yes'), MeAnswer('going', 'Still travelling')]),
      _ => null,
    };
  }

  /// The one that is open in [s]: the server's, or of a state the phone worked out itself the first it can ask.
  static MeQuestion? openIn(MeState s, TripPlan? plan) {
    if (!s.own) return s.question;
    for (final a in s.ask) {
      final it = plan?.items.where((i) => i.id == a.item).firstOrNull;
      if (a.item != null && it == null) continue;
      final asked = own(a, it == null ? null : (it.kind == ItemKind.travel ? it.label : it.place?.name));
      if (asked != null) return asked;
    }
    return null;
  }

  /// Answers that say what is so now: they count at once, also without internet.
  static const said = {'arrived', 'aboard', 'went', 'over'};

  final String kind, text;
  final String? item, line;
  final List<MeAnswer> answers;

  String get key => '$kind ${item ?? ''}';

  Map<String, Object?> toJson() => {'kind': kind, 'item': ?item, 'text': text, 'line': ?line, 'answers': [for (final a in answers) a.toJson()]};
}

/// Opens what an answer needs first. [item]: what the question is about.
Future<void> openForAnswer(BuildContext context, String open, String? ask, {String? item}) async {
  switch (open) {
    case 'add_stay':
      await addToTripByHand(context, kind: ItemKind.stay);
    case 'rail':
      await showRailTicket(context, item);
    case 'chat':
      AssistantScreen.ask(context, ask ?? 'Good places to stay near me for tonight');
  }
}

/// The question with its answers; a cross puts it away.
class QuestionBox extends StatefulWidget {
  const QuestionBox({super.key, required this.question, this.bare = false});

  final MeQuestion question;

  /// Inside another card.
  final bool bare;

  @override
  State<QuestionBox> createState() => _QuestionBoxState();
}

class _QuestionBoxState extends State<QuestionBox> {
  String? _answering;

  Future<void> _tap(MeAnswer a) async {
    if (_answering != null) return;
    unawaited(HapticFeedback.selectionClick());
    if (a.open != null) return openForAnswer(context, a.open!, a.ask, item: widget.question.item);
    await _send(a.word);
    if (widget.question.kind == 'ticket' && a.word == 'waiting' && mounted) await showRailTicket(context, widget.question.item); // what works now
  }

  Future<void> _send(String? word) async {
    final messenger = ScaffoldMessenger.maybeOf(context), q = widget.question;
    void tell(String text, FeedbackKind kind, [SnackBarAction? action]) {
      if (messenger != null) AppFeedback.showOn(messenger, text, kind: kind, action: action, haptic: false);
    }

    // Read now: the box is gone when they tap "Why?".
    final over = Navigator.maybeOf(context, rootNavigator: true)?.context, me = MeStore.instance.state.value;
    final shown = {'text': q.text, 'line': ?q.line, 'phase': ?me?.phase.name, 'because': [for (final b in me?.because ?? const <Why>[]) b.toJson()]};
    setState(() => _answering = word ?? '');
    try {
      final did = await MeStore.instance.answer(q, word);
      if (did != null) {
        tell(
          did,
          FeedbackKind.success,
          SnackBarAction(
            label: 'Undo',
            onPressed: () => unawaited(
              MeStore.instance.undo(q).then((_) => tell('As it was before', FeedbackKind.info), onError: (Object e) => tell('$e', FeedbackKind.error)),
            ),
          ),
        );
      } else if (word != null) {
        tell('Noted', FeedbackKind.success);
      } else if (over != null) {
        tell('Put away', FeedbackKind.info, SnackBarAction(label: 'Why?', onPressed: () => unawaited(tellWhy(over, SmartPlace.question, q.key, shown: shown))));
      }
    } catch (e) {
      debugPrint('[me] answer: $e');
      tell('$e', FeedbackKind.error);
    }
    if (mounted) setState(() => _answering = null);
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.question;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.xs, AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: widget.bare ? AppRadii.mdAll : AppRadii.lgAll,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm + 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        q.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                      ),
                      if (q.line != null)
                        Text(
                          q.line!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Not now',
                visualDensity: VisualDensity.compact,
                onPressed: _answering == null ? () => unawaited(_send(null)) : null,
                icon: Icon(Iconsax.close_circle, size: 18, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final a in q.answers)
                ChoiceChip(
                  avatar: switch (a.open) {
                    'add_stay' => Icon(Iconsax.location_add, size: 16, color: AppColors.primary),
                    'chat' => Icon(Iconsax.building, size: 16, color: AppColors.primary),
                    'rail' => Icon(Icons.fact_check_outlined, size: 16, color: AppColors.primary),
                    _ => null,
                  },
                  label: Text(a.label),
                  selected: _answering == a.word,
                  showCheckmark: false,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.sm + 2),
                  onSelected: (_) => unawaited(_tap(a)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The open question by itself, for Home, the trip and the chat. Nothing at all while there is none.
class OpenQuestion extends StatelessWidget {
  const OpenQuestion({super.key, this.padding = EdgeInsets.zero});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => DevSwitch(
    MeStore.flag,
    child: ValueListenableBuilder(
      valueListenable: MeStore.instance.state,
      builder: (context, state, _) {
        final q = state == null ? null : MeQuestion.openIn(state, MeStore.instance.plan);
        return AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
          curve: AppMotion.enter,
          alignment: Alignment.topCenter,
          child: q == null
              ? const SizedBox(width: double.infinity)
              : Padding(padding: padding, child: SwapFade(child: QuestionBox(key: ValueKey(q.key), question: q))),
        );
      },
    ),
  );
}
