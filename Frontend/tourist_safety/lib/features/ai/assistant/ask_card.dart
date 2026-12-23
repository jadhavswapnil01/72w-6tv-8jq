import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import '../../trips/trip_editor.dart';
import '../../trips/trip_plan.dart';
import 'chat_actions.dart' show screenRoute;
import 'chat_cards.dart' show CardChanged;

/// One question from Saarthi with two to four buttons: share the ticket, add it in the trip editor (filled with what
/// Saarthi knows), open a screen, or answer. The chosen one stays marked and the others fade.
class AskCard extends StatefulWidget {
  const AskCard({super.key, required this.card, required this.onChanged, this.onReply});

  final Map<String, Object?> card;
  final CardChanged onChanged;

  /// Sends a message as the traveller's own; without it (nowhere to answer) such options are not shown.
  final ValueChanged<String>? onReply;

  @override
  State<AskCard> createState() => _AskCardState();
}

class _AskCardState extends State<AskCard> {
  bool _busy = false;

  Map<String, Object?> get _card => widget.card;
  int? get _chosen => (_card['chosen'] as num?)?.toInt();

  Future<void> _tap(int i, Map<String, Object?> option) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    final label = '${option['label'] ?? ''}';
    final params = (option['params'] as Map?)?.cast<String, Object?>() ?? const <String, Object?>{};
    void mark({String? summary}) => widget.onChanged({..._card, 'chosen': i}, summary: summary);
    setState(() => _busy = true);
    try {
      switch (option['do']) {
        case 'reply':
          mark();
          widget.onReply?.call(label);
        case 'share_ticket':
          mark();
          await context.push(Routes.tripImport);
        case 'add_trip_item':
          final added = await addToTripByHand(context, seed: tripItemFrom(params));
          if (added == null || !mounted) return;
          mark();
          // What Saarthi asked for is there now: the answer goes on from it.
          final when = whenText(added.start);
          widget.onReply?.call('I added it to my trip: ${added.label}${when.isEmpty ? '' : ', $when'}.');
        case 'open_screen':
          final route = await screenRoute('${params['screen']}', city: params['city'] as String?);
          if (route == null || !mounted) return;
          mark();
          Routes.tabs.contains(route) ? context.go(route) : await context.push(route);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static IconData _icon(Object? what) => switch (what) {
    'share_ticket' => Iconsax.document_upload,
    'add_trip_item' => Iconsax.edit_2,
    'open_screen' => Iconsax.arrow_right_1,
    _ => Iconsax.message_text_1,
  };

  @override
  Widget build(BuildContext context) {
    final options = [
      for (final (i, o) in ((_card['options'] as List?) ?? const []).whereType<Map>().indexed)
        if (o['do'] != 'reply' || widget.onReply != null) (i, o.cast<String, Object?>()),
    ];
    if (options.isEmpty) return const SizedBox.shrink();
    final chosen = _chosen;
    // An answer in words has moved the chat on; a screen that was opened can still be swapped for another way.
    final settled = chosen != null && options.any((o) => o.$1 == chosen && o.$2['do'] == 'reply');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: chosen == null ? AppColors.primary.withValues(alpha: 0.35) : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${_card['question'] ?? ''}',
            style: TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          for (final (i, o) in options)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: _Option(
                label: '${o['label'] ?? ''}',
                icon: _icon(o['do']),
                chosen: chosen == i,
                faded: chosen != null && chosen != i,
                onTap: _busy || settled ? null : () => unawaited(_tap(i, o)),
              ),
            ),
        ],
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({required this.label, required this.icon, required this.chosen, required this.faded, required this.onTap});

  final String label;
  final IconData icon;
  final bool chosen;
  final bool faded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: chosen,
    child: AnimatedOpacity(
      duration: AppMotion.medium,
      opacity: faded ? 0.45 : 1,
      child: Material(
        color: AppColors.primary.withValues(alpha: chosen ? 0.16 : 0.08),
        borderRadius: AppRadii.mdAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: AppColors.primary),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                  ),
                  if (chosen) Icon(Iconsax.tick_circle, size: 18, color: AppColors.primary),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The trip editor's first values from what Saarthi knows ("train, Kanyakumari to Ernakulam, 24 December").
TripItem tripItemFrom(Map<String, Object?> p) {
  String? text(String key) {
    final v = '${p[key] ?? ''}'.trim();
    return v.isEmpty ? null : v;
  }

  TripSpot? spot(String key, {String? city}) => text(key) == null ? null : TripSpot(name: text(key)!, city: city);
  // Words instead of a date ("tomorrow evening") are left for the traveller to pick.
  String? time(String key) => tripTime(text(key)) == null ? null : text(key);

  final travels = text('from') != null || text('to') != null || text('mode') != null;
  final kind = text('kind') == null ? (travels ? ItemKind.travel : ItemKind.visit) : ItemKind.parse(text('kind'));
  final travel = kind == ItemKind.travel;
  return TripItem(
    id: '',
    kind: kind,
    mode: travel ? TravelMode.parse(text('mode') ?? 'train') : null,
    from: travel ? spot('from') : null,
    to: travel ? (spot('to') ?? spot('city')) : null,
    place: travel ? null : (spot('place', city: text('city')) ?? spot('city')),
    start: time('start'),
    end: time('end'),
    number: text('number'),
  );
}
