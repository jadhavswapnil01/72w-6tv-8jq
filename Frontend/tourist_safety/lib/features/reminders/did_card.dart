import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/permissions/permission_orchestrator.dart';
import '../../core/permissions/system_permissions.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show CardChanged;
import 'did_reminders.dart';
import 'place_reminders.dart';
import 'reminders_screen.dart';
import 'time_reminders.dart';

const _green = Color(0xFF0E9F6E);
const _amber = Color(0xFFF59E0B);

/// A reminder Saarthi has just set because the traveller asked: what, where or when, and Undo. It reads the reminder
/// itself, so the card is right when the chat is opened again days later.
class DidCard extends StatefulWidget {
  const DidCard({super.key, required this.card, required this.onChanged});

  final Map<String, Object?> card;
  final CardChanged onChanged;

  @override
  State<DidCard> createState() => _DidCardState();
}

class _DidCardState extends State<DidCard> {
  final _did = DidReminders.instance;
  bool _busy = false;

  Map<String, Object?> get card => widget.card;
  bool get _isPlace => card['kind'] == 'place_reminder';
  String get _uid => DidReminders.uidOf(card);
  String get _note => '${card['note'] ?? ''}';

  @override
  void initState() {
    super.initState();
    unawaited(_did.load());
    unawaited(PlaceReminders.instance.load());
    unawaited(TimeReminders.instance.load());
  }

  Future<void> _do(Future<void> Function() work, String state, String told) async {
    HapticFeedback.selectionClick();
    setState(() => _busy = true);
    try {
      await work();
      widget.onChanged({...card, 'state': state}, summary: told);
    } catch (e) {
      debugPrint('[reminders] card: $e');
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('That did not work. Try again.')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _undo() => _do(() => _did.undo(card), 'undone', 'The traveller removed the reminder "$_note".');

  void _again() => _do(() => _did.carryOut(card, again: true), 'set', 'The traveller set the reminder "$_note" again.');

  Future<void> _allowAlways() async {
    try {
      await permissions.fix(Feature.guardian, Need.backgroundLocation);
    } catch (e) {
      debugPrint('[reminders] background location: $e');
    }
    await PlaceReminders.instance.rewatch();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_did.ids, _did.failed, PlaceReminders.instance.state, TimeReminders.instance.state]),
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final id = _did.ids.value[_uid];
    final problem = _did.failed.value[_uid];
    final place = PlaceReminders.instance.state.value.reminders.where((r) => r.id == id).firstOrNull;
    final time = TimeReminders.instance.state.value.where((r) => r.id == id).firstOrNull;
    final set = place != null || time != null;
    final undone = card['state'] == 'undone' && !set;
    final at = time?.at ?? DateTime.tryParse('${card['at'] ?? ''}')?.toLocal();
    final now = DateTime.now();
    final rang = !_isPlace && at != null && at.isBefore(now) && !undone && problem == null;

    final (IconData icon, Color color, String title) = switch ((set, problem, undone, rang)) {
      (true, _, _, _) => (Iconsax.tick_circle, _green, 'Reminder set'),
      (_, final String _, _, _) => (Iconsax.warning_2, _amber, 'Not set'),
      (_, _, true, _) => (Iconsax.close_circle, AppColors.textSecondary, 'Reminder removed'),
      (_, _, _, true) => (Iconsax.notification_status, AppColors.textSecondary, 'Reminded you'),
      _ when id == null => (Iconsax.clock, AppColors.primary, 'Setting it'),
      _ => (Iconsax.notification_status, AppColors.textSecondary, 'Done'),
    };
    final where = place?.place ?? '${card['place'] ?? ''}';
    final line = _isPlace
        ? switch ('${card['reach']}') {
            'city' => 'When you enter $where',
            'area' => 'Within 1 km of $where',
            _ => 'When you reach $where',
          }
        : at == null
        ? ''
        : reminderWords(at, now);

    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: set ? _green.withValues(alpha: 0.45) : AppColors.border),
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: set ? () => showReminderSheet(context, editing: place, editingTime: time) : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.xs, AppSpacing.md),
                child: Row(
                  children: [
                    IconDisc(icon, color: color, size: 40),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            _note,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: undone ? AppColors.textSecondary : AppColors.textPrimary,
                              decoration: undone ? TextDecoration.lineThrough : null,
                            ),
                          ),
                          if (line.isNotEmpty || problem != null) ...[
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Icon(
                                  problem != null ? Iconsax.info_circle : (_isPlace ? Iconsax.location : Iconsax.clock),
                                  size: 13,
                                  color: AppColors.textSecondary,
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Expanded(
                                  child: Text(
                                    problem ?? '${line[0].toUpperCase()}${line.substring(1)}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (_busy || (id == null && problem == null && !undone && !rang))
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
                        child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    else if (set)
                      TextButton(onPressed: _undo, child: const Text('Undo'))
                    else if (problem != null)
                      TextButton(onPressed: () => context.push(Routes.reminders), child: const Text('Open'))
                    else if (!rang)
                      TextButton(onPressed: _again, child: const Text('Set again')),
                  ],
                ),
              ),
            ),
            if (place != null && !PlaceReminders.instance.state.value.permitted)
              Container(
                color: _amber.withValues(alpha: 0.12),
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, 2, AppSpacing.xs, 2),
                child: Row(
                  children: [
                    const Icon(Iconsax.warning_2, size: 16, color: _amber),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'Works only with location allowed all the time',
                        style: TextStyle(fontSize: 12.5, color: AppColors.textPrimary),
                      ),
                    ),
                    TextButton(onPressed: _allowAlways, child: const Text('Allow')),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
