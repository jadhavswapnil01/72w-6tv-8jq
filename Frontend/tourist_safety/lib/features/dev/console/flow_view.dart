// lib/features/dev/console/flow_view.dart
//
// How one answer came about: what was asked, where its seconds went, what was decided on the way, what was shown. Anything
// tapped opens as the server keeps it; the whole flow can be copied.
import 'dart:math' as math;

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../feedback/thumbs.dart';
import 'dev_widgets.dart';

const _tasks = {
  'chat_look': 'Understands',
  'chat_quick': 'Writes',
  'chat_smart': 'Writes',
  'chat_best': 'Writes',
  'chat_vision': 'Looks and writes',
};
const _tools = {
  'nearby': 'Places nearby', 'web_search': 'Web', 'search_guide': 'City guide', 'place_info': 'One place', 'weather': 'Weather',
  'safety_check': 'Safety', 'trip_read': 'Their trip', 'trip_change': 'Change of the trip', 'plan_day': 'Plan of the day',
  'safe_route': 'Safest way', 'fare_check': 'Fare', 'price_check': 'Prices', 'app_action': 'Button', 'checklist': 'Checklist',
};

const _asks = {
  'near': 'Something close by', 'fact': 'A fact', 'idea': 'What to do', 'way': 'How to get there', 'plan': 'A plan', 'trip': 'Their trip',
  'app': 'The app', 'do': 'Do something', 'safety': 'Is it safe', 'trouble': 'Something went wrong', 'chat': 'Small talk', 'other': 'Something else',
};

/// What a question is about: "near" is "Something close by".
String askName(String? intent) => _asks[intent] ?? plain(intent ?? '');

/// "chat_look" is "Understands", "nearby" is "Places nearby".
String stepName(String? name) => _tasks[name] ?? _tools[name] ?? plain(name ?? '');

IconData featureIcon(String? feature) => switch (feature) {
  'near' => Iconsax.location,
  'import' => Iconsax.document_upload,
  'question' => Iconsax.message_question,
  'score' => Iconsax.shield_tick,
  _ => Iconsax.message_text,
};

Json _stepOf(Json flow, String name) => flow.rows('steps').firstWhere((s) => s['name'] == name, orElse: () => const {}).part('data');

class FlowPage extends StatelessWidget {
  const FlowPage(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Answer',
    load: () => DevApi.instance.get('/flows/$id'),
    actions: (d) => [
      Builder(
        builder: (context) => IconButton(
          tooltip: 'Copy everything',
          icon: const Icon(Iconsax.copy, size: 20),
          onPressed: () => copyRaw(context, d, what: 'The whole flow is copied'),
        ),
      ),
    ],
    builder: (context, d, again) => [if (d.part('said').isNotEmpty) SaidCard(d.part('said')), ...flowParts(context, d)],
  );
}

/// What somebody thought of it, in their words.
class SaidCard extends StatelessWidget {
  const SaidCard(this.said, {super.key});

  final Json said;

