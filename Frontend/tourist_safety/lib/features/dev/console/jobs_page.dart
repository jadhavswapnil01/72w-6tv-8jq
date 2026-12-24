// lib/features/dev/console/jobs_page.dart
//
// What the server does by itself: when each job runs, how the last runs went; pause it, run it now, give it other times.
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import 'dev_widgets.dart';

const _bad = {'failed', 'lost', 'dropped'}, _open = {'asked', 'waiting', 'running'};

String? _state(Json job) => job.yes('enabled') ? job.part('last').text('state') : 'off';

/// "every 3 min", "daily at 02:17", "at :07 and :37".
String rhythm(num? everyS, String? at) {
  if (everyS != null) {
    return switch (everyS) {
      60 => 'every minute',
      3600 => 'every hour',
      86400 => 'every day',
      < 3600 => 'every ${everyS ~/ 60} min',
      _ => 'every ${everyS ~/ 3600} h',
    };
  }
  final parts = (at ?? '').split(',');
  final times = parts.length < 2 ? parts.join() : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
  return parts.first.startsWith(':') ? 'at $times' : 'daily at $times';
}

class JobsPage extends StatelessWidget {
  const JobsPage({super.key});

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Jobs',
    load: () => DevApi.instance.get('/jobs'),
    builder: (context, d, again) {
      final jobs = d.rows('jobs');
      bool bad(Json j) => j.yes('enabled') && _bad.contains(j.part('last')['state']);
      Widget row(Json j) {
        final last = j.part('last');
        final times = rhythm(j.number('every_s'), j.text('at'));
        return DevRow(
          icon: null,
          leading: StateMark(_state(j)),
          title: '${j['title']}',
          subtitle: [
            if (!j.yes('enabled'))
              'Off'
            else
              '${times[0].toUpperCase()}${times.substring(1)}${j.time('next_at') == null ? '' : ' · next ${coming(j.time('next_at'))}'}',
            if (last.text('note') case final note?) '${ago(last.time('at'))}: $note',
          ].join('\n'),
          lines: 3,
          onTap: () async {
            await context.push(Routes.devJob('${j['name']}'));
            await again();
          },
        );
      }

      final groups = {
        'Need a look': jobs.where(bad),
        'Somebody waits for these': jobs.where((j) => !bad(j) && j.yes('enabled') && j.yes('urgent')),
        'By themselves': jobs.where((j) => !bad(j) && j.yes('enabled') && !j.yes('urgent')),
        'Switched off': jobs.where((j) => !j.yes('enabled')),
      };
      return [
        for (final MapEntry(:key, :value) in groups.entries)
          if (value.isNotEmpty) SettingsGroup(title: key, children: [for (final j in value) row(j)]),
      ];
    },
  );
}

