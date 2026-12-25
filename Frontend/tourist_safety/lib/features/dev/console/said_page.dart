// lib/features/dev/console/said_page.dart
//
// The thumbs people gave: what was wrong and how often, one case with everything that led to it, and what became of it.
import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import 'dev_widgets.dart';
import 'flow_view.dart';

const _places = {
  'answer': ('Answers', Iconsax.message_text),
  'near': ('Places nearby', Iconsax.location),
  'zone': ('Alerts', Iconsax.danger),
  'score': ('Safety score', Iconsax.shield_tick),
  'now': ('Right now', Iconsax.flash_1),
  'guide': ('Guides', Iconsax.book_1),
  'directions': ('Directions', Iconsax.routing_2),
  'import': ('Trips from messages', Iconsax.document_upload),
  'question': ('Questions', Iconsax.message_question),
  'replan': ('New times', Iconsax.clock),
  'plan': ('Trip plans', Iconsax.map_1),
  'photo_idea': ('Photo ideas', Iconsax.camera),
  'flex': ('Stories and films', Iconsax.gallery),
};

/// What becomes of a case, with the words for one and for having done it.
const _states = {
  'open': ('Open', Iconsax.message_question, 'Open again'),
  'fixed': ('Fixed', Iconsax.tick_circle, 'Marked as fixed'),
  'test': ('For the test', Iconsax.task_square, 'Kept for the test of the answers'),
  'aside': ('Put aside', Iconsax.archive_1, 'Put aside'),
};

Future<bool> _settle(BuildContext context, List<String> keys, String state) async {
  try {
    await DevApi.instance.post('/feedback', {'keys': keys, 'state': state});
    if (context.mounted) AppFeedback.show(context, _states[state]!.$3, kind: FeedbackKind.success);
    return true;
  } catch (e) {
    if (context.mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
    return false;
  }
}

class SaidPage extends StatefulWidget {
  const SaidPage({super.key});

  @override
  State<SaidPage> createState() => _SaidPageState();
}

class _SaidPageState extends State<SaidPage> {
  String _state = 'open';

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'What people said',
    load: () => DevApi.instance.get('/feedback', {'state': _state}),
    builder: (context, d, again) {
      final groups = d.rows('groups'), thumbs = d.rows('thumbs');
      return [
        if (thumbs.isNotEmpty) _Ratio(thumbs),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final MapEntry(:key, :value) in _states.entries)
                ChoiceChip(
                  label: Text(value.$1),
                  selected: _state == key,
                  onSelected: (_) {
                    setState(() => _state = key);
                    again();
                  },
                ),
            ],
          ),
        ),
        if (groups.isEmpty)
          DevNote(
            _states[_state]!.$2,
            _state == 'open' ? 'Nothing to look at' : 'Nothing here yet',
            _state == 'open' ? 'A thumb down from anybody shows up here, with everything that led to it.' : 'Cases come here from their own page.',
          )
        else
          SettingsGroup(children: [for (final g in groups) _Group(g, state: _state, again: again)]),
      ];
    },
  );
}

/// Everything that was wrong in the same way; opens to the single cases.
class _Group extends StatelessWidget {
  const _Group(this.group, {required this.state, required this.again});

  final Json group;
  final String state;
  final Future<void> Function() again;

  @override
  Widget build(BuildContext context) {
    final cases = group.rows('cases'), before = group.number('fixed_before') ?? 0;
    final place = _places[group['place']], reason = reasonOf(group.text('place'), group.text('reason'));
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: PageStorageKey('${group['place']} ${group['reason']} $state'),
        initiallyExpanded: cases.length == 1,
        leading: SettingsIcon(reason?.$1 ?? Iconsax.dislike, color: state == 'open' ? AppColors.warning : null),
        title: Text(reason?.$2 ?? 'No reason given'),
        subtitle: Text(
          [
            place?.$1 ?? '${group['place']}',
            '${cases.length} ${cases.length == 1 ? 'time' : 'times'}',
            'last ${ago(group.time('last'))}',
            if (state == 'open' && before > 0) 'fixed $before ${before == 1 ? 'time' : 'times'} before',
          ].join(' · '),
          style: TextStyle(color: AppColors.textSecondary),
        ),
        children: [
          for (final c in cases)
            DevRow(
              icon: null,
              leading: const SizedBox(width: 40),
              title: c.text('text') ?? c.text('asked') ?? c.text('about') ?? place?.$1 ?? 'A thumb down',
              subtitle: [
                if (c.text('text') != null) ?c.text('asked'),
                [clock(c.time('at')), if (c.text('app_version') case final v?) 'app ${v.split('+').first}', modelName(c.text('model'))]
                    .where((t) => t.isNotEmpty)
                    .join(' · '),
              ].join('\n'),
              lines: 3,
              onTap: () async {
                await context.push(Routes.devCase('${c['key']}'));
                await again();
              },
            ),
          if (state == 'open' && cases.length > 1)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.md, AppSpacing.sm),
                child: TextButton.icon(
                  icon: const Icon(Iconsax.tick_circle, size: 18),
                  label: Text('All ${cases.length} are fixed'),
                  onPressed: () async {
                    if (await _settle(context, [for (final c in cases) '${c['key']}'], 'fixed')) await again();
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// How often each part of the app got a thumb up, of all it got in 30 days.
class _Ratio extends StatelessWidget {
  const _Ratio(this.thumbs);

  final List<Json> thumbs;

  @override
  Widget build(BuildContext context) => DevCard(
    gap: AppSpacing.lg,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Thumbs up in 30 days', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        for (final t in thumbs) ...[
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Icon(_places[t['place']]?.$2 ?? Iconsax.like_1, size: 16, color: AppColors.textSecondary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(_places[t['place']]?.$1 ?? '${t['place']}', style: TextStyle(fontSize: 13.5, color: AppColors.textPrimary))),
              Text(
                '${t['up']} of ${(t.number('up') ?? 0) + (t.number('down') ?? 0)}',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Meter((t.number('up') ?? 0) / math.max(1, (t.number('up') ?? 0) + (t.number('down') ?? 0))),
        ],
      ],
    ),
  );
}

/// One thumb down: what they said, how the answer came about, and what becomes of it.
class CasePage extends StatelessWidget {
  const CasePage(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Case',
    load: () => DevApi.instance.get('/feedback/case', {'key': id}),
    actions: (d) => [
      Builder(
        builder: (context) => IconButton(
          tooltip: 'Copy everything',
          icon: const Icon(Iconsax.copy, size: 20),
          onPressed: () => copyRaw(context, d, what: 'The whole case is copied'),
        ),
      ),
    ],
    builder: (context, d, again) {
      final flow = d.part('flow');
      return [
        SaidCard(d),
        SettingsGroup(
          title: 'What becomes of it',
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final MapEntry(:key, :value) in _states.entries)
                    ChoiceChip(
                      avatar: d['state'] == key ? null : Icon(value.$2, size: 16),
                      label: Text(value.$1),
                      selected: d['state'] == key,
                      onSelected: (_) async {
                        if (d['state'] != key && await _settle(context, [id], key)) await again();
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
        if (flow.isNotEmpty)
          ...flowParts(context, flow)
        else
          DevNote(
            Iconsax.document,
            'Nothing more to see',
            d.text('about') == null ? 'This thumb came without the steps behind it.' : 'It is about ${d['about']}, and came without the steps behind it.',
          ),
      ];
    },
  );
}