  @override
  Widget build(BuildContext context) {
    final up = said.yes('up');
    final (icon, label) = reasonOf(said.text('place'), said.text('reason')) ?? (up ? Iconsax.like_1 : Iconsax.dislike, up ? 'Helpful' : 'Not helpful');
    return DevCard(
      gap: AppSpacing.lg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconDisc(icon, color: up ? AppColors.success : AppColors.warning, size: 44),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                Text(
                  [clock(said.time('at')), if (said.text('app_version') case final v?) 'app ${v.split('+').first}'].join(' · '),
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                if (said.text('text') case final words?) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text('"$words"', style: TextStyle(height: 1.4, color: AppColors.textPrimary)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The reason that was tapped, as it stood on the phone.
(IconData, String)? reasonOf(String? place, String? reason) {
  for (final p in SmartPlace.values) {
    if (p.id != place) continue;
    for (final r in p.reasons) {
      if (r.id == reason) return (r.icon, r.label);
    }
  }
  return null;
}

List<Widget> flowParts(BuildContext context, Json flow) {
  final words = _stepOf(flow, 'words'), state = flow.part('state'), output = flow['output'];
  final asked = flow.text('asked') ?? flow.part('input').text('message') ?? flow.part('input').text('kind');
  final decisions = [for (final s in flow.rows('steps')) if (!const {'tool', 'words'}.contains(s['name'])) s];
  final result = flow.part('output'), cards = result.rows('cards'), screen = flow.part('shown');
  final text = output is String ? output : result['text'] is String ? result.text('text') : null;
  return [
    if (asked != null)
      DevCard(
        gap: AppSpacing.lg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(asked, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.35)),
            const SizedBox(height: AppSpacing.sm),
            Text(
              [
                clock(flow.time('at')),
                ?state.text('town'),
                if (flow.text('app_version') case final v?) 'app ${v.split('+').first}',
                if (flow.text('version') case final v?) 'server $v',
              ].where((t) => t.isNotEmpty).join(' · '),
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    if (words.isNotEmpty || flow.number('took_s') != null)
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
        child: GlanceGrid([
          if (words.isNotEmpty) Glance(Iconsax.timer_start, 'First words after', seconds(words.number('first'))),
          Glance(Iconsax.timer_1, 'All there after', seconds(words.number('all') ?? flow.number('took_s'))),
          if (words.isNotEmpty)
            Glance(
              Iconsax.pause_circle,
              'Longest pause',
              seconds(words.number('wait')),
              color: (words.number('wait') ?? 0) > 1 ? AppColors.warning : null,
            ),
          if (flow.text('model') case final m?) Glance(Iconsax.cpu, 'Written by', modelName(m)),
        ]),
      ),
    if (flow.rows('models').isNotEmpty || flow.rows('steps').any((s) => s['name'] == 'tool'))
      DevCard(padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.md), child: FlowTimeline(flow)),
    if (screen.isNotEmpty)
      SettingsGroup(
        title: 'On their screen',
        children: [
          for (final MapEntry(:key, :value) in screen.entries)
            if (value != null)
              DevRow(
                icon: null,
                title: plain(key),
                subtitle: value is Map ? value.keys.join(', ') : value is List ? '${value.length} of them' : '$value',
                lines: 4,
                onTap: value is Map || value is List ? () => showRaw(context, plain(key), value) : null,
              ),
        ],
      ),
    if (output != null)
      SettingsGroup(
        title: 'What was shown',
        children: [
          if (text != null && text.isNotEmpty) Padding(padding: const EdgeInsets.all(AppSpacing.lg), child: InlineExpand(text: text, collapsedLines: 5)),
          if (text == null)
            DevRow(
              icon: Iconsax.document_text,
              title: 'The result',
              subtitle: result.isEmpty ? '$output' : [for (final k in result.keys) if (result[k] != null) plain(k)].join(', '),
              onTap: () => showRaw(context, 'The result', output),
            ),
          if (cards.isNotEmpty)
            DevRow(
              icon: Iconsax.element_3,
              title: '${cards.length} ${cards.length == 1 ? 'card' : 'cards'}',
              subtitle: {for (final c in cards) c.text('title') ?? plain('${c['type']}')}.join(', '),
              onTap: () => showRaw(context, 'Cards', cards),
            ),
        ],
      ),
    if (decisions.isNotEmpty)
      SettingsGroup(
        title: 'What it decided',
        children: [
          for (final s in decisions)
            DevRow(
              icon: _look('${s['name']}').$1,
              title: _look('${s['name']}').$2,
              subtitle: _short('${s['name']}', s['data']),
              onTap: s['data'] == null ? null : () => showRaw(context, _look('${s['name']}').$2, s['data']),
            ),
        ],
      ),
    SettingsGroup(
      title: 'What it knew',
      children: [
        if (state.isNotEmpty)
          DevRow(
            icon: Iconsax.location,
            title: state.text('town') ?? 'The moment',
            subtitle: state.text('moment') ??
                [if (state.number('accuracy_m') case final m?) 'Position to ${m.round()} m', if (state.number('age_s') case final s?) '${seconds(s)} old'].join(', '),
            lines: 4,
            onTap: () => showRaw(context, 'What it knew', state),
          ),
        DevRow(icon: Iconsax.document_code, title: 'Everything', subtitle: 'As the server keeps it', onTap: () => showRaw(context, 'Everything', flow)),
      ],
    ),
  ];
}

(IconData, String) _look(String step) => switch (step) {
  'look' => (Iconsax.message_question, 'Understood'),
  'written' => (Iconsax.edit_2, 'What the model wrote first'),
  'nobody said' => (Iconsax.shield_cross, 'Put right: nobody said that'),
  'doubtful' => (Iconsax.shield_search, 'Read a second time'),
  'said but not done' => (Iconsax.close_circle, 'Said, but not done'),
  'not a place they named' => (Iconsax.location_cross, 'Not a place they named'),
  'found' => (Iconsax.search_normal_1, 'Found'),
  'broke off' => (Iconsax.warning_2, 'Broke off'),
  _ => (Iconsax.arrow_right_1, plain(step)),
};

String _short(String step, Object? data) {
  if (data is! Map) return '${data is List ? data.join(', ') : data ?? 'Not kept'}';
  final d = data.cast<String, Object?>();
  return switch (step) {
    'look' => [
      askName(d.text('intent')),
      ?d.text('depth'),
      ?d.text('kind'),
      if (d.text('around') case final a?) 'around $a',
      if (d.words('needs').isNotEmpty) 'needs ${d.words('needs').join(', ')}',
      if (d.yes('hard')) 'hard',
      if (d.yes('own')) 'read by our own model',
    ].join(' · '),
    'found' => [?d.text('kind'), '${d.rows('places').length} within ${d['within_m']} m'].join(' · '),
    _ => d.text('what') ?? d.text('around') ?? d.keys.join(', '),
  };
}

// ---- the timeline --------------------------------------------------------------------------------------------------------

/// One bar on a line of time. [second]: in the second colour. [dim]: overtaken or failed.
typedef TimeBar = ({String name, String? by, double from, double to, bool second, bool dim, Json data});

/// Every model call and every lookup on one line of time. A paler bar was overtaken or failed.
class FlowTimeline extends StatelessWidget {
  const FlowTimeline(this.flow, {super.key});

  final Json flow;

  List<TimeBar> _bars() {
    double n(Json j, String k) => (j.number(k) ?? 0).toDouble();
    return [
      for (final m in flow.rows('models'))
        (name: stepName(m.text('for')), by: modelName(m.text('model')), from: n(m, 'at'), to: n(m, 'at') + n(m, 'took'), second: false, dim: m['how'] != 'answered', data: m),
      for (final s in flow.rows('steps'))
        if (s['name'] == 'tool')
          (
            name: stepName(s.part('data').text('name') ?? 'lookup'),
            by: null,
            from: math.max(0, n(s, 'at') - n(s.part('data'), 'took')),
            to: n(s, 'at'),
            second: true,
            dim: s.part('data').part('result').containsKey('error'),
            data: s,
          ),
    ]..sort((a, b) => a.from.compareTo(b.from));
  }

  @override
  Widget build(BuildContext context) => TimeBars(
    _bars(),
    names: const ('Model', 'Lookup'),
    least: (flow.number('took_s') ?? 0.1).toDouble(),
    first: _stepOf(flow, 'words').number('first')?.toDouble(),
  );
}

/// What took how long, one under the other on the same line of time.
class TimeBars extends StatelessWidget {
  const TimeBars(this.bars, {super.key, required this.names, this.least = 0.1, this.first});

  final List<TimeBar> bars;

  /// What the first and the second colour stand for.
  final (String, String) names;

  /// The line goes on at least this long, in seconds.
  final double least;

  /// When the first words were there: a line from top to bottom.
  final double? first;

  @override
  Widget build(BuildContext context) {
    final end = bars.fold(least, (m, b) => math.max(m, b.to));
    final one = Tones.first(context), two = Tones.second(context), quiet = TextStyle(fontSize: 12, color: AppColors.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Where the seconds went', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.lg,
          runSpacing: AppSpacing.xs,
          children: [
            for (final (color, name) in [(one, names.$1), (two, names.$2)])
              Row(mainAxisSize: MainAxisSize.min, children: [Swatch(color), const SizedBox(width: 6), Text(name, style: quiet)]),
            if (first case final first?)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(width: 2, height: 14, child: CustomPaint(painter: _Marker(0.5, AppColors.textSecondary))),
                  const SizedBox(width: 6),
                  Text('First words ${seconds(first)}', style: quiet),
                ],
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Stack(
          children: [
            if (first case final first?) Positioned.fill(child: CustomPaint(painter: _Marker(first / end, AppColors.textSecondary))),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final b in bars)
                  InkWell(
                    borderRadius: AppRadii.smAll,
                    onTap: () => showRaw(context, [b.name, ?b.by].join(', '), b.data),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Semantics(
                        label: '${b.name}, from second ${b.from.toStringAsFixed(1)} to ${b.to.toStringAsFixed(1)}${b.dim ? ', not used' : ''}',
                        child: ExcludeSemantics(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(text: b.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                    TextSpan(text: '  ${b.to > b.from ? seconds(b.to - b.from) : 'time not kept'}${b.by == null ? '' : '  ${b.by}'}${b.dim ? '  not used' : ''}', style: quiet),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13.5, color: AppColors.textPrimary),
                              ),
                              const SizedBox(height: 5),
                              LayoutBuilder(
                                builder: (context, box) => Container(
                                  height: 8,
                                  width: math.max(4, (b.to - b.from) / end * box.maxWidth),
                                  margin: EdgeInsets.only(left: math.min(b.from / end * box.maxWidth, box.maxWidth - 4)),
                                  decoration: BoxDecoration(
                                    color: (b.second ? two : one).withValues(alpha: b.dim ? 0.35 : 1),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        Divider(height: AppSpacing.md, color: Theme.of(context).colorScheme.outlineVariant),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('0', style: quiet), Text(seconds(end), style: quiet)]),
      ],
    );
  }
}

/// A dashed line from top to bottom at [at] (0 to 1) of the width.
class _Marker extends CustomPainter {
  const _Marker(this.at, this.color);

  final double at;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    final x = (at * size.width).clamp(0.75, size.width - 0.75);
    for (var y = 0.0; y < size.height; y += 10) {
      canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 6, size.height)), paint);
    }
  }

  @override
  bool shouldRepaint(_Marker old) => old.at != at || old.color != color;
}
