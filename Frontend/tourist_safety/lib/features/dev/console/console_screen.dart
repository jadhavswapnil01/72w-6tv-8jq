// lib/features/dev/console/console_screen.dart
//
// The developer section's first page: is everything well, today in a few numbers, and where to look closer.
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../me/me_store.dart';
import 'dev_widgets.dart';
import 'kinds_page.dart';
import 'risk_page.dart';
import 'trip_plans_page.dart';
import 'understanding_page.dart';

class ConsoleScreen extends StatelessWidget {
  const ConsoleScreen({super.key});

  static const _parts = {
    'accounts': ('Accounts', Iconsax.profile_2user),
    'knowledge': ('Guides', Iconsax.book_1),
    'memory': ('Store', Iconsax.box_1),
    'clock': ('Clock', Iconsax.timer_1),
    'worker': ('Worker', Iconsax.setting_2),
    'push': ('Alerts', Iconsax.notification),
    'backup': ('Backup', Iconsax.archive_tick),
  };

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Developer',
    load: () => DevApi.instance.get('/overview'),
    // "Act offline" is switched off here, so it must be in reach when nothing else is.
    always: [
      SettingsGroup(
        title: 'This phone',
        children: [
          DevRow(
            icon: Iconsax.mobile,
            title: 'Switches and radio',
            subtitle: 'Act offline, who carries chat, diagnostic logs, cells',
            onTap: () => context.push(Routes.settingsDeveloper),
          ),
        ],
      ),
    ],
    builder: (context, d, again) {
      final checks = d.rows('checks'), jobs = d.part('jobs'), answers = d.part('answers'), models = d.part('models');
      final today = answers.part('today'), first = answers.part('first');
      final machine = d.part('machine'), push = checks.firstWhere((c) => c['name'] == 'push', orElse: () => const {});
      final failing = jobs.words('failing'), off = jobs.words('off');
      final guides = d.part('guides');
      final open = answers.number('open') ?? 0, errors = d.number('errors') ?? 0;
      String of(num? free, num? all, String unit) => free == null || all == null ? 'unknown' : '$free of $all $unit';
      String gb(num? mb) => mb == null ? '' : (mb / 1024).toStringAsFixed(1);
      final hidden = d.words('switches');
      final backup = checks.where((c) => c['name'] == 'backup').firstOrNull;

      return [
        _Health(checks: checks, failing: failing, version: d.text('version'), upS: d.number('up_s'), parts: _parts),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xl),
          child: GlanceGrid([
            Glance(Iconsax.message_text, 'Answers today', today.isEmpty ? 'none yet' : count(today.number('n'))),
            Glance(Iconsax.timer_start, 'First words after', first.isEmpty ? 'not known yet' : seconds(first.number('middle_s'))),
            Glance(
              Iconsax.send_2,
              'Alerts sent today',
              push.number('sent') == null ? 'unknown' : '${push['sent']}${(push.number('failed') ?? 0) > 0 ? ', ${push['failed']} failed' : ''}',
              color: (push.number('failed') ?? 0) > 0 ? AppColors.warning : null,
            ),
            Glance(Iconsax.task_square, 'Jobs waiting', '${checks.firstWhere((c) => c['name'] == 'worker', orElse: () => const {})['waiting'] ?? 'unknown'}'),
            Glance(Iconsax.cpu, 'Memory free', of(num.tryParse(gb(machine.number('memory_free_mb'))), num.tryParse(gb(machine.number('memory_mb'))), 'GB')),
            Glance(Iconsax.driver, 'Disk free', of(machine.number('disk_free_gb')?.round(), machine.number('disk_gb')?.round(), 'GB')),
            if (backup != null)
              Glance(
                Iconsax.archive_tick,
                switch (backup['copied']) {
                  'yes' => 'Last backup, also in the bucket',
                  'nowhere' => 'Last backup, only on the server',
                  _ => 'Last backup',
                },
                switch (backup.number('ago_s')) {
                  _ when !backup.yes('ok') => backup.text('why') ?? 'unknown',
                  null => 'the first one comes tonight',
                  final s => '${ago(DateTime.now().subtract(Duration(seconds: s.toInt())))}, ${backup['mb']} MB',
                },
                color: backup.yes('ok') ? null : AppColors.error,
                wide: true,
              ),
          ]),
        ),
        SettingsGroup(
          title: 'Look closer',
          children: [
            DevRow(
              icon: Iconsax.message_search,
              title: 'Answers',
              subtitle: today.isEmpty ? 'Each step, and where the seconds go' : 'Half are there within ${seconds(today.number('middle_s'))}, nine of ten within ${seconds(today.number('slow_s'))}',
              onTap: () => context.push(Routes.devAnswers),
            ),
            DevRow(
              icon: Iconsax.dislike,
              color: open > 0 ? AppColors.warning : null,
              title: 'What people said',
              subtitle: open > 0 ? '$open to look at' : 'Nothing open',
              onTap: () => context.push(Routes.devSaid),
            ),
            DevRow(
              icon: Iconsax.timer_1,
              color: failing.isNotEmpty ? AppColors.error : null,
              title: 'Jobs',
              subtitle: failing.isNotEmpty
                  ? 'Failed last time: ${failing.join(', ')}'
                  : '${jobs['all'] ?? 'All'} jobs, ${off.isEmpty ? 'all on' : 'off: ${off.join(', ')}'}',
              onTap: () => context.push(Routes.devJobs),
            ),
            DevRow(
              icon: Iconsax.book_1,
              title: 'Guides',
              subtitle: [
                if (guides.words('building').isNotEmpty) 'Being built: ${guides.words('building').join(', ')}',
                if (guides.number('offered') case final n?) '$n offered to travellers' else 'How far each town is, and all that is in it',
              ].join('\n'),
              onTap: () => context.push(Routes.devGuides),
            ),
            DevRow(
              icon: Iconsax.danger,
              title: 'Risk',
              subtitle: 'What became of each news story, and why',
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const RiskPage())),
            ),
            DevRow(
              icon: Iconsax.people,
              title: 'Kinds of travellers',
              subtitle: 'Found in what people like, used after your yes',
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const KindsPage())),
            ),
            DevRow(
              icon: Iconsax.routing_2,
              title: 'Trip plans',
              subtitle: 'Ready plans and the tours read from the web',
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const TripPlansPage())),
            ),
            if (MeStore.instance.on)
              DevRow(
                icon: Iconsax.location_tick,
                title: 'Understanding',
                subtitle: 'Where Saarthi thinks you are, and why',
                onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const UnderstandingPage())),
              ),
            DevRow(
              icon: Iconsax.cpu,
              title: 'Models',
              subtitle: '${count(models.number('calls'))} calls today${models.words('resting').isEmpty ? '' : ', ${models.words('resting').length} resting'}',
              onTap: () => context.push(Routes.devModels),
            ),
            DevRow(
              icon: Iconsax.toggle_on_circle,
              title: 'Switches',
              subtitle: hidden.isEmpty ? 'Nothing is hidden from others' : 'Only for developers: ${hidden.join(', ')}',
              onTap: () => context.push(Routes.devSwitches),
            ),
            DevRow(
              icon: Iconsax.warning_2,
              color: errors > 0 ? AppColors.warning : null,
              title: 'What went wrong',
              subtitle: errors > 0 ? '$errors ${errors == 1 ? 'kind' : 'kinds'} of error in the last day' : 'Nothing in the last day',
              onTap: () => context.push(Routes.devErrors),
            ),
          ],
        ),
      ];
    },
  );
}

