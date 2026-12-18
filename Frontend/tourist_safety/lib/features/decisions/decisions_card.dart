import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_layout.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../ai/assistant/chat_v2_api.dart';
import 'decisions.dart';

/// Home: what Saarthi wants to change (two buttons, and when it acts without an answer), and what it
/// changed lately (with Undo). Nothing at all when there is neither.
class DecisionsCard extends StatefulWidget {
  const DecisionsCard({super.key});

  @override
  State<DecisionsCard> createState() => _DecisionsCardState();
}

class _DecisionsCardState extends State<DecisionsCard> {
  static const _showDoneFor = Duration(hours: 12);
  late final AppLifecycleListener _life;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    Decisions.instance.listen();
    unawaited(Decisions.instance.refresh());
    _life = AppLifecycleListener(onResume: () => unawaited(Decisions.instance.refresh()));
    // "in 12 min" stays true, and a question past its time goes away once Saarthi acted.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      final list = Decisions.instance.items.value;
      if (list.any((d) => d.waiting && d.deadline.isBefore(DateTime.now()))) {
        unawaited(Decisions.instance.refresh());
      } else if (list.any((d) => d.waiting) && mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _life.dispose();
    _tick?.cancel();
    super.dispose();
  }

  List<Decision> _shown(List<Decision> all) {
    final now = DateTime.now();
    return [
      ...all.where((d) => d.waiting),
      ...all
          .where((d) =>
              (d.state == 'done' || d.state == 'failed') &&
              d.decidedAt != null &&
              now.difference(d.decidedAt!) < _showDoneFor)
          .take(2),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Decision>>(
      valueListenable: Decisions.instance.items,
      builder: (context, all, _) {
        final shown = _shown(all);
        return AnimatedSize(
          duration: AppLayout.motion(context, AppMotion.medium),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: shown.isEmpty
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.lg),
                  child: DecisionsPanel(decisions: shown),
                ),
        );
      },
    );
  }
}

/// The card itself, apart from loading, so it can be drawn from any list.
class DecisionsPanel extends StatelessWidget {
  const DecisionsPanel({super.key, required this.decisions});

  final List<Decision> decisions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final asking = decisions.any((d) => d.waiting);
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(
          color: asking ? AppColors.primary.withValues(alpha: 0.45) : scheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xs),
            child: Row(
              children: [
                Icon(asking ? Iconsax.message_question : Iconsax.tick_circle, size: 15, color: AppColors.primary),
                const SizedBox(width: AppSpacing.xs),
                Text(
                  asking ? 'SAARTHI ASKS' : 'SAARTHI CHANGED',
                  style: TextStyle(fontSize: 10.5, letterSpacing: 0.6, fontWeight: FontWeight.w700, color: AppColors.primary),
                ),
              ],
            ),
          ),
          for (final (i, d) in decisions.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 64, color: scheme.outlineVariant.withValues(alpha: 0.4)),
            d.waiting ? _Question(key: ValueKey('q-${d.id}'), d: d) : _Done(key: ValueKey('d-${d.id}'), d: d),
          ],
          const SizedBox(height: AppSpacing.xs),
        ],
      ),
    );
  }
}

String _clock(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// "in 25 min" or "at 9:30 AM".
String whenText(DateTime deadline, {DateTime? now}) {
  final mins = deadline.difference(now ?? DateTime.now()).inMinutes;
  if (mins <= 1) return 'now';
  if (mins < 90) return 'in $mins min';
  return 'at ${_clock(deadline)}';
}

void _say(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
}

class _Question extends StatefulWidget {
  const _Question({super.key, required this.d});

  final Decision d;

  @override
  State<_Question> createState() => _QuestionState();
}

class _QuestionState extends State<_Question> {
  bool? _busy; // the answer being sent

  Future<void> _answer(bool yes) async {
    if (_busy != null) return;
    setState(() => _busy = yes);
    try {
      final d = await Decisions.instance.answer(widget.d.id, yes: yes);
      if (mounted && d.state == 'failed' && d.result != null) _say(context, d.result!);
    } on ChatV2Exception catch (e) {
      if (mounted) _say(context, e.message);
    } catch (_) {
      if (mounted) _say(context, 'No connection. Your answer was not sent.');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final when = whenText(d.deadline);
    final fallback = d.doesItAlone ? '${d.yes} $when if you do not answer' : 'Kept as it is $when if you do not answer';
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm + 2, AppSpacing.md, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconDisc(cardIcon(d.icon), color: AppColors.primary, size: 36),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w600),
                    ),
                    if (d.line.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        d.line,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, height: 1.3, color: AppColors.textSecondary),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      children: [
                        Icon(Iconsax.timer_1, size: 13, color: AppColors.textSecondary),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            fallback,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Padding(
            padding: const EdgeInsets.only(left: 36 + AppSpacing.md),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: _busy == null ? () => _answer(true) : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: _busy == true ? const _Spinner() : Text(d.yes, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy == null ? () => _answer(false) : null,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: AppColors.primary.withValues(alpha: 0.45)),
                    ),
                    child: _busy == false ? const _Spinner() : Text(d.no, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2));
}

class _Done extends StatefulWidget {
  const _Done({super.key, required this.d});

  final Decision d;

  @override
  State<_Done> createState() => _DoneState();
}

class _DoneState extends State<_Done> {
  bool _busy = false;

  Future<void> _undo() async {
    setState(() => _busy = true);
    try {
      final d = await Decisions.instance.undo(widget.d.id);
      if (mounted) _say(context, d.result ?? 'Undone');
    } on ChatV2Exception catch (e) {
      if (mounted) _say(context, e.message);
    } catch (_) {
      if (mounted) _say(context, 'No connection. Nothing was undone.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final ok = d.state == 'done';
    final at = d.decidedAt == null ? '' : ' at ${_clock(d.decidedAt!)}';
    final who = d.by == 'auto' ? 'No answer, done$at' : 'You chose ${d.yes}$at';
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm + 2, AppSpacing.sm, AppSpacing.sm + 2),
      child: Row(
        children: [
          IconDisc(
            ok ? Iconsax.tick_circle : Iconsax.info_circle,
            color: ok ? AppColors.successText : AppColors.warningText,
            size: 36,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.result ?? d.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  who,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          if (d.canUndo)
            TextButton.icon(
              onPressed: _busy ? null : _undo,
              icon: _busy ? const _Spinner() : const Icon(Iconsax.undo, size: 16),
              label: const Text('Undo'),
            ),
        ],
      ),
    );
  }
}
