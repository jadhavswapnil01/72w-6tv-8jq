import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/location/geo.dart' show distanceM;
import '../../core/location/location_service.dart';
import '../../utils/app_colors.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../guide/guide_sheets.dart' show callNumber;
import '../near/near.dart' show metresText;
import 'zones_v2.dart';

/// The colour of a zone level (null: not in force at that time).
Color zoneColor(ZoneLevel? level) => switch (level) {
  ZoneLevel.danger => const Color(0xFFDC2626),
  ZoneLevel.avoid => const Color(0xFFEA580C),
  ZoneLevel.caution => const Color(0xFFD97706),
  null => const Color(0xFF94A3B8),
};

/// An area another screen wants shown on the map. The map takes it and clears it.
abstract final class ZoneOnMap {
  static final asked = ValueNotifier<ZoneV2?>(null);

  static void show(BuildContext context, ZoneV2 zone) {
    asked.value = zone;
    GoRouter.of(context).go(Routes.map);
  }
}

/// What is only good to know: a small mark to read, in no warning colour.
const pastColor = Color(0xFF64748B);

String _day(DateTime t) {
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  return switch (days) {
    < -1 => DateFormat('EEE d MMM').format(t),
    -1 => 'Tomorrow',
    0 => 'Today',
    1 => 'Yesterday',
    < 7 => '$days days ago',
    _ => DateFormat('d MMM').format(t),
  };
}

/// Where it lies, seen from the traveller. Null when it has no place, or theirs is not known.
String? _where(ZoneV2 z) {
  if (z.note) return null;
  if (z.wholeTown) return 'The whole town';
  final fix = LocationService.instance.lastFix.value;
  if (fix == null) return null;
  if (z.contains(fix.lat, fix.lon)) return z.past ? 'Where you are' : 'You are in it';
  final m = distanceM(fix.lat, fix.lon, z.center.latitude, z.center.longitude) - z.radius;
  return m < 50 ? 'Right beside you' : '${metresText(m)} from you';
}

/// Whom it concerns most, as an icon and a word each. "Most relevant after dark" among the [reasons] belongs here too.
List<(IconData, String)> _whom(ZoneV2 z) {
  final when = z.reasons.map((r) => RegExp('^Most relevant (.+)').firstMatch(r)?.group(1)).nonNulls.firstOrNull;
  return [
    if (when != null)
      (
        when.contains('dark') || when.contains('evening') ? Iconsax.moon : Iconsax.clock,
        '${when[0].toUpperCase()}${when.substring(1)}',
      )
    else if (z.who.contains('night'))
      (Iconsax.moon, 'After dark'),
    for (final w in z.who)
      if (const {
            'women': (Iconsax.woman, 'Women'),
            'foreigners': (Iconsax.global, 'Visitors from abroad'),
            'children': (Icons.child_care_rounded, 'Children'),
            'alone': (Iconsax.user, 'People alone'),
            'two-wheelers': (Icons.two_wheeler_rounded, 'Two-wheelers'),
            'drivers': (Iconsax.car, 'Drivers'),
            'walkers': (Icons.directions_walk_rounded, 'People on foot'),
            'swimmers': (Icons.pool_rounded, 'Swimmers'),
          }[w]
          case final known?)
        known,
  ];
}

String _time(BuildContext context, DateTime t) {
  final now = DateTime.now();
  final hm = MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(TimeOfDay.fromDateTime(t)).replaceFirst(RegExp(r':00(?= [AP]M)'), '');
  final diff = DateTime(t.year, t.month, t.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  return switch (diff) {
    0 => hm,
    1 => 'Tomorrow, $hm',
    _ => DateFormat('d MMM').format(t),                // the hour says nothing about something days away
  };
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 2) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} days ago';
}

/// Opens what Saarthi knows about a zone: how strong it is now and later today, why, and who
/// reported it.
Future<void> showZoneSheet(BuildContext context, ZoneV2 zone, {DateTime? at}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(child: ZoneDetails(zone: zone, at: at)),
    );

