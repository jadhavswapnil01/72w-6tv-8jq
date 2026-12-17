import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../alerts/area_alerts.dart';
import 'zones_v2.dart';

/// The colour of a zone level (null: not in force at that time).
Color zoneColor(ZoneLevel? level) => switch (level) {
  ZoneLevel.danger => const Color(0xFFDC2626),
  ZoneLevel.avoid => const Color(0xFFEA580C),
  ZoneLevel.caution => const Color(0xFFD97706),
  null => const Color(0xFF94A3B8),
};

String _time(BuildContext context, DateTime t) {
  final now = DateTime.now();
  final hm = MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(TimeOfDay.fromDateTime(t));
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = day.difference(today).inDays;
  return switch (diff) {
    0 => hm,
    1 => 'tomorrow $hm',
    _ => '$hm on ${t.day}/${t.month}',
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
  AlertFeedback? _said;
  bool _sending = false;

  Future<void> _feedback(AlertFeedback kind) async {
    if (_sending || _said != null) return;
    setState(() => _sending = true);
    final ok = await AreaAlerts.instance.feedback(widget.zone.id, kind);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (ok) _said = kind;
    });
    if (!ok) {
      AppFeedback.error(context, 'Could not send that. Check the connection and try again.');
    }
  }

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
    final color = zoneColor(level ?? z.level);
    final next = z.nextChange(at);
    final event = (_detail?['event'] as Map?)?.cast<String, Object?>();
    final sources = z.sources;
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
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: AppRadii.mdAll,
                  ),
                  child: Icon(cardIcon(z.icon), color: color, size: 24),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        z.title,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        z.categoryLabel,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                _Chip(
                  text: level == null
                      ? (widget.at == null ? 'Not in force now' : 'Not in force then')
                      : '${level.label}${widget.at == null ? ' now' : ''}',
                  color: zoneColor(level),
                  filled: level != null,
                ),
                if (z.checking)
                  _Chip(
                    text: 'Reported, being checked',
                    color: AppColors.info,
                    icon: Iconsax.search_status,
                  ),
                if (next != null)
                  _Chip(
                    text: next.$2 == null
                        ? 'Ends ${_time(context, next.$1)}'
                        : '${next.$2!.label} from ${_time(context, next.$1)}',
                    color: AppColors.textSecondary,
                    icon: Iconsax.clock,
                  ),
              ],
            ),
            if (z.summary case final summary?) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                summary,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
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
                    Icon(Iconsax.shield_tick, size: 18, color: AppColors.primary),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        advice,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.4,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (z.timed) ...[
              const _Heading('Through the day'),
              _DayStrip(zone: z, day: at),
            ],
            if (z.reasons.isNotEmpty) ...[
              const _Heading('Why'),
              for (final r in z.reasons)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: AppColors.textHint,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          r,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.4,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if ((event?['check'] as Map?)?.cast<String, Object?>()
                case final check?)
              _CheckCard(check: check, checking: z.checking),
            const _Heading('How Saarthi knows'),
            Text(
              [
                if (event?['n_sources'] case final num n when n > 0)
                  n == 1 ? 'One report' : '${n.toInt()} independent reports',
                if (z.checking) 'not confirmed yet' else 'confirmed',
                if (z.updatedAt case final u?) 'updated ${_ago(u)}',
              ].join(', '),
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            for (final s in sources.take(6))
              InkWell(
                borderRadius: AppRadii.smAll,
                onTap: () {
                  final uri = Uri.tryParse('${s['url'] ?? ''}');
                  if (uri != null && uri.hasScheme) {
                    unawaited(
                      launchUrl(uri, mode: LaunchMode.externalApplication),
                    );
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  child: Row(
                    children: [
                      Icon(Iconsax.link_2, size: 16, color: AppColors.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          '${s['title'] ?? s['name'] ?? s['kind'] ?? 'Source'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const _Heading('Was this right for you?'),
            _FeedbackRow(
              said: _said,
              busy: _sending,
              onSay: (k) => unawaited(_feedback(k)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Useful / Not relevant / Wrong: tunes which alerts this traveller gets, and a few "Wrong" answers
/// make Saarthi check the report again.
class _FeedbackRow extends StatelessWidget {
  const _FeedbackRow({
    required this.said,
    required this.busy,
    required this.onSay,
  });

  final AlertFeedback? said;
  final bool busy;
  final ValueChanged<AlertFeedback> onSay;

  @override
  Widget build(BuildContext context) {
    if (said case final s?) {
      final text = switch (s) {
        AlertFeedback.useful => 'Thanks. Saarthi keeps alerts like this coming.',
        AlertFeedback.notRelevant =>
          'Thanks. You will get fewer alerts like this.',
        AlertFeedback.wrong =>
          'Thanks. Saarthi will check this report again.',
      };
      return Row(
        children: [
          Icon(Iconsax.tick_circle, size: 18, color: AppColors.successText),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ),
        ],
      );
    }
    Widget option(AlertFeedback k, IconData icon, String label) => ActionChip(
      avatar: Icon(icon, size: 16, color: AppColors.textSecondary),
      label: Text(label),
      onPressed: busy ? null : () => onSay(k),
    );
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      children: [
        option(AlertFeedback.useful, Iconsax.like_1, 'Useful'),
        option(AlertFeedback.notRelevant, Iconsax.eye_slash, 'Not for me'),
        option(AlertFeedback.wrong, Iconsax.flag, 'This is wrong'),
      ],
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

class _Chip extends StatelessWidget {
  const _Chip({
    required this.text,
    required this.color,
    this.icon,
    this.filled = false,
  });

  final String text;
  final Color color;
  final IconData? icon;
  final bool filled;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 2, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: filled ? 0.16 : 0.08),
      borderRadius: AppRadii.pillAll,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
        ],
        Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    ),
  );
}

/// A day's 48 half hours, coloured by the zone's level, with a mark at the time shown.
class _DayStrip extends StatelessWidget {
  const _DayStrip({required this.zone, required this.day});

  final ZoneV2 zone;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final start = DateTime(day.year, day.month, day.day);
    final mark = (day.hour * 2 + (day.minute >= 30 ? 1 : 0));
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
            for (final l in ZoneLevel.values)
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

    Widget group(String title, IconData icon, Color color, List<String> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: AppSpacing.xs + 2),
            Text(
              title,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        for (final t in items)
          Padding(
            padding: const EdgeInsets.only(left: 22, bottom: AppSpacing.xs),
            child: Text(
              t,
              style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textPrimary),
            ),
          ),
      ],
    );

    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.lg),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.mdAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (known.isNotEmpty) group('What we know', Iconsax.tick_circle, AppColors.successText, known),
          if (unknown.isNotEmpty) ...[
            if (known.isNotEmpty) const SizedBox(height: AppSpacing.xs),
            group('What we do not know yet', Iconsax.search_status, AppColors.warningText, unknown),
          ],
          if (when.isNotEmpty)
            Text(when, style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}
