// lib/features/trips/rail_card.dart
//
// A train ticket at a glance: is it certain, when is it, what comes back when it is cancelled, and what works when it does not confirm.
// It is looked up only when they tap for it: on railradar.in, or with an SMS to 139 whose reply they paste or share here.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../sos/sos_fallback.dart' show smsUri;
import 'rail.dart';
import 'trip_api.dart';
import 'trip_plan.dart';
import 'works_now_card.dart';

/// The ticket of [item] in a card of its own: from a question, a hint, or a reply that was shared.
Future<void> showRailTicket(BuildContext context, String? item) async {
  bool has(TripView? v) => v?.plan.items.any((i) => i.id == item) ?? false;
  var view = await TripApi.instance.kept();
  if (!has(view)) {
    try {
      view = await TripApi.instance.get();
    } catch (e) {
      debugPrint('[trip] ticket: $e');
    }
  }
  if (!context.mounted) return;
  if (!has(view)) return AppFeedback.show(context, 'This ticket is no longer on your trip', kind: FeedbackKind.info);
  await showQuickCard<void>(
    context,
    builder: (_) => _TicketSheet(view: view!, item: item!),
  );
}

class _TicketSheet extends StatefulWidget {
  const _TicketSheet({required this.view, required this.item});

  final TripView view;
  final String item;

  @override
  State<_TicketSheet> createState() => _TicketSheetState();
}

class _TicketSheetState extends State<_TicketSheet> {
  late TripView _view = widget.view;

  @override
  Widget build(BuildContext context) {
    final it = _view.plan.items.where((i) => i.id == widget.item).firstOrNull;
    if (it == null) return const SizedBox.shrink();
    final from = it.from?.name, to = it.to?.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconDisc(it.icon, size: 44),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(it.label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, height: 1.25)),
                  Text(
                    [whenText(it.start), if (from != null && to != null) '$from to $to'].where((x) => x.isNotEmpty).join('\n'),
                    style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        RailCard(item: it, ticket: _view.rail[it.id] ?? const RailTicket(), onChanged: (v) => setState(() => _view = v)),
      ],
    );
  }
}

class RailCard extends StatefulWidget {
  const RailCard({super.key, required this.item, required this.ticket, required this.onChanged, this.load, this.now});

  final TripItem item;
  final RailTicket ticket;

  /// The trip after a check.
  final ValueChanged<TripView> onChanged;

  /// Instead of the server, and the clock (drawings).
  final Future<RailWays> Function(String item)? load;
  final DateTime? now;

  @override
  State<RailCard> createState() => _RailCardState();
}

