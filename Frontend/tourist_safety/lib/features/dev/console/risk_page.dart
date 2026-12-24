// lib/features/dev/console/risk_page.dart
//
// What became of each news story: an area on the map, only told, or nothing, and which test it did not pass. A sample can be
// gone through one by one: is that what a traveller should see?
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/ui/motion.dart';
import 'dev_widgets.dart';

/// What the app does with a story: its name, its sign, its colour, and the same in a sentence.
const _outcomes = {
  'zone': ('Areas', Iconsax.danger, 'An area on the map'),
  'past': ('Told', Iconsax.clock, 'Told with its place, no area'),
  'note': ('In words', Iconsax.message_text, 'Told in words, on no map'),
  'nothing': ('Left out', Iconsax.minus_cirlce, 'Shown to nobody'),
};

Color _color(String? outcome) => switch (outcome) {
  'zone' => AppColors.warning,
  'past' => AppColors.info,
  'note' => AppColors.primary,
  _ => AppColors.offlineAccent,
};

const _levels = {'danger': 'Stay away', 'avoid': 'Avoid if you can', 'caution': 'Be careful'};

String _said(Json story) =>
    [_outcomes[story['outcome']]?.$3 ?? 'Shown to nobody', if (_levels[story['level']] case final level?) 'now: ${level.toLowerCase()}'].join(' · ');

Future<bool> _mark(BuildContext context, Json story, bool? right) async {
  try {
    await DevApi.instance.post('/risk/${story['id']}', {'right': right});
    return true;
  } catch (e) {
    if (context.mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
    return false;
  }
}

class RiskPage extends StatefulWidget {
  const RiskPage({super.key});

  @override
  State<RiskPage> createState() => _RiskPageState();
}

class _RiskPageState extends State<RiskPage> {
  String? _only;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Risk',
    load: () => DevApi.instance.get('/risk'),
    builder: (context, d, again) {
      final all = d.rows('stories'), outcomes = d.part('outcomes'), failed = d.rows('failed'), sample = d.part('sample');
      if (all.isEmpty) {
        return const [DevNote(Iconsax.danger, 'No stories yet', 'They come with the news of the towns that are on a trip.')];
      }
      final stories = [
        for (final x in all)
          if (_only == null || x['outcome'] == _only) x,
      ];
      final of = sample.number('of') ?? 0, marked = sample.number('marked') ?? 0, right = sample.number('right') ?? 0;
      final unread = d.number('unread') ?? 0;
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          child: GlanceGrid([
            for (final MapEntry(:key, :value) in _outcomes.entries) Glance(value.$2, value.$1, count(outcomes.number(key) ?? 0), color: _color(key)),
          ]),
        ),
        if (failed.isNotEmpty)
          SettingsGroup(
            title: 'Why the others are no area',
            children: [
              for (final f in failed)
                Used(title: f.text('test') ?? '', figure: count(f.number('n')), share: (f.number('n') ?? 0) / all.length),
            ],
          ),
        SettingsGroup(
          title: 'Is it right?',
          children: [
            DevRow(
              icon: Iconsax.task_square,
              color: marked > 0 && right < marked * 0.8 ? AppColors.warning : null,
              title: of == 0 ? 'Nothing is shown to travellers now' : 'Go through $of ${of == 1 ? 'story' : 'stories'}',
              subtitle: marked == 0 ? 'The aim: 8 of 10 are right' : '$right of $marked right so far, the aim is 8 of 10',
              onTap: of == 0
                  ? null
                  : () async {
                      await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const RiskSamplePage()));
                      await again();
                    },
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final MapEntry(:key, :value) in {null: 'All', for (final e in _outcomes.entries) e.key: e.value.$1}.entries)
                ChoiceChip(label: Text(value), selected: _only == key, onSelected: (_) => setState(() => _only = key)),
            ],
          ),
        ),
        if (stories.isEmpty)
          const DevNote(Iconsax.box, 'None of them', 'No story of the last two weeks ended this way.')
        else
          LongGroup(
            key: ValueKey(_only),
            title:
                '${stories.length} ${stories.length == 1 ? 'story' : 'stories'} in ${d['days']} days${unread > 0 ? ', $unread not read by a model yet' : ''}',
            first: 12,
            children: [
              for (final x in stories)
                DevRow(
                  icon: _outcomes[x['outcome']]?.$2 ?? Iconsax.box,
                  color: _color(x.text('outcome')),
                  title: x.text('title') ?? 'A story',
                  subtitle: [
                    [?x.text('town'), ago(x.time('at'))].join(' · '),
                    x.text('failed') ?? _said(x),
                  ].join('\n'),
                  trailing: switch (x['right']) {
                    true => Icon(Iconsax.like_1, size: 18, color: AppColors.success, semanticLabel: 'Marked as right'),
                    false => Icon(Iconsax.dislike, size: 18, color: AppColors.error, semanticLabel: 'Marked as wrong'),
                    _ => null,
                  },
                  onTap: () async {
                    final said = await showQuickCard<bool>(
                      context,
                      builder: (context) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: SingleChildScrollView(child: StoryCard(x))),
                          const SizedBox(height: AppSpacing.lg),
                          _Verdict(x['right'] as bool?, onSaid: (right) => Navigator.pop(context, right)),
                        ],
                      ),
                    );
                    if (said != null && context.mounted && await _mark(context, x, said == x['right'] ? null : said)) await again();
                  },
                ),
            ],
          ),
      ];
    },
  );
}

