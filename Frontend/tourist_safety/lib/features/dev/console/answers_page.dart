// lib/features/dev/console/answers_page.dart
//
// Where the seconds of the answers go, over all of them, and the single answers: my own, and those people sent with a thumb.
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import 'dev_widgets.dart';
import 'flow_view.dart';

class AnswersPage extends StatefulWidget {
  const AnswersPage({super.key});

  @override
  State<AnswersPage> createState() => _AnswersPageState();
}

class _AnswersPageState extends State<AnswersPage> {
  int _days = 1;
  bool _slow = false;
  final _older = <Json>[];
  bool _end = false;

  static const _page = 30;

  Future<Json> _load() async {
    _older.clear();
    _end = false;
    final (speed, flows) = await (
      DevApi.instance.get('/speed', {'days': '$_days'}),
      DevApi.instance.get('/flows', {'limit': '$_page', if (_slow) 'slow': 'true'}),
    ).wait;
    return {'speed': speed, 'flows': flows['flows']};
  }

  Future<void> _more(DateTime? before) async {
    final got = (await DevApi.instance.get('/flows', {'limit': '$_page', 'before': ?before?.toUtc().toIso8601String()})).rows('flows');
    if (mounted) {
      setState(() {
        _older.addAll(got);
        _end = got.length < _page;
      });
    }
  }

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Answers',
    load: _load,
    builder: (context, d, again) {
      final speed = d.part('speed'), flows = [...d.rows('flows'), ..._older];
      Widget choice(String label, bool on, VoidCallback change) => ChoiceChip(
        label: Text(label),
        selected: on,
        onSelected: (_) {
          setState(change);
          again();
        },
      );

      return [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final (days, label) in const [(1, 'Last day'), (7, '7 days'), (30, '30 days')]) choice(label, _days == days, () => _days = days),
            ],
          ),
        ),
        _Speed(speed),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Wrap(
            spacing: AppSpacing.sm,
            children: [choice('Newest', !_slow, () => _slow = false), choice('Slowest of the week', _slow, () => _slow = true)],
          ),
        ),
        if (flows.isEmpty)
          const DevNote(Iconsax.message_text, 'No answers yet', 'Yours show here, and those people send along with a thumb.')
        else
          SettingsGroup(
            children: [
              for (final f in flows)
                DevRow(
                  icon: featureIcon(f.text('feature')),
                  title: f.text('asked') ?? stepName(f.text('feature')),
                  subtitle: [clock(f.time('at')), modelName(f.text('model')), if (!f.yes('mine')) 'sent by a traveller'].where((t) => t.isNotEmpty).join(' · '),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (f['up'] case final bool up) ...[
                        Icon(up ? Iconsax.like_1 : Iconsax.dislike, size: 16, color: up ? AppColors.success : AppColors.warning),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Text(seconds(f.number('took_s')), style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                    ],
                  ),
                  onTap: () => context.push(Routes.devAnswer('${f['id']}')),
                ),
            ],
          ),
        if (!_slow && !_end && flows.length >= _page)
          Center(child: TextButton(onPressed: () => _more(flows.last.time('at')), child: const Text('Older'))),
      ];
    },
  );
}

/// The middle answer cut into its four parts, and what is behind each number.
class _Speed extends StatelessWidget {
  const _Speed(this.speed);

  final Json speed;

  static const _parts = {
    'understood': 'Understanding the question',
    'looked_up': 'Looking things up',
    'first_words': 'Until the first words',
    'written': 'Writing the rest',
  };

  @override
  Widget build(BuildContext context) {
    final all = speed.part('all'), first = speed.part('first'), parts = speed.rows('parts');
    if (all.isEmpty) return const DevNote(Iconsax.timer_1, 'No answers in this time', 'Ask Saarthi something, then look again.');
    final tones = [Tones.first(context), Tones.second(context), Tones.third(context), Tones.fourth(context)];
    final color = {for (final (i, k) in _parts.keys.indexed) k: tones[i]};
    String model(String name) {
      final at = name.indexOf(' ');
      return '${stepName(name.substring(0, at))}: ${modelName(name.substring(at + 1))}';
    }

    return Column(
      children: [
        DevCard(
          gap: AppSpacing.md,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Where the seconds go', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(
                [
                  '${count(all.number('n'))} ${all['n'] == 1 ? 'answer' : 'answers'}',
                  if (first.isNotEmpty) 'first words after ${seconds(first.number('middle_s'))}',
                  'all after ${seconds(all.number('middle_s'))}',
                ].join(' · '),
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              if (parts.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                ClipRRect(
                  borderRadius: AppRadii.pillAll,
                  child: Row(
                    spacing: 2,
                    children: [
                      for (final p in parts)
                        if ((p.number('middle_s') ?? 0) > 0)
                          Expanded(flex: (p.number('middle_s')! * 100).ceil(), child: Container(height: 8, color: color[p['name']])),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                _Numbers([for (final p in parts) (color[p['name']], _parts[p['name']] ?? '${p['name']}', p)], counts: false),
              ],
            ],
          ),
        ),
        SettingsGroup(
          children: [
            for (final (title, icon, rows, name) in [
              ('By lookup', Iconsax.search_normal_1, speed.rows('lookups'), stepName),
              ('By question', Iconsax.message_question, speed.rows('asks'), askName),
              ('By model', Iconsax.cpu, speed.rows('models'), model),
            ])
              if (rows.isNotEmpty)
                Theme(
                  data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    leading: SettingsIcon(icon),
                    title: Text(title),
                    childrenPadding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
                    children: [_Numbers([for (final r in rows) (null, name('${r['name']}'), r)])],
                  ),
                ),
          ],
        ),
      ],
    );
  }
}

/// Names with their middle time and what nine of ten stay under.
class _Numbers extends StatelessWidget {
  const _Numbers(this.rows, {this.counts = true});

  final List<(Color?, String, Json)> rows;
  final bool counts;

  @override
  Widget build(BuildContext context) {
    final quiet = TextStyle(fontSize: 12, color: AppColors.textSecondary);
    final number = TextStyle(fontSize: 13.5, color: AppColors.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]);
    Widget cell(Widget child, {bool left = false}) =>
        Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Align(alignment: left ? Alignment.centerLeft : Alignment.centerRight, child: child));
    return Table(
      columnWidths: const {0: FlexColumnWidth(), 1: FixedColumnWidth(66), 2: FixedColumnWidth(66)},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(children: [const SizedBox.shrink(), cell(Text('Half', style: quiet)), cell(Text('9 of 10', style: quiet))]),
        for (final (color, name, r) in rows)
          TableRow(
            children: [
              cell(
                left: true,
                Row(
                  children: [
                    if (color != null) ...[Swatch(color), const SizedBox(width: AppSpacing.sm)],
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          text: name,
                          children: [
                            if (counts) TextSpan(text: '  ${count(r.number('n'))}', style: quiet),
                            if ((r.number('failed') ?? 0) > 0) TextSpan(text: ', ${r['failed']} failed', style: quiet),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, color: AppColors.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
              cell(Text(seconds(r.number('middle_s')), style: number)),
              cell(Text(seconds(r.number('slow_s')), style: number)),
            ],
          ),
      ],
    );
  }
}
