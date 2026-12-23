// lib/features/dev/console/errors_page.dart
//
// What went wrong on the server in the last week, the same error once with how often it came.
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import 'dev_widgets.dart';

class ErrorsPage extends StatelessWidget {
  const ErrorsPage({super.key});

  static const _processes = {
    'server': ('Server', Iconsax.cloud),
    'worker': ('Worker', Iconsax.setting_2),
    'clock': ('Clock', Iconsax.timer_1),
  };

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'What went wrong',
    load: () => DevApi.instance.get('/errors'),
    actions: (d) => [
      if (d.rows('errors').isNotEmpty)
        Builder(
          builder: (context) => IconButton(
            tooltip: 'Copy all',
            icon: const Icon(Iconsax.copy, size: 20),
            onPressed: () => copyRaw(context, d.rows('errors'), what: 'All errors are copied'),
          ),
        ),
    ],
    builder: (context, d, again) {
      final errors = d.rows('errors');
      if (errors.isEmpty) {
        return [DevNote(Iconsax.tick_circle, 'Nothing went wrong', 'An error of the server, the worker or the clock stays here for a week.', color: AppColors.success)];
      }
      return [
        SettingsGroup(
          children: [
            for (final e in errors)
              DevRow(
                icon: _processes[e['process']]?.$2 ?? Iconsax.warning_2,
                color: AppColors.warning,
                title: e.text('text') ?? 'An error without words',
                subtitle: [
                  _processes[e['process']]?.$1 ?? '${e['process']}',
                  if ((e.number('times') ?? 1) > 1) '${count(e.number('times'))} times',
                  'last ${ago(e.time('last'))}',
                ].join(' · '),
                onTap: () => showRaw(context, 'Error', e),
              ),
          ],
        ),
        Center(
          child: TextButton.icon(
            icon: const Icon(Iconsax.trash, size: 18),
            label: const Text('Forget all'),
            onPressed: () async {
              if (!await confirmAction(
                context,
                icon: Iconsax.trash,
                title: 'Forget these errors?',
                message: 'The list starts empty. What happens again shows up again.',
                confirmLabel: 'Forget',
                destructive: true,
              )) {
                return;
              }
              try {
                await DevApi.instance.delete('/errors');
              } catch (e) {
                if (context.mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
              }
              await again();
            },
          ),
        ),
      ];
    },
  );
}