/// One story: what it says, what became of it, and how each test went.
class StoryCard extends StatelessWidget {
  const StoryCard(this.story, {super.key});

  final Json story;

  @override
  Widget build(BuildContext context) {
    final outcome = story.text('outcome'), papers = story.rows('papers'), who = story.words('who');
    final text = Theme.of(context).textTheme, summary = story.text('summary'), title = story.text('title') ?? 'A story';
    final reader = story.text('read_by');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(
          [?story.text('label'), ?(story.text('place') ?? story.text('town')), ago(story.time('at'))].join(' · '),
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        if (summary != null && summary != title) ...[
          const SizedBox(height: AppSpacing.md),
          Text(summary, style: text.bodyMedium?.copyWith(height: 1.4)),
        ],
        const SizedBox(height: AppSpacing.md),
        PointLine(icon: _outcomes[outcome]?.$2 ?? Iconsax.box, text: _said(story), color: _color(outcome)),
        if (story.text('cases') case final cases?) PointLine(icon: Iconsax.repeat, text: cases),
        if (who.isNotEmpty) PointLine(icon: Iconsax.profile_2user, text: 'Matters most: ${who.join(', ')}', maxLines: 2),
        const SizedBox(height: AppSpacing.sm),
        for (final t in story.rows('tests')) _Test(t),
        const SizedBox(height: AppSpacing.sm),
        PointLine(
          icon: Iconsax.cpu,
          text: story.yes('official')
              ? 'An official word decided'
              : reader == null
              ? 'Judged by the word lists, no model has read it yet'
              : '${modelName(reader)}: ${story.text('why') ?? 'read it'}',
          maxLines: 3,
        ),
        for (final p in papers)
          InkWell(
            borderRadius: AppRadii.smAll,
            onTap: switch (Uri.tryParse(p.text('url') ?? '')) {
              final uri? when uri.hasScheme => () => unawaited(launchUrl(uri, mode: LaunchMode.externalApplication)),
              _ => null,
            },
            child: PointLine(icon: Iconsax.document_text, text: [?p.text('outlet'), ?p.text('title')].join(': '), maxLines: 2),
          ),
      ],
    );
  }
}

class _Test extends StatelessWidget {
  const _Test(this.test);

  final Json test;