/// What Saarthi knows about a zone, in a bottom sheet (the map) or a page ([padding] given: an
/// alert tapped in the notification shade).
class ZoneDetails extends StatefulWidget {
  const ZoneDetails({
    super.key,
    required this.zone,
    this.at,
    this.padding,
    this.detail,
  });

  final ZoneV2 zone;
  final DateTime? at;

  /// The server's detail when the caller already has it (then it is not fetched again).
  final Map<String, Object?>? detail;

  /// Set on a page: the scroll padding, and no height limit.
  final EdgeInsets? padding;

  @override
  State<ZoneDetails> createState() => _ZoneDetailsState();
}

class _ZoneDetailsState extends State<ZoneDetails> {
  Map<String, Object?>? _detail;

  @override
  void initState() {
    super.initState();
    _detail = widget.detail;
    if (_detail == null && widget.padding == null) unawaited(_loadDetail());
  }

  @override
  void didUpdateWidget(ZoneDetails old) {
    super.didUpdateWidget(old);
    if (widget.detail != null && widget.detail != old.detail) _detail = widget.detail;
  }

  Future<void> _loadDetail() async {
    try {
      final d = await ZonesV2Store.instance.detail(widget.zone.id);
      if (mounted && d != null) setState(() => _detail = d);
    } catch (_) {
      // offline: the sheet shows what the phone has
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = _detail == null ? widget.zone : ZoneV2({...widget.zone.json, ..._detail!});
    final now = DateTime.now();
    final at = widget.at ?? now;
    final level = z.levelAt(at);
    final color = z.goodToKnow ? pastColor : zoneColor(level ?? z.level);
    final next = z.goodToKnow ? null : z.nextChange(at);
    final event = (_detail?['event'] as Map?)?.cast<String, Object?>();
    final sources = z.sources;
    final confidence = z.confidence ?? (z.checking ? 0.4 : 0.8);
    final glance = <Glance>[
      if (z.goodToKnow) ...[
        if (z.validFrom case final from?)
          Glance(Iconsax.calendar_1, z.past ? 'Happened' : 'In the news', _day(from), color: pastColor),
        z.past
            ? Glance(Iconsax.tick_circle, 'Now', 'It is over', color: AppColors.successText)
            : Glance(Iconsax.tick_circle, 'Places to avoid', 'None', color: AppColors.successText),
      ] else
        Glance(
          _levelIcon(level),
          widget.at == null ? 'Now' : 'At that time',
          level?.label ?? 'Not in force',
          color: zoneColor(level),
        ),
      if (next != null)
        Glance(
          Iconsax.clock,
          next.$2 == null ? 'Until' : _time(context, next.$1),
          next.$2 == null ? _time(context, next.$1) : next.$2!.label,
          color: AppColors.textSecondary,
        )
      else if (z.validUntil case final until? when level != null)
        Glance(Iconsax.clock, 'Until', _time(context, until.toLocal()), color: AppColors.textSecondary),
      if (_where(z) case final where?) Glance(Iconsax.location, 'Where', where, color: AppColors.textSecondary),
      if (z.validFrom case final from? when !z.goodToKnow && !z.history)
        Glance(
          Iconsax.calendar_1,
          from.isAfter(now) ? 'Begins' : 'Since',
          _day(from),
          color: AppColors.textSecondary,
        ),
    ];
    // The day, the hours, whom it concerns and the papers have their own places on this card.
    final reasons = [
      for (final r in z.reasons)
        if (!RegExp(r'^(Happened once|In the news|Most relevant|(Since )?(Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d)').hasMatch(r) &&
            (sources.isEmpty || !r.startsWith('Reported by')))
          r,
    ];
    final whom = _whom(z);
    // "Theft and snatching: Clock Tower market" is a kind and a place, and each has its own line here.
    final cut = z.title.indexOf(': ');
    final (sort, name) = cut < 0
        ? (z.categoryLabel, z.title)
        : (z.title.substring(0, cut), '${z.title[cut + 2].toUpperCase()}${z.title.substring(cut + 3)}');
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: widget.padding != null
            ? double.infinity
            : MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: SingleChildScrollView(
        padding: widget.padding ??
            const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.xl,
            ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconDisc(cardIcon(z.icon), color: color, size: 48),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              [
                                if (sort != name) sort,
                                z.goodToKnow
                                    ? 'good to know'
                                    : z.checking
                                    ? 'being checked'
                                    : (z.history ? 'from past news' : 'confirmed'),
                              ].join('  ·  '),
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          SegmentMeter(
                            value: confidence,
                            color: z.checking ? AppColors.info : AppColors.successText,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            GlanceGrid(glance),
            if (z.advice case final advice?)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: AppSpacing.md),
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: AppRadii.mdAll,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    IconDisc(Iconsax.shield_tick, size: 30, iconSize: 16),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'What to do',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            advice,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.4,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          if (_helpline(advice) case final number?)
                            Padding(
                              padding: const EdgeInsets.only(top: AppSpacing.sm),
                              child: FilledButton.tonalIcon(
                                onPressed: () => unawaited(callNumber(context, number, number)),
                                icon: const Icon(Iconsax.call, size: 16),
                                label: Text('Call $number'),
                                style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (z.summary case final summary?) ...[
              const _Heading('What happened'),
              InlineExpand(
                text: summary,
                collapsedLines: 2,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
            if (reasons.isNotEmpty) ...[
              if (z.goodToKnow || z.summary != null) const SizedBox(height: AppSpacing.md) else const _Heading('Why'),
              for (final r in reasons.take(3)) PointLine(icon: _reasonIcon(r), text: r),
              if (reasons.length > 3)
                DetailsLink(
                  label: '${reasons.length - 3} more',
                  onTap: () => _showAll(context, 'Why', [
                    for (final r in reasons) PointLine(icon: _reasonIcon(r), text: r, maxLines: 6),
                  ]),
                ),
            ],
            if (whom.isNotEmpty) ...[
              const _Heading('Matters most'),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [for (final (icon, word) in whom) _Whom(icon, word)],
              ),
            ],
            if (z.timed) ...[
              const _Heading('Through the day'),
              _DayStrip(zone: z, day: at),
            ],
            if ((event?['check'] as Map?)?.cast<String, Object?>()
                case final check?)
              _CheckCard(check: check, checking: z.checking),
            if (sources.isNotEmpty) _Papers(sources),
            if (widget.padding != null && !z.note) ...[
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => ZoneOnMap.show(context, z),
                  icon: const Icon(Iconsax.map_1, size: 18),
                  label: const Text('Show on map'),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.xs,
              children: [
                Icon(Iconsax.refresh, size: 14, color: AppColors.textSecondary),
                Text(
                  z.updatedAt == null ? 'Kept up to date' : 'Updated ${_ago(z.updatedAt!)}',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            HelpfulBar(
              place: SmartPlace.zone,
              subject: '${z.id}',
              about: '${z.id}',
              label: 'Was this right for you?',
              shown: () => {
                'title': z.title,
                'about': z.categoryLabel,
                'level': level?.label,
                'checking': z.checking,
                'past': z.past,
                if (z.note) 'note': true,
                'reasons': reasons,
              },
            ),
          ],
        ),
      ),
    );
  }
}

IconData _levelIcon(ZoneLevel? level) => switch (level) {
  ZoneLevel.danger => Iconsax.danger,
  ZoneLevel.avoid => Iconsax.forbidden_2,
  ZoneLevel.caution => Iconsax.warning_2,
  null => Iconsax.tick_circle,
};

/// A helpline named in an advice ("Report fraud on 1930"): one tap instead of a number to remember.
String? _helpline(String advice) => RegExp(r'\b(?:on|call|dial) (\d{3,5})\b', caseSensitive: false).firstMatch(advice)?.group(1);

/// An icon for a reason, from what it is about (news, traffic, police, weather, people).
IconData _reasonIcon(String r) {
  final t = r.toLowerCase();
  if (RegExp(r'^(since )?(mon|tue|wed|thu|fri|sat|sun) \d').hasMatch(t)) return Iconsax.calendar_1;
  if (RegExp(r'^(reported by|only) ').hasMatch(t)) return Iconsax.document_text;
  if (RegExp(r'^\d+ .+ reported here ').hasMatch(t)) return Iconsax.repeat;
  if (RegExp(r'traffic|slower|road|jam|blocked').hasMatch(t)) return Iconsax.car;
  if (RegExp(r'police|official|government|collector|authority|alert from').hasMatch(t)) {
    return Iconsax.shield_security;
  }
  if (RegExp(r'rain|flood|storm|weather|wind|landslide').hasMatch(t)) return Iconsax.cloud_drizzle;
  if (RegExp(r'news|report|paper|channel').hasMatch(t)) return Iconsax.document_text;
  if (RegExp(r'sos|traveller|people|crowd|users').hasMatch(t)) return Iconsax.people;
  if (RegExp(r'video|youtube').hasMatch(t)) return Iconsax.video_play;
  if (RegExp(r'night|dark|evening').hasMatch(t)) return Iconsax.moon;
  return Iconsax.info_circle;
}

void _showAll(BuildContext context, String title, List<Widget> children) => unawaited(
  showQuickCard<void>(
    context,
    builder: (_) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.md),
        ...children,
      ],
    ),
  ),
);

/// Whom an area concerns, or when.
class _Whom extends StatelessWidget {
  const _Whom(this.icon, this.word);

