// lib/features/dev/console/guides_page.dart
//
// The town guides: how far each one is and what is built next; one town with its sections, its steps and what they cost;
// one section with every fact behind it. Build now, read again, pause, hide, delete.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../ai/assistant/chat_cards.dart' show cardIcon;
import 'dev_widgets.dart';
import 'flow_view.dart' show TimeBar, TimeBars;
import 'guide_raw_page.dart' show FactRow;

/// What a step does, stage by stage, and what the stage is called once it is over.
const _stages = {
  'places': ('Finding places', 'Places'),
  'first': ('Gathering the first words', 'First words'),
  'texts': ('Reading texts', 'Texts read'),
  'search': ('Looking for videos', 'Search for videos'),
  'videos': ('Watching videos', 'Videos watched'),
  'sections': ('Writing sections', 'Sections written'),
  'cards': ('Writing place cards', 'Place cards'),
  'arrival': ('Writing the arrival page', 'Arrival page'),
  'essentials': ('Gathering the essentials', 'Everyday essentials'),
  'tours': ('Preparing the tours', 'Tours'),
  'pictures': ('Fetching pictures', 'Pictures'),
  'publish': ('Publishing it', 'Published'),
};
const _due = {'skeleton': 'places', 'text': 'texts', 'discover': 'new videos', 'videos': 'videos', 'guide': 'sections', 'pictures': 'pictures'};
const _why = {
  'a phone asks for it': 'A phone asks for it',
  'trip starting soon': 'A trip starts soon',
  'on a trip': 'On a trip',
  'a traveller is there': 'Somebody is there',
  'asked': 'You asked for it',
  'a new town': 'New on a trip',
};
const _open = {'asked', 'running'};
const _gains = {'facts': 'facts', 'places': 'places', 'sections': 'sections', 'cards': 'place cards', 'videos': 'videos'};

String _one(num n, String many) => '${count(n)} ${n == 1 ? many.substring(0, many.length - 1) : many}';

String _list(List<String> words) => words.length < 2 ? words.join() : '${words.sublist(0, words.length - 1).join(', ')} and ${words.last}';

/// "412 facts, 84 places, 16 videos".
String _content(Json g) => [
  for (final (key, name) in [('facts', 'facts'), ('places', 'places'), ('videos', 'videos')])
    if ((g.number(key) ?? 0) > 0) _one(g.number(key)!, name),
].join(', ');

String _at(Json step) {
  final now = step.rows('stages').lastOrNull?.text('stage');
  return step['state'] == 'asked' ? 'Waits for the worker' : _stages[now]?.$1 ?? 'Starting';
}

/// Where a guide stands: always an icon and words, never a colour alone.
(IconData, String, Color) _standing(Json g) {
  final place = g.number('place');
  return switch (g['state']) {
    'running' => (Iconsax.refresh, 'Being built now', AppColors.info),
    'next' => (Iconsax.arrow_right_1, 'Next in line', AppColors.info),
    'queued' => (Iconsax.clock, place == null ? 'In line' : 'Number $place in line', AppColors.info),
    'ready' => (Iconsax.tick_circle, 'Up to date', AppColors.success),
    'part' => (Iconsax.book_1, 'Offered, more to come', AppColors.info),
    'writing' => (Iconsax.edit_2, 'Not offered yet', AppColors.warning),
    'aside' => (Iconsax.search_status, 'Nothing found to write from', AppColors.warning),
    'paused' => (Iconsax.pause_circle, 'Paused by you', AppColors.offlineAccent),
    'hidden' => (Iconsax.eye_slash, 'Hidden by you', AppColors.offlineAccent),
    _ => (Iconsax.archive_1, 'On hold, nobody is going there', AppColors.offlineAccent),
  };
}

/// The sections written, as so many parts of a ring, with their number inside.
class SectionsRing extends StatelessWidget {
  const SectionsRing(this.written, this.of, {super.key, this.size = 44});