class JobPage extends StatelessWidget {
  const JobPage(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Job',
    load: () => DevApi.instance.get('/jobs/$name'),
    busy: (d) => _open.contains(d.part('job').part('last')['state']),
    builder: (context, d, again) {
      final job = d.part('job'), last = job.part('last'), runs = d.rows('runs');
      final on = job.yes('enabled'), busy = _open.contains(last['state']);
      final times = rhythm(job.number('every_s'), job.text('at'));

      Future<void> change(Json body, String said) async {
        HapticFeedback.selectionClick();
        try {
          await DevApi.instance.post('/jobs/$name', body);
          if (context.mounted) AppFeedback.show(context, said, kind: FeedbackKind.success);
        } catch (e) {
          if (context.mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
        }
        await again();
      }

      return [
        DevCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StateMark(_state(job), size: 48),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${job['title']}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text(StateMark.look(_state(job)).$3, style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Text('${job['about']}', style: TextStyle(height: 1.4, color: AppColors.textPrimary)),
              const SizedBox(height: AppSpacing.lg),
              GlanceGrid([
                Glance(Iconsax.timer_1, 'Runs', times),
                Glance(Iconsax.arrow_right_1, 'Next', !on ? 'not by itself' : job.time('next_at') == null ? 'not planned yet' : coming(job.time('next_at'))),
                Glance(Iconsax.clock, 'Last', last.isEmpty ? 'not yet' : '${ago(last.time('at'))}${last.number('took_s') == null ? '' : ', took ${seconds(last.number('took_s'))}'}'),
                Glance(
                  Iconsax.chart_2,
                  'In the last day',
                  '${count(job.number('runs_today'))} runs${(job.number('failed_today') ?? 0) > 0 ? ', ${job['failed_today']} failed' : ''}',
                  color: (job.number('failed_today') ?? 0) > 0 ? AppColors.warning : null,
                ),
              ]),
            ],
          ),
        ),
        SettingsGroup(
          children: [
            SwitchListTile(
              secondary: SettingsIcon(on ? Iconsax.play_circle : Iconsax.pause_circle),
              title: const Text('Runs by itself'),
              subtitle: Text(on ? 'Until you switch it off' : job.text('off') ?? 'Only when you start it'),
              value: on,
              onChanged: (v) async {
                if (!v &&
                    !await confirmAction(
                      context,
                      icon: Iconsax.pause_circle,
                      title: 'Switch off ${'${job['title']}'.toLowerCase()}?',
                      message: '${job.text('off') ?? 'It runs only when you start it.'} It stays off until you switch it on again.',
                      confirmLabel: 'Switch off',
                      destructive: job.yes('urgent'),
                    )) {
                  return;
                }
                await change({'enabled': v}, v ? 'It runs by itself again' : 'Switched off');
              },
            ),
            DevRow(
              icon: Iconsax.timer_1,
              title: 'Other times',
              subtitle: job.yes('own_times')
                  ? 'Yours: $times. Usual: ${rhythm(job.part('usual').number('every_s'), job.part('usual').text('at'))}'
                  : 'The usual ones: $times',
              onTap: () async {
                final picked = await showQuickCard<Json>(context, builder: (context) => _Times(job: job));
                if (picked != null) await change(picked, 'New times from now on');
              },
            ),
            DevRow(
              icon: Iconsax.flash_1,
              title: busy ? 'Under way' : 'Run now',
              subtitle: busy ? StateMark.look('${last['state']}').$3 : 'Starts within 20 seconds, also while it is off',
              trailing: busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4)) : null,
              onTap: busy
                  ? null
                  : () async {
                      HapticFeedback.selectionClick();
                      try {
                        await DevApi.instance.post('/jobs/$name/run');
                      } catch (e) {
                        if (context.mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
                      }
                      await again();
                    },
            ),
          ],
        ),
        if (runs.isNotEmpty)
          SettingsGroup(
            title: 'Last runs',
            children: [
              for (final r in runs)
                ListTile(
                  leading: StateMark(r.text('state'), size: 32),
                  title: Text(clock(r.time('at'))),
                  subtitle: Text(r.text('note') ?? StateMark.look(r.text('state')).$3, maxLines: 3, overflow: TextOverflow.ellipsis),
                  trailing: Text(seconds(r.number('took_s')), style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  onTap: () => showRaw(context, '${job['title']}, ${clock(r.time('at'))}', r),
                ),
            ],
          ),
      ];
    },
  );
}

/// Every so often, once a day, or back to the usual times.
class _Times extends StatelessWidget {
  const _Times({required this.job});

  final Json job;

  static const _every = [60, 180, 300, 600, 900, 1200, 1800, 3600, 7200, 10800, 21600, 43200, 86400];

  @override
  Widget build(BuildContext context) {
    final usual = job.part('usual');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('When does it run?', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.md),
        Text('Every', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final s in _every)
              if (s <= 900 || !job.yes('urgent'))
                ChoiceChip(
                  label: Text(s < 3600 ? '${s ~/ 60} min' : '${s ~/ 3600} h'),
                  selected: job.number('every_s') == s,
                  onSelected: (_) => Navigator.pop(context, <String, Object?>{'every_s': s}),
                ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        // What somebody waits for keeps a rhythm: it goes on by it even while the timetable cannot be read.
        if (!job.yes('urgent'))
          DevRow(
            flush: true,
            icon: Iconsax.calendar_1,
            title: 'Once a day',
            subtitle: 'At a time you pick, India time',
            onTap: () async {
              final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 3, minute: 0));
              if (t == null || !context.mounted) return;
              String two(int n) => '$n'.padLeft(2, '0');
              Navigator.pop(context, <String, Object?>{'at': '${two(t.hour)}:${two(t.minute)}'});
            },
          ),
        if (job.yes('own_times'))
          DevRow(
            flush: true,
            icon: Iconsax.undo,
            title: 'Back to the usual',
            subtitle: rhythm(usual.number('every_s'), usual.text('at')),
            onTap: () => Navigator.pop(context, const <String, Object?>{'usual': true}),
          ),
      ],
    );
  }
}
