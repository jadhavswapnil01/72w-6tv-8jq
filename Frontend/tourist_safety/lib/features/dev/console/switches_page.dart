// lib/features/dev/console/switches_page.dart
//
// What is not finished yet, and who has it: nobody, the developers, or everyone.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../dev_access.dart';
import 'dev_widgets.dart';

class SwitchesPage extends StatelessWidget {
  const SwitchesPage({super.key});

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Switches',
    load: () => DevApi.instance.get('/switches'),
    builder: (context, d, again) {
      final all = d.rows('switches');
      if (all.isEmpty)
        return const [DevNote(Iconsax.tick_circle, 'All of it is for everyone', 'What is not finished yet appears here.')];
      return [
        for (final s in all) _Switch(s, key: ValueKey(s['name']), again: again),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          child: Text(
            'The server follows at once. Other phones hear of it at their next start.',
            style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
          ),
        ),
      ];
    },
  );
}

class _Switch extends StatefulWidget {
  const _Switch(this.data, {super.key, required this.again});

  final Json data;
  final Future<void> Function() again;

  @override
  State<_Switch> createState() => _SwitchState();
}

class _SwitchState extends State<_Switch> {
  static const _said = {
    'nobody': (Iconsax.pause_circle, 'Off for everyone'),
    'developers': (Iconsax.code, 'Only for developers'),
    'everyone': (Iconsax.people, 'For everyone'),
  };

  /// Chosen here and not yet taken by the server.
  String? _wanted;

  Future<void> _choose(String who) async {
    final title = '${widget.data['title']}';
    if (who == 'everyone' &&
        !await confirmAction(
          context,
          icon: Iconsax.people,
          title: 'Switch it on for everyone?',
          message: '"$title" is not finished yet. Every traveller gets it. You can switch it back here at any time.',
          confirmLabel: 'For everyone',
        )) {
      return;
    }
    if (!mounted) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _wanted = who);
    try {
      await DevApi.instance.post('/switches/${widget.data['name']}', {'who': who});
      await DevAccess.instance.refresh(now: true);
      await widget.again();
    } catch (e) {
      if (mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
    } finally {
      if (mounted) setState(() => _wanted = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.data, who = _wanted ?? '${s['who']}';
    final (icon, said) = _said[who] ?? _said['nobody']!;
    final since = s.time('changed_at'), lacks = s.text('lacks');
    return DevCard(
      gap: AppSpacing.lg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconDisc(
                icon,
                color: who == 'nobody'
                    ? AppColors.offlineAccent
                    : who == 'everyone'
                    ? AppColors.success
                    : null,
                size: 44,
                iconSize: 22,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${s['title']}', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      _wanted == null && since != null ? '$said, since ${clock(since)}' : said,
                      style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text('${s['about']}', style: TextStyle(height: 1.4, color: AppColors.textPrimary)),
          if (lacks != null) ...[
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Icon(Iconsax.box_remove, size: 18, color: AppColors.warning),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    lacks,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'nobody', label: Text('Nobody')),
                ButtonSegment(value: 'developers', label: Text('Developers')),
                ButtonSegment(value: 'everyone', label: Text('Everyone')),
              ],
              selected: {who},
              onSelectionChanged: _wanted != null ? null : (to) => _choose(to.first),
            ),
          ),
        ],
      ),
    );
  }
}