  final int written, of;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = Tones.first(context);
    return Semantics(
      label: '$written of $of sections written',
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: written.toDouble()),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.long,
          curve: AppMotion.enter,
          builder: (context, value, child) => CustomPaint(
            painter: _Ring(value, of, color, color.withValues(alpha: 0.18), size * 0.1),
            child: child,
          ),
          child: SizedBox.square(
            dimension: size,
            child: Center(
              child: Text(
                '$written',
                textScaler: TextScaler.noScaling,
                style: TextStyle(fontSize: size * 0.34, height: 1, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring(this.value, this.parts, this.on, this.off, this.width);

  final double value, width;
  final int parts;
  final Color on, off;

  @override
  void paint(Canvas canvas, Size size) {
    final box = (Offset.zero & size).deflate(width / 2), part = 2 * math.pi / parts;
    // As wide as a line and a bit, along the ring: the ends are round.
    final gap = (width * 1.45) / (box.width / 2);
    for (var i = 0; i < parts; i++) {
      final share = (value - i).clamp(0.0, 1.0), from = -math.pi / 2 + i * part + gap / 2, long = part - gap;
      Paint pen(Color c) => Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..color = c;
      if (share < 1) canvas.drawArc(box, from, long, false, pen(off));
      if (share > 0) canvas.drawArc(box, from, long * share, false, pen(on));
    }
  }

  @override
  bool shouldRepaint(_Ring old) => old.value != value || old.on != on || old.off != off;
}

class GuidesPage extends StatelessWidget {
  const GuidesPage({super.key});

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Guides',
    load: () => DevApi.instance.get('/guides'),
    busy: (d) => d.rows('running').isNotEmpty,
    builder: (context, d, again) {
      final guides = d.rows('guides'), running = {for (final r in d.rows('running')) r['city_id']: r};
      if (guides.isEmpty) return const [DevNote(Iconsax.book_1, 'No guides yet', 'A guide is made for a town once it is on somebody’s trip.')];
      Iterable<Json> those(Set<String> states) => guides.where((g) => states.contains(g['state']));
      final waiting = those(const {'next', 'queued'});

      Widget row(Json g) {
        final step = running[g['city_id']], due = [for (final x in g.words('due')) ?_due[x]];
        return DevRow(
          icon: null,
          leading: SectionsRing((g.number('sections') ?? 0).toInt(), (g.number('of') ?? 12).toInt()),
          title: '${g['name']}',
          subtitle: [
            if (step != null)
              '${_at(step)}, begun ${ago(step.time('at'))}'
            else if (g.text('why') case final why?)
              '${_why[why] ?? why}${due.isEmpty ? '' : ', ${_list(due)} to do'}'
            else if (g['state'] == 'aside')
              'The map knows no sights there'
            else if (g['state'] == 'paused' || g['state'] == 'hidden')
              _standing(g).$2
            else if (g.time('refreshed_at') case final t?)
              'Refreshed ${day(t)}',
            if (_content(g).isNotEmpty) _content(g) else if (g['state'] != 'aside') 'Nothing in it yet',
          ].join('\n'),
          lines: 4,
          trailing: step == null ? null : const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4)),
          onTap: () async {
            await context.push(Routes.devGuide('${g['city_id']}'));
            await again();
          },
        );
      }

      return [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xl),
          child: GlanceGrid([
            Glance(Iconsax.book_1, 'Offered to travellers', _one(guides.where((g) => (g.number('version') ?? 0) > 0 && g['state'] != 'hidden').length, 'guides')),
            Glance(Iconsax.refresh, 'Being built', running.isEmpty ? 'None right now' : _list([for (final r in running.values) '${r['name']}'])),
            Glance(Iconsax.clock, 'Waiting for their turn', '${waiting.length}'),
            Glance(Iconsax.archive_1, 'On hold', '${those(const {'hold'}).length}'),
          ]),
        ),
        for (final (title, states) in const [
          ('Being built', {'running'}),
          ('Next', {'next', 'queued'}),
          ('Nothing to do', {'ready', 'part', 'writing'}),
          ('Nothing found to write from', {'aside'}),
          ('Stopped by you', {'paused', 'hidden'}),
          ('On hold, nobody is going there', {'hold'}),
        ])
          if (those(states).isNotEmpty) LongGroup(key: ValueKey(title), title: title, first: 8, children: [for (final g in those(states)) row(g)]),
      ];
    },
  );
}