  @override
  Widget build(BuildContext context) {
    final (icon, color, says) = switch (test['ok']) {
      true => (Iconsax.tick_circle, AppColors.success, 'yes'),
      false => (Iconsax.close_circle, AppColors.error, 'no'),
      _ => (Iconsax.minus_cirlce, AppColors.offlineAccent, 'not asked'),
    };
    return Semantics(
      label: '${test['test']}: $says',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                '${test['test']}',
                style: TextStyle(fontSize: 14, color: test['ok'] == null ? AppColors.textSecondary : AppColors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Right or wrong, for what is shown of a story.
class _Verdict extends StatelessWidget {
  const _Verdict(this.right, {required this.onSaid});

  final bool? right;
  final void Function(bool right) onSaid;

  @override
  Widget build(BuildContext context) {
    Widget one(bool value, IconData icon, String label) {
      void say() {
        HapticFeedback.selectionClick();
        onSaid(value);
      }

      return Expanded(
        child: right == value
            ? FilledButton.icon(onPressed: say, icon: Icon(icon, size: 18), label: Text(label))
            : OutlinedButton.icon(onPressed: say, icon: Icon(icon, size: 18), label: Text(label)),
      );
    }

    return Row(
      children: [
        one(false, Iconsax.dislike, 'Wrong'),
        const SizedBox(width: AppSpacing.md),
        one(true, Iconsax.like_1, 'Right'),
      ],
    );
  }
}

/// The sample, one story after the other. A mark is kept at once, so it can be left and taken up again.
class RiskSamplePage extends StatefulWidget {
  const RiskSamplePage({super.key});

  @override
  State<RiskSamplePage> createState() => _RiskSamplePageState();
}

class _RiskSamplePageState extends State<RiskSamplePage> {
  int? _at;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Is it right?',
    load: () => DevApi.instance.get('/risk/sample'),
    builder: (context, d, again) {
      final stories = d.rows('stories');
      if (stories.isEmpty) return const [DevNote(Iconsax.task_square, 'Nothing to go through', 'No story is shown to travellers now.')];
      final open = stories.indexWhere((x) => x['right'] == null), at = _at ?? (open < 0 ? stories.length : open);
      final marked = [
            for (final x in stories)
              if (x['right'] != null) x,
          ],
          right = marked.where((x) => x.yes('right')).length;

      Future<void> say(bool value) async {
        final story = stories[at], before = story['right'];
        setState(() {
          story['right'] = value;
          _at = at + 1;
        });
        if (!await _mark(context, story, value) && mounted) {
          setState(() {
            story['right'] = before;
            _at = at;
          });
        }
      }

      return [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      at < stories.length ? '${at + 1} of ${stories.length}' : 'All ${stories.length} are done',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (marked.isNotEmpty) Text('$right of ${marked.length} right', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Meter(marked.length / stories.length),
            ],
          ),
        ),
        SwapFade(
          child: at >= stories.length
              ? DevNote(
                  right >= marked.length * 0.8 ? Iconsax.tick_circle : Iconsax.warning_2,
                  key: const ValueKey('done'),
                  '$right of ${marked.length} are right',
                  right >= marked.length * 0.8
                      ? 'That is the aim: at least 8 of 10.'
                      : 'The aim is 8 of 10. The wrong ones are in the list, each with its tests.',
                  color: right >= marked.length * 0.8 ? AppColors.success : AppColors.warning,
                  action: 'From the beginning',
                  onTap: () => setState(() => _at = 0),
                )
              : DevCard(
                  key: ValueKey(at),
                  gap: AppSpacing.lg,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StoryCard(stories[at]),
                      const SizedBox(height: AppSpacing.lg),
                      Text('Should a traveller see it like this?', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                      const SizedBox(height: AppSpacing.sm),
                      _Verdict(stories[at]['right'] as bool?, onSaid: say),
                    ],
                  ),
                ),
        ),
        if (at < stories.length)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: at == 0 ? null : () => setState(() => _at = at - 1),
                icon: const Icon(Iconsax.arrow_left_2, size: 18),
                label: const Text('Back'),
              ),
              TextButton(onPressed: () => setState(() => _at = at + 1), child: const Text('Not sure, next')),
            ],
          ),
      ];
    },
  );
}
