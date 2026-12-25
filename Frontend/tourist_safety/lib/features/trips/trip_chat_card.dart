import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show CardChanged;
import 'trip_api.dart';
import 'trip_plan.dart';
import 'trip_preview_screen.dart';

/// Saarthi's proposed change to the trip, in chat: what would be added, changed or removed, with
/// "Review" (every row, each can be left out) and "Keep" (all of it, with Undo). Nothing changes
/// until the traveller taps one of them.
class TripChangeCard extends StatefulWidget {
  const TripChangeCard({super.key, required this.card, required this.onChanged});

  final Map<String, Object?> card;
  final CardChanged onChanged;

  @override
  State<TripChangeCard> createState() => _TripChangeCardState();
}

class _TripChangeCardState extends State<TripChangeCard> {
  bool _busy = false;

  Map<String, Object?> get card => widget.card;

  String get _state => '${card['state'] ?? ''}';

  TripPreview _preview() {
    final notes = [
      for (final n in (card['notes'] as List? ?? const []).whereType<Map>())
        TripSuggestion(item: 'trip', kind: 'note', icon: '${n['icon'] ?? 'info'}', title: '${n['text'] ?? ''}', line: '', warn: true),
    ];
    return TripPreview.fromJson({
      'plan': card['plan'],
      'base_rev': card['base_rev'],
      'changes': card['changes'],
    }).withSuggestions(notes);
  }

  void _mark(String state, {int? rev, String? summary}) =>
      widget.onChanged({...card, 'state': state, 'kept_rev': ?rev}, summary: summary);

  Future<void> _review() async {
    final out = await Navigator.of(context).push<PreviewOutcome>(
      MaterialPageRoute(
        builder: (_) => TripPreviewScreen(preview: _preview(), title: 'Saarthi suggests', from: '${card['title'] ?? ''}'),
      ),
    );
    if (out is PreviewKept && mounted) {
      _mark('kept', rev: out.view.plan.rev, summary: 'The traveller kept the trip change "${card['title']}".');
    }
  }

  Future<void> _keepAll() async {
    final p = _preview();
    setState(() => _busy = true);
    final api = TripApi.instance;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final current = await api.get();
      final before = current.plan;
      final saved = await api.save(applyChanges(before, p.plan, p.real), rev: before.rev);
      if (!mounted) return;
      _mark('kept', rev: saved.plan.rev, summary: 'The traveller kept the trip change "${card['title']}".');
      messenger?.showSnackBar(
        SnackBar(
          persist: MediaQuery.accessibleNavigationOf(context),
          content: Text(saved.missing.isEmpty ? 'Kept in your trip' : 'Kept. Not on the map yet: ${saved.missing.join(', ')}'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              try {
                await api.save(before, rev: saved.plan.rev);
                _mark('undone', summary: 'The traveller undid the trip change "${card['title']}".');
              } catch (_) {
                messenger.showSnackBar(const SnackBar(content: Text('Could not undo. Your trip changed again since.')));
              }
            },
          ),
        ),
      );
    } on TripConflict {
      messenger?.showSnackBar(const SnackBar(content: Text('Your trip changed at the same moment. Tap Keep again.')));
    } catch (_) {
      messenger?.showSnackBar(const SnackBar(content: Text('Could not save. Check the internet and try again.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _preview();
    final rows = p.real;
    final kept = _state == 'kept';
    final undone = _state == 'undone';
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: kept ? const Color(0xFF0E9F6E).withValues(alpha: 0.5) : AppColors.border),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconDisc(Iconsax.routing_2, size: 36),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${card['title'] ?? 'A change to your trip'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    Text(
                      rows.length == 1 ? '1 change to your trip' : '${rows.length} changes to your trip',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final c in rows.take(3))
            Padding(padding: const EdgeInsets.only(bottom: AppSpacing.xs), child: ChangeRow(change: c, dense: true)),
          if (rows.length > 3)
            Text('and ${rows.length - 3} more', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          for (final s in p.suggestions)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: PointLine(icon: Iconsax.warning_2, text: s.title, color: AppColors.warningText),
            ),
          const SizedBox(height: AppSpacing.sm),
          if (kept || undone)
            Row(
              children: [
                Icon(
                  kept ? Iconsax.tick_circle : Iconsax.undo,
                  size: 18,
                  color: kept ? const Color(0xFF0E9F6E) : AppColors.textSecondary,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    kept ? 'Kept in your trip' : 'Undone',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                ),
                TextButton(onPressed: () => context.go(Routes.trip), child: const Text('Open trip')),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _review,
                    icon: const Icon(Iconsax.eye, size: 16),
                    label: const Text('Review'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy || rows.isEmpty ? null : _keepAll,
                    icon: _busy
                        ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Iconsax.tick_circle, size: 16),
                    label: const Text('Keep'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