class GuidePage extends StatelessWidget {
  const GuidePage(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Guide',
    load: () => DevApi.instance.get('/guides/$id'),
    busy: (d) => d.rows('steps').any((s) => _open.contains(s['state'])),
    builder: (context, d, again) {
      final g = d.part('guide'), steps = d.rows('steps'), spent = d.rows('spent');
      final step = steps.where((s) => _open.contains(s['state'])).firstOrNull;
      final (icon, standing, color) = _standing(g);
      final name = '${g['name']}', due = [for (final x in g.words('due')) ?_due[x]];
      final empty = (g.number('facts') ?? 0) + (g.number('places') ?? 0) + (g.number('sections') ?? 0) == 0;
      final next = g.time('next_trip'), most = spent.fold<num>(1, (m, x) => math.max(m, x.number('tokens') ?? 0));

      Future<void> send(Future<Json> Function() ask, [String? said]) async {
        try {
          await ask();
          if (said != null && context.mounted) AppFeedback.show(context, said, kind: FeedbackKind.success);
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
                  SectionsRing((g.number('sections') ?? 0).toInt(), (g.number('of') ?? 12).toInt(), size: 72),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                        if (g.text('region') case final region?) Text(region, style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                        const SizedBox(height: AppSpacing.xs + 2),
                        Row(
                          children: [
                            Icon(icon, size: 16, color: color),
                            const SizedBox(width: 6),
                            Expanded(child: Text(standing, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary))),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              GlanceGrid([
                Glance(Iconsax.document_text, 'Facts', count(g.number('facts'))),
                Glance(Iconsax.location, 'Places', count(g.number('places'))),
                Glance(Iconsax.video_play, 'Videos watched', count(g.number('videos'))),
                Glance(Iconsax.gallery, 'Free pictures', count(g.number('pictures'))),
                if ((g.number('version') ?? 0) > 0) ...[
                  Glance(Iconsax.tag, 'Version', '${g['version']}${g.time('refreshed_at') == null ? '' : ', from ${day(g.time('refreshed_at'))}'}'),
                  Glance(Iconsax.mobile, 'On a phone', g.number('bytes') == null ? 'unknown' : size(g.number('bytes'))),
                  Glance(Iconsax.search_normal_1, 'Search without internet', _searched(g['vectors']), wide: true),
                ],
                if ((g.number('trips') ?? 0) > 0)
                  Glance(
                    Iconsax.people,
                    'Who needs it',
                    '${_one(g.number('trips')!, 'trips')}${next == null ? '' : ', the next from ${day(next)}'}',
                    wide: true,
                  ),
                if (due.isNotEmpty) Glance(Iconsax.task_square, 'To do', _list(due), wide: true),
                if (g.time('waits_until') case final t? when g['state'] == 'aside' || due.isNotEmpty) Glance(Iconsax.timer_1, 'Next try', coming(t), wide: true),
              ]),
            ],
          ),
        ),
        SettingsGroup(
          title: 'What you can do',
          children: [
            DoRow(
              icon: Iconsax.flash_1,
              title: step == null ? 'Build now' : 'Under way',
              subtitle: step == null
                  ? (due.isEmpty ? 'Nothing is due: what is there is looked through' : 'One step, before its turn')
                  : '${_at(step)}, begun ${ago(step.time('at'))}',
              busy: step != null,
              run: () async {
                HapticFeedback.selectionClick();
                await send(() => DevApi.instance.post('/guides/$id/build', const <String, Object?>{}));
              },
            ),
            if (step == null && !empty)
              DoRow(
                icon: Iconsax.refresh_circle,
                title: 'Read everything again',
                subtitle: 'Places, texts, videos and pictures from the start',
                run: () async {
                  if (!await confirmAction(
                    context,
                    icon: Iconsax.refresh_circle,
                    title: 'Read everything about $name again?',
                    message: 'It takes about as many questions to the models as a new guide. What is written stays until something better is there.',
                    confirmLabel: 'Read again',
                  )) {
                    return;
                  }
                  HapticFeedback.selectionClick();
                  await send(() => DevApi.instance.post('/guides/$id/build', const {'all': true}));
                },
              ),
            SwitchRow(
              icon: g.yes('paused') ? Iconsax.pause_circle : Iconsax.play_circle,
              title: 'Built by itself',
              subtitle: g.yes('paused') ? 'Off: only when you start it' : 'Whenever something is due',
              value: !g.yes('paused'),
              change: (on) => send(() => DevApi.instance.post('/guides/$id', {'paused': !on})),
            ),
            SwitchRow(
              icon: g.yes('hidden') ? Iconsax.eye_slash : Iconsax.eye,
              title: 'Shown to travellers',
              subtitle: g.yes('hidden') ? 'Off: Saarthi does not know it either' : 'On phones and in the answers',
              value: !g.yes('hidden'),
              sure: (on) async =>
                  on ||
                  await confirmAction(
                    context,
                    icon: Iconsax.eye_slash,
                    title: 'Hide the guide of $name?',
                    message: 'Nobody is offered it, Saarthi answers without it, and phones that have it put it away. It comes back as it was when you show it again.',
                    confirmLabel: 'Hide',
                  ),
              change: (on) => send(() => DevApi.instance.post('/guides/$id', {'hidden': !on})),
            ),
            if (!empty)
              DoRow(
                icon: Iconsax.trash,
                color: AppColors.error,
                title: 'Delete it',
                subtitle: 'With everything it was made from',
                run: () async {
                  if (!await confirmAction(
                    context,
                    icon: Iconsax.trash,
                    title: 'Delete the guide of $name?',
                    message: 'Its sections, facts, places and sources go, and phones put it away. '
                        '${g.yes('in_use') ? 'Somebody is going there, so a new one is built from the start.' : 'A new one is built when somebody goes there.'}',
                    confirmLabel: 'Delete',
                    destructive: true,
                  )) {
                    return;
                  }
                  await send(() => DevApi.instance.delete('/guides/$id'), 'The guide of $name is deleted');
                },
              ),
          ],
        ),
        SettingsGroup(
          title: 'Sections',
          children: [
            for (final s in d.rows('sections'))
              DevRow(
                icon: cardIcon(s['icon']),
                color: s['state'] == 'written' ? null : AppColors.offlineAccent,
                title: '${s['title']}',
                subtitle: _written(s),
                onTap: () async {
                  await context.push(Routes.devGuideSection(id, '${s['slug']}'));
                  await again();
                },
              ),
          ],
        ),
        if (steps.isNotEmpty)
          LongGroup(
            title: 'Steps',
            first: 5,
            children: [
              for (final s in steps)
                ListTile(
                  leading: StateMark(s.text('state'), size: 32),
                  title: Text([clock(s.time('at')), if (s.text('section') case final slug?) _name(d, slug)].join(', ')),
                  subtitle: Text(_brought(s), maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: Text(seconds(s.number('took_s')), style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  onTap: () => showQuickCard<void>(context, builder: (context) => _StepCard(s, name: name)),
                ),
            ],
          ),
        SettingsGroup(
          title: 'All that is kept',
          children: [
            for (final (what, icon, title, note) in [
              ('facts', Iconsax.document_text, 'Facts', '${count(g.number('facts'))}, each with where it is from'),
              ('places', Iconsax.location, 'Places', '${count(g.number('places'))}, ${count(g.number('cards'))} of them with a card'),
              ('videos', Iconsax.video_play, 'Videos', '${count(g.number('videos'))} watched'),
              ('sources', Iconsax.global, 'Sources', [for (final m in d.rows('made_from')) '${sourceKind(m.text('kind'))} ${m['n']}'].join(', ')),
              ('essentials', Iconsax.lifebuoy, 'Arrival and essentials', 'What a phone shows first'),
            ])
              DevRow(icon: icon, title: title, subtitle: note.isEmpty ? 'None yet' : note, onTap: () => context.push(Routes.devGuideRaw(id, what))),
          ],
        ),
        if (spent.isNotEmpty)
          SettingsGroup(
            title: 'What the steps cost',
            children: [
              for (final m in spent)
                Used(
                  title: modelName(m.text('model')),
                  figure: '${_one(m.number('calls') ?? 0, 'calls')}, ${count(m.number('tokens'))} tokens',
                  share: (m.number('tokens') ?? 0) / most,
                ),
            ],
          ),
      ];
    },
  );
}

/// Where a source comes from, by name.
String sourceKind(String? kind) => switch (kind) {
  'osm' => 'OpenStreetMap',
  'youtube' => 'Videos',
  'youtube_comment' => 'Comments',
  'official' => 'Official pages',
  'web' => 'Web pages',
  _ => plain(kind ?? 'unknown'),
};

String _name(Json town, String slug) => town.rows('sections').where((s) => s['slug'] == slug).firstOrNull?.text('title') ?? plain(slug);

String _written(Json s) {
  final facts = (s.number('facts') ?? 0).toInt(), known = facts == 0 ? 'nothing is known yet' : '${_one(facts, 'facts')} known';
  return switch (s['state']) {
    'written' => 'Version ${s['version']}, ${ago(s.time('updated_at'))}, from ${_one(facts, 'facts')}',
    'short' => 'Too short to show, $known',
    'first' => 'First words from an open source, $known',
    'waits' => 'Not written yet, $known',
    _ => 'Not written: ${facts == 0 ? known : 'only ${_one(facts, 'facts')}'}',
  };
}

/// "95 facts and 5 sections more".
String _brought(Json step) {
  final gained = step.part('gained');
  return step.text('error') ??
      switch (step['state']) {
        'asked' || 'running' => _at(step),
        'lost' => 'Broke off without a word',
        _ => gained.isEmpty
            ? (step.text('section') != null ? 'Written again' : 'Brought nothing new')
            : '${_list([for (final k in gained.keys) if (gained.number(k) case final n?) _one(n, _gains[k] ?? k)])} more',
      };
}

/// What a stage reports about itself.
String _got(String what, num n) => switch (what) {
  'version' => 'version $n',
  'bytes' => size(n),
  _ => '${count(n)} ${what.replaceAll('_', ' ')}',
};

/// One step: when and why, what it brought, and where its time went.
class _StepCard extends StatelessWidget {
  const _StepCard(this.step, {required this.name});

  final Json step;
  final String name;

  List<TimeBar> _bars() {
    final now = step.time('at') == null ? 0.0 : DateTime.now().difference(step.time('at')!).inMilliseconds / 1000;
    return [
      for (final s in step.rows('stages'))
        () {
          final from = (s.number('at') ?? 0).toDouble(), took = s.number('took_s')?.toDouble();
          final models = s.part('models'), got = s.part('got');
          return (
            name: _stages[s['stage']]?.$2 ?? plain('${s['stage']}'),
            by: [for (final k in got.keys) if (got.number(k) case final n? when n > 0) _got(k, n)].take(2).join(', '),
            from: from,
            to: from + (took ?? math.max(0, now - from)),
            second: models.isEmpty,
            dim: false,
            data: s,
          );
        }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final bars = _bars(), title = '$name, ${clock(step.time('at'))}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            StateMark(step.text('state')),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  Text(_brought(step), style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary)),
                ],
              ),
            ),
            IconButton(tooltip: 'As the server keeps it', icon: const Icon(Iconsax.document_code, size: 20), onPressed: () => showRaw(context, title, step)),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        GlanceGrid([
          Glance(Iconsax.message_question, 'Why', _why[step.text('why')] ?? step.text('why') ?? 'Its turn'),
          Glance(Iconsax.timer_1, 'Took', step.number('took_s') == null ? 'Not over yet' : seconds(step.number('took_s'))),
          Glance(Iconsax.cpu, 'Model calls', count(step.number('calls'))),
          Glance(Iconsax.text_block, 'Tokens', count(step.number('tokens'))),
        ]),
        if (bars.isNotEmpty) ...[const SizedBox(height: AppSpacing.lg), TimeBars(bars, names: const ('With a model', 'Without'))],
      ],
    );
  }
}

