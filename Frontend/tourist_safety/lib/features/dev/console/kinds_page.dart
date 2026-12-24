// lib/features/dev/console/kinds_page.dart
//
// Kinds of travellers the server found in what many people like (server intel/me/kinds.py). Each waits for a yes; until then nobody
// starts from it.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ui/motion.dart';
import '../../ai/assistant/chat_cards.dart' show cardIcon;
import 'dev_widgets.dart';

class KindsPage extends StatefulWidget {
  const KindsPage({super.key, this.load});

  /// For drawings.
  @visibleForTesting
  final Future<Json> Function()? load;

  @override
  State<KindsPage> createState() => _KindsPageState();
}

class _KindsPageState extends State<KindsPage> {
  int? _busy;

  Future<void> _answer(Json kind, String state, Future<void> Function() again, {String? name}) async {
    unawaited(HapticFeedback.lightImpact());
    setState(() => _busy = kind.number('id')?.toInt());
    try {
      await DevApi.instance.post('/kinds/${kind['id']}', {'state': state, 'name': ?name});
      await again();
    } catch (e) {
      if (mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
    }
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _use(Json kind, Future<void> Function() again) async {
    final name = await showTextCard(context, title: 'What is this kind called?', initial: kind.text('name') ?? '', maxLength: 120, action: 'Use it');
    if (name != null && mounted) await _answer(kind, 'used', again, name: name);
  }

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Kinds of travellers',
    load: widget.load ?? () => DevApi.instance.get('/kinds'),
    builder: (context, d, again) {
      final kinds = d.rows('kinds'), people = d.number('people') ?? 0, needed = d.number('needed') ?? 200;
      return [
        SettingsGroup(
          title: 'Enough to compare?',
          children: [
            Used(
              title: 'People with ${d.number('signs') ?? 20} things they did',
              figure: '${count(people)} of ${count(needed)}',
              share: (people / needed).clamp(0, 1).toDouble(),
            ),
          ],
        ),
        if (kinds.isEmpty)
          DevNote(
            Iconsax.people,
            people < needed ? 'Too few to compare yet' : 'No kind stands out',
            'Once a week people with like tastes are put together, never fewer than 15. A kind is used only after your yes.',
          ),
        for (final (i, k) in kinds.indexed)
          Entrance(
            key: ValueKey(k['id']),
            order: i,
            child: _Kind(kind: k, busy: _busy == k.number('id')?.toInt(), onUse: () => _use(k, again), onNo: () => _answer(k, 'refused', again)),
          ),
      ];
    },
  );
}

class _Kind extends StatelessWidget {
  const _Kind({required this.kind, required this.busy, required this.onUse, required this.onNo});

  final Json kind;
  final bool busy;
  final VoidCallback onUse, onNo;

  @override
  Widget build(BuildContext context) {
    final state = kind.text('state'), scheme = Theme.of(context).colorScheme;
    final (icon, color, word) = switch (state) {
      'used' => (Iconsax.tick_circle, AppColors.success, 'In use'),
      'refused' => (Iconsax.close_circle, AppColors.offlineAccent, 'Not used'),
      _ => (Iconsax.message_question, AppColors.warning, 'Waits for you'),
    };
    return DevCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            kind.text('name') ?? 'A kind',
            style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  '$word  ·  ${count(kind.number('people') ?? 0)} people  ·  ${ago(kind.time('at'))}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final l in kind.rows('likes'))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: scheme.surface, borderRadius: AppRadii.pillAll),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(cardIcon(l['icon']), size: 15, color: AppColors.primary),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          l.text('title') ?? '',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SegmentMeter(value: (l.number('value') ?? 0).abs().toDouble(), segments: 4),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              if (state != 'refused')
                Expanded(
                  child: OutlinedButton(onPressed: busy ? null : onNo, child: Text(state == 'used' ? 'Stop using it' : 'No')),
                ),
              if (state == 'proposed') const SizedBox(width: AppSpacing.md),
              if (state != 'used')
                Expanded(
                  child: FilledButton(onPressed: busy ? null : onUse, child: const Text('Use it')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
