// lib/features/dev/console/models_page.dart
//
// Which models answer: how much of Google's free allowance is used today, what each is used for, and our own small ones.
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import 'dev_widgets.dart';

class ModelsPage extends StatelessWidget {
  const ModelsPage({super.key});

  static bool _rests(Json key) => key['cooling'] != null && key['cooling'] != false;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Models',
    load: () => DevApi.instance.get('/models'),
    builder: (context, d, again) {
      final google = d.rows('google')..sort((a, b) => (b.number('used_today') ?? 0).compareTo(a.number('used_today') ?? 0));
      final small = d.rows('small'), machine = d.part('memory'), tasks = d.part('tasks');
      final free = machine.number('memory_free_mb'), all = machine.number('memory_mb');
      return [
        if (google.isNotEmpty)
          SettingsGroup(
            title: 'Google, free allowance of today',
            children: [for (final m in google) _Google(m, resting: m.rows('keys').where(_rests).length)],
          ),
        if (tasks.isNotEmpty)
          SettingsGroup(
            title: 'What for, today',
            children: [
              for (final task in tasks.keys)
                DevRow(
                  icon: null,
                  title: _task(task),
                  subtitle: [
                    for (final m in tasks.part(task).keys)
                      [
                        '${modelName(m)}: ${count(tasks.part(task).part(m).number('calls') ?? 0)}',
                        if ((tasks.part(task).part(m).number('failures') ?? 0) > 0) '${tasks.part(task).part(m)['failures']} failed',
                      ].join(', '),
                  ].join('\n'),
                  lines: 6,
                  onTap: () => showRaw(context, _task(task), tasks.part(task)),
                ),
            ],
          ),
        if (small.isNotEmpty)
          SettingsGroup(
            title: 'Our own computer',
            children: [
              if (free != null && all != null)
                _Used(
                  title: 'Memory',
                  figure: '${((all - free) / 1024).toStringAsFixed(1)} of ${(all / 1024).toStringAsFixed(1)} GB',
                  share: (all - free) / all,
                ),
              for (final m in small)
                DevRow(
                  icon: m.yes('loaded') ? Iconsax.flash_1 : m.yes('ready') ? Iconsax.box_tick : Iconsax.box_remove,
                  color: m.yes('loaded') ? AppColors.success : m.yes('ready') ? null : AppColors.offlineAccent,
                  title: '${m['name']}',
                  subtitle: '${m['does'] ?? ''}\n${m.yes('loaded') ? 'In memory' : m.yes('ready') ? 'Ready, not in memory now' : 'Not on the server'}'
                      '${(m.number('mb') ?? 0) > 0 ? ', ${count(m.number('mb'))} MB' : ''}',
                  lines: 4,
                  onTap: () => showRaw(context, '${m['name']}', m),
                ),
            ],
          ),
      ];
    },
  );

  static String _task(String name) => '${name[0].toUpperCase()}${name.substring(1).replaceAll('_', ' ')}';
}

class _Google extends StatelessWidget {
  const _Google(this.model, {required this.resting});

  final Json model;
  final int resting;

  @override
  Widget build(BuildContext context) {
    final used = model.number('used_today') ?? 0, limit = model.number('limit_per_day') ?? 0, keys = model.rows('keys').length;
    return _Used(
      title: modelName(model.text('name')),
      figure: '${count(used)} of ${count(limit)}',
      share: limit > 0 ? used / limit : 0,
      note: resting == 0
          ? null
          : resting < keys
          ? 'Rests on $resting of $keys keys'
          : 'Rests now, the others answer',
      onTap: () => showRaw(context, '${model['name']}', model),
    );
  }
}

/// A name, how much is used, and the same as a bar.
class _Used extends StatelessWidget {
  const _Used({required this.title, required this.figure, required this.share, this.note, this.onTap});

  final String title, figure;
  final double share;
  final String? note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge)),
              const SizedBox(width: AppSpacing.sm),
              Text(figure, style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Meter(share),
          if (note != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Iconsax.pause_circle, size: 14, color: AppColors.warning),
                const SizedBox(width: 6),
                Expanded(child: Text(note!, style: TextStyle(fontSize: 12, color: AppColors.textSecondary))),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