  final IconData icon;
  final String word;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.pillAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AppColors.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              word,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

DateTime? _printed(Map<String, Object?> source) => DateTime.tryParse('${source['published_at'] ?? ''}')?.toLocal();

/// The publisher's name; the site's when that is not known.
String _outlet(Map<String, Object?> source) {
  final outlet = '${source['outlet'] ?? ''}'.trim();
  if (outlet.isNotEmpty) return outlet;
  final host = Uri.tryParse('${source['url'] ?? ''}')?.host.replaceFirst('www.', '') ?? '';
  return host.isEmpty || host == 'news.google.com' ? 'News report' : host;
}

/// Who says so: the papers by name and day, the newest first.
class _Papers extends StatelessWidget {
  const _Papers(this.sources);

  final List<Map<String, Object?>> sources;

  static const _shown = 2;

  @override
  Widget build(BuildContext context) {
    final all = [...sources]
      ..sort((a, b) => (_printed(b) ?? DateTime(2000)).compareTo(_printed(a) ?? DateTime(2000)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Heading('Who says so'),
        for (final s in all.take(_shown)) _SourceRow(s),
        if (all.length > _shown)
          DetailsLink(
            label: '${all.length - _shown} more',
            onTap: () => _showAll(context, 'Who says so', [for (final s in all.take(12)) _SourceRow(s)]),
          ),
      ],
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow(this.source);

  final Map<String, Object?> source;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse('${source['url'] ?? ''}');
    final open = uri != null && uri.hasScheme;
    final at = _printed(source);
    final said = '${source['title'] ?? source['name'] ?? ''}'.trim();
    final official = source['kind'] == 'official' || source['kind'] == 'authority';
    return InkWell(
      borderRadius: AppRadii.smAll,
      onTap: open ? () => unawaited(launchUrl(uri, mode: LaunchMode.externalApplication)) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          children: [
            IconDisc(official ? Iconsax.shield_security : Iconsax.document_text, size: 32, iconSize: 16),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _outlet(source),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                        ),
                      ),
                      if (at != null)
                        Text(
                          DateFormat('d MMM').format(at),
                          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                    ],
                  ),
                  if (said.isNotEmpty)
                    Text(
                      said,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary),
                    ),
                ],
              ),
            ),
            if (open) ...[
              const SizedBox(width: AppSpacing.sm),
              Icon(Iconsax.arrow_right_3, size: 14, color: AppColors.textSecondary),
            ],
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.sm),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
      ),
    ),
  );
}