class GuideSectionPage extends StatelessWidget {
  const GuideSectionPage(this.id, this.slug, {super.key});

  final String id, slug;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Section',
    load: () async {
      final [section, town] = await Future.wait([DevApi.instance.get('/guides/$id/sections/$slug'), DevApi.instance.get('/guides/$id')]);
      return {...section, 'steps': town['steps']};
    },
    busy: (d) => d.rows('steps').any((s) => _open.contains(s['state'])),
    builder: (context, d, again) {
      final facts = d.rows('facts'), points = d.rows('points'), body = d.text('body');
      final step = d.rows('steps').where((s) => _open.contains(s['state'])).firstOrNull;
      return [
        DevCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconDisc(cardIcon(d['icon']), size: 48, color: d['state'] == 'written' ? null : AppColors.offlineAccent),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${d['title']}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text('${d['city']}. ${_written({...d, 'facts': facts.length})}', style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
              if (points.isNotEmpty) const SizedBox(height: AppSpacing.lg),
              for (final p in points) PointLine(icon: cardIcon(p['icon']), text: p.text('text') ?? '', maxLines: 3),
              if (body != null) ...[const SizedBox(height: AppSpacing.sm), InlineExpand(text: body, collapsedLines: 5)],
            ],
          ),
        ),
        SettingsGroup(
          children: [
            DoRow(
              icon: Iconsax.edit_2,
              title: step == null ? (d['state'] == 'few' ? 'Try to write it' : 'Write it again') : 'Under way',
              subtitle: step == null ? 'Only this section, from the facts below' : _at(step),
              busy: step != null,
              run: () async {
                HapticFeedback.selectionClick();
                try {
                  await DevApi.instance.post('/guides/$id/build', {'section': slug});
                } catch (e) {
                  if (context.mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
                }
                await again();
              },
            ),
          ],
        ),
        if (facts.isNotEmpty) LongGroup(title: '${_one(facts.length, 'facts')} it is written from', first: 12, children: [for (final f in facts) FactRow(f)]),
      ];
    },
  );
}

/// The file that lets a phone search the guide by meaning, and how many of its own prices and hours it found again when it was tried.
String _searched(Object? file) {
  if (file is! Map) return 'not made yet';
  final n = file['units'], found = file['found'], asked = file['asked'], bytes = file['bytes'];
  if (file['failed'] case final String why) return 'failed: $why';
  if (file['kept_back'] == true) return 'kept back: found only $found of $asked';
  return ['$n statements', if (bytes is num) size(bytes), if (asked is num && asked > 0) '$found of $asked questions found'].join(', ');
}