/// All parts of the server in one row; what is not well is said in words below.
class _Health extends StatelessWidget {
  const _Health({required this.checks, required this.failing, required this.version, required this.upS, required this.parts});

  final List<Json> checks;
  final List<String> failing;
  final String? version;
  final num? upS;
  final Map<String, (String, IconData)> parts;

  @override
  Widget build(BuildContext context) {
    final down = [for (final c in checks) if (!c.yes('ok')) c];
    final wrong = down.length + failing.length;
    final color = down.isNotEmpty ? AppColors.error : failing.isNotEmpty ? AppColors.warning : AppColors.success;
    return DevCard(
      padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, down.isEmpty ? AppSpacing.lg : AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconDisc(wrong == 0 ? Iconsax.tick_circle : Iconsax.warning_2, color: color, size: 48),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      wrong == 0 ? 'Everything is well' : '$wrong ${wrong == 1 ? 'thing needs' : 'things need'} a look',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text('Version ${version ?? '?'} · up ${seconds(upS)}', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final c in checks.where((c) => c['name'] != 'backup'))
                Expanded(
                  child: Semantics(
                    label: '${parts[c['name']]?.$1 ?? c['name']}: ${c.yes('ok') ? 'answers' : c['why']}',
                    child: ExcludeSemantics(
                      child: Column(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              IconDisc(parts[c['name']]?.$2 ?? Iconsax.box, size: 36, color: c.yes('ok') ? AppColors.success : AppColors.error),
                              if (!c.yes('ok'))
                                Positioned(right: -4, top: -4, child: Icon(Icons.error_rounded, size: 15, color: AppColors.error)),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            parts[c['name']]?.$1 ?? '${c['name']}',
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            softWrap: false,
                            style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (down.isNotEmpty) const SizedBox(height: AppSpacing.md),
          for (final c in down)
            PointLine(
              icon: parts[c['name']]?.$2 ?? Iconsax.box,
              color: AppColors.error,
              text: '${parts[c['name']]?.$1 ?? c['name']}: ${c['why'] ?? 'no answer'}',
              maxLines: 3,
            ),
        ],
      ),
    );
  }
}