class _DayStrip extends StatelessWidget {
  const _DayStrip({required this.zone, required this.day});

  final ZoneV2 zone;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final start = DateTime(day.year, day.month, day.day);
    final mark = (day.hour * 2 + (day.minute >= 30 ? 1 : 0));
    final used = {for (var i = 0; i < 48; i++) zone.levelAt(start.add(Duration(minutes: 30 * i + 15)))};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 26,
          child: Row(
            children: [
              for (var i = 0; i < 48; i++)
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 0.5),
                    decoration: BoxDecoration(
                      color: () {
                        final l = zone.levelAt(
                          start.add(Duration(minutes: 30 * i + 15)),
                        );
                        return l == null
                            ? AppColors.border.withValues(alpha: 0.6)
                            : zoneColor(l).withValues(alpha: 0.85);
                      }(),
                      borderRadius: BorderRadius.circular(2),
                      border: i == mark
                          ? Border.all(color: AppColors.textPrimary, width: 1.5)
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final h in const [0, 6, 12, 18, 24])
              Text(
                h == 24
                    ? ''
                    : MaterialLocalizations.of(context)
                          .formatTimeOfDay(TimeOfDay(hour: h, minute: 0))
                          .replaceAll(':00', ''),
                style: TextStyle(fontSize: 10.5, color: AppColors.textHint),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.md,
          runSpacing: 4,
          children: [
            for (final l in ZoneLevel.values.where(used.contains))
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: zoneColor(l),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    l.label,
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}


/// What the research agent found: what is known, what is not yet, and when it looks again.
class _CheckCard extends StatelessWidget {
  const _CheckCard({required this.check, required this.checking});

  final Map<String, Object?> check;
  final bool checking;

  List<String> _list(String key) => [
    for (final v in (check[key] as List?) ?? const [])
      if ('$v'.trim().isNotEmpty) '$v'.trim(),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final known = _list('known');
    final unknown = _list('unknown');
    if (known.isEmpty && unknown.isEmpty) return const SizedBox.shrink();
    final at = DateTime.tryParse('${check['at'] ?? ''}');
    final next = DateTime.tryParse('${check['next'] ?? ''}');
    final when = [
      if (at != null) 'Checked ${_ago(at)}',
      if (checking && next != null)
        next.isAfter(DateTime.now())
            ? 'checking again at ${TimeOfDay.fromDateTime(next.toLocal()).format(context)}'
            : 'checking again soon',
    ].join(', ');

    final total = known.length + unknown.length;
    final shownKnown = known.take(2).toList();
    final shownUnknown = unknown.take(1).toList();
    List<Widget> lines(List<String> k, List<String> u, int maxLines) => [
      for (final t in k)
        PointLine(icon: Iconsax.tick_circle, text: t, color: AppColors.successText, maxLines: maxLines),
      for (final t in u)
        PointLine(icon: Iconsax.message_question, text: t, color: AppColors.warningText, maxLines: maxLines),
    ];

    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.lg),
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.mdAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                checking ? Iconsax.search_status : Iconsax.verify,
                size: 16,
                color: checking ? AppColors.info : AppColors.successText,
              ),
              const SizedBox(width: AppSpacing.xs + 2),
              Expanded(
                child: Text(
                  checking ? 'Saarthi is checking this' : 'What Saarthi found',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
          if (when.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 22, top: 2, bottom: AppSpacing.sm),
              child: Text(when, style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
            ),
          ...lines(shownKnown, shownUnknown, 2),
          if (total > shownKnown.length + shownUnknown.length)
            DetailsLink(
              label: 'View details',
              onTap: () => _showAll(context, checking ? 'Saarthi is checking this' : 'What Saarthi found', [
                if (when.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.md),
                    child: Text(when, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                  ),
                ...lines(known, unknown, 8),
              ]),
            ),
        ],
      ),
    );
  }
}