class _RailCardState extends State<RailCard> {
  final _pnr = TextEditingController();
  RailWays? _ways;
  RailFound? _found;
  bool _checking = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _pnr.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final w = await (widget.load ?? TripApi.instance.rail)(widget.item.id);
      if (mounted) setState(() => _ways = w);
    } catch (e) {
      debugPrint('[trip] ways: $e'); // without internet the rest of the card stands by itself
    }
  }

  Future<void> _check({String? text}) async {
    if (_checking) return;
    final typed = _pnr.text.trim();
    if (text == null && widget.ticket.sms == null && typed.length != 10) return setState(() => _problem = 'A PNR has 10 digits');
    setState(() {
      _checking = true;
      _problem = null;
    });
    try {
      final got = await TripApi.instance.railCheck(
        item: widget.item.id,
        text: text,
        pnr: widget.ticket.sms == null && typed.length == 10 ? typed : null,
      );
      if (!mounted) return;
      unawaited(HapticFeedback.lightImpact());
      setState(() => _found = got);
      widget.onChanged(got.view);
      unawaited(_load());
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) return setState(() => _problem = 'Copy the reply of 139 first, then tap here');
    await _check(text: text);
  }

  Future<void> _sms() async {
    if (!await launchUrl(smsUri(['139'], widget.ticket.sms!)) && mounted) {
      setState(() => _problem = 'Send "${widget.ticket.sms}" to 139 from your messages');
    }
  }

  ({IconData icon, Color color, String title, String? line}) _verdict(DateTime now) {
    final it = widget.item, t = widget.ticket, waiting = AppColors.warningText;
    return switch (it.status) {
      'confirmed' => (icon: Icons.check_circle_rounded, color: AppColors.successText, title: 'Confirmed', line: it.seat),
      'rac' => (
        icon: Icons.airline_seat_recline_normal_rounded,
        color: AppColors.successText,
        title: 'You may board',
        line: 'RAC: a shared berth until one gets free',
      ),
      'cancelled' => (icon: Icons.cancel_rounded, color: AppColors.errorText, title: 'Cancelled', line: 'You cannot board with this ticket'),
      'waitlist' when onlySome(it.seat) => (icon: Icons.groups_rounded, color: waiting, title: 'Only some have a seat', line: it.seat),
      'waitlist' when !t.chartMade(now) => (
        icon: Icons.hourglass_top_rounded,
        color: waiting,
        title: 'Not certain yet',
        line: t.chart == null ? 'The chart decides' : 'The chart decides, ${whenShort(t.chart!, now)}',
      ),
      'waitlist' when _found == null => (
        icon: Icons.fact_check_outlined,
        color: waiting,
        title: 'The chart is made',
        line: 'Check what became of your ticket',
      ),
      'waitlist' => (
        icon: Icons.event_busy_rounded,
        color: AppColors.errorText,
        title: 'Not confirmed',
        line: 'An e-ticket is cancelled by itself. You cannot board with it',
      ),
      _ => (icon: Icons.confirmation_number_outlined, color: AppColors.primary, title: 'Is it confirmed?', line: 'Check it once, and Saarthi knows'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now ?? DateTime.now(), it = widget.item, t = widget.ticket, v = _verdict(now);
    final open = it.status == 'waitlist' || it.status == 'rac' || it.status == null;
    final options = it.status == 'waitlist' || it.status == 'cancelled' ? _ways?.options ?? const <RailOption>[] : const <RailOption>[];
    final step = t.back.where((b) => now.isBefore(b.until)).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(color: v.color.withValues(alpha: 0.09), borderRadius: AppRadii.lgAll),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwapFade(
                child: Row(
                  key: ValueKey(v.title),
                  children: [
                    Icon(v.icon, size: 30, color: v.color),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            v.title,
                            style: TextStyle(fontSize: 16, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                          ),
                          if (v.line != null) Text(v.line!, style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (open && t.chart != null && tripTime(it.start) != null) ...[
                const SizedBox(height: AppSpacing.md),
                _ChartLine(now: now, points: [('Chart', t.chart!), ('Last chart', t.lastChart ?? t.chart!), ('Leaves', tripTime(it.start)!)]),
              ],
            ],
          ),
        ),
        if (open) ...[const SizedBox(height: AppSpacing.md), _checks()],
        if (options.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          WorksNow(options: options, title: it.status == 'waitlist' && !t.chartMade(now) ? 'If it does not confirm' : 'What works now'),
        ],
        if (it.status != 'cancelled' && t.back.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          Text(
            'If you cancel',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (t.back.length > 1)
            _MoneySteps(steps: t.back, now: now)
          else
            PointLine(
              icon: Icons.currency_rupee_rounded,
              text: step == null
                  ? 'Nothing comes back any more'
                  : 'All comes back but about \u20B9${step.flat} a person, until ${whenShort(step.until, now)}',
            ),
        ],
        if (it.status == 'confirmed' && t.boarding != null && now.isBefore(t.boarding!)) ...[
          const SizedBox(height: AppSpacing.md),
          PointLine(icon: Icons.edit_location_alt_outlined, text: 'Boarding station: change it until ${whenShort(t.boarding!, now)}, in RailOne'),
        ],
      ],
    );
  }

  Widget _checks() {
    final hasPnr = widget.ticket.sms != null, canAsk = _ways?.canAsk ?? false;
    final chip = OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!hasPnr) ...[
          TextField(
            controller: _pnr,
            keyboardType: TextInputType.number,
            maxLength: 10,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onSubmitted: (_) => unawaited(_check()),
            decoration: const InputDecoration(
              labelText: 'PNR, 10 digits on the ticket',
              counterText: '',
              prefixIcon: Icon(Icons.confirmation_number_outlined, size: 20),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (canAsk || !hasPnr)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _checking ? null : () => unawaited(_check()),
              icon: _checking
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(canAsk ? Icons.travel_explore_rounded : Icons.save_outlined, size: 18),
              label: Text(
                _checking
                    ? 'Looking'
                    : canAsk
                    ? 'Check for me'
                    : 'Save the PNR',
              ),
            ),
          ),
        if (canAsk)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: AppSpacing.xs),
            child: Text('Asks railradar.in with this PNR', style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
          ),
        if (!canAsk && !hasPnr) const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            if (hasPnr)
              OutlinedButton.icon(
                style: chip,
                onPressed: () => unawaited(_sms()),
                icon: const Icon(Icons.sms_outlined, size: 16),
                label: const Text('SMS to 139'),
              ),
            OutlinedButton.icon(
              style: chip,
              onPressed: _checking ? null : () => unawaited(_paste()),
              icon: const Icon(Icons.content_paste_rounded, size: 16),
              label: const Text('Paste the reply'),
            ),
          ],
        ),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
          alignment: Alignment.topLeft,
          child: _problem == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Semantics(
                    liveRegion: true,
                    child: PointLine(icon: Icons.info_outline_rounded, text: _problem!, color: AppColors.warningText, maxLines: 3),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Chart, last chart, departure: what is behind is filled.
class _ChartLine extends StatelessWidget {
  const _ChartLine({required this.now, required this.points});

  final DateTime now;
  final List<(String, DateTime)> points;

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.textSecondary.withValues(alpha: 0.3), next = points.indexWhere((p) => now.isBefore(p.$2));
    Widget half(bool shown, bool done) => Expanded(
      child: Container(
        height: 2,
        color: !shown
            ? Colors.transparent
            : done
            ? AppColors.primary
            : muted,
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, (name, at)) in points.indexed)
          Expanded(
            child: Column(
              children: [
                Row(
                  children: [
                    half(i > 0, !now.isBefore(at)),
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: now.isBefore(at) ? null : AppColors.primary,
                        border: Border.all(width: 2, color: now.isBefore(at) && i != next ? muted : AppColors.primary),
                      ),
                      child: now.isBefore(at) ? null : Icon(Icons.check_rounded, size: 9, color: AppColors.onPrimary),
                    ),
                    half(i < points.length - 1, i < points.length - 1 && !now.isBefore(points[i + 1].$2)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  name,
                  style: TextStyle(fontSize: 12, fontWeight: i == next ? FontWeight.w700 : FontWeight.w500, color: AppColors.textPrimary),
                ),
                Text(
                  whenShort(at, now, between: '\n'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, height: 1.3, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// How much of the fare comes back, falling step by step; the one that counts now stands out.
class _MoneySteps extends StatelessWidget {
  const _MoneySteps({required this.steps, required this.now});

  final List<MoneyBack> steps;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final on = steps.indexWhere((b) => now.isBefore(b.until)), at = on < 0 ? steps.length : on;
    final all = [
      for (final b in steps) (share: b.share, flat: b.flat, line: 'until\n${whenShort(b.until, now, between: '\n')}'),
      (share: 0, flat: 0, line: 'after\nthat'),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (i, s) in all.indexed)
          Expanded(
            child: Opacity(
              opacity: i < at ? 0.45 : 1,
              child: Padding(
                padding: EdgeInsets.only(right: i == all.length - 1 ? 0 : 6),
                child: Semantics(
                  label: '${i == at ? 'Now: ' : ''}${s.share} percent comes back, ${s.line.replaceAll('\n', ' ')}',
                  excludeSemantics: true,
                  child: Column(
                    children: [
                      Text(
                        s.flat > 0 ? 'All but \u20B9${s.flat}' : '${s.share} %',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: s.flat > 0 ? 12 : 13.5,
                          fontWeight: i == at ? FontWeight.w800 : FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 4 + 0.44 * s.share),
                        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.long,
                        curve: AppMotion.enter,
                        builder: (_, h, _) => SizedBox(
                          height: 48,
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              height: h,
                              decoration: BoxDecoration(
                                color: i == at ? AppColors.primary : AppColors.textSecondary.withValues(alpha: 0.22),
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 46,
                        child: Text(
                          s.line,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          style: TextStyle(fontSize: 11, height: 1.3, color: AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
