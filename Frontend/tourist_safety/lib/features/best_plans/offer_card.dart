// lib/features/best_plans/offer_card.dart
//
// A tour or a car by the day that somebody sells: what it costs for all of them, what is in it, and a tap to call or write.
// It was read on a page of theirs, so it says when, and a wrong number can be told.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../guide/guide_sheets.dart' show openPage;
import '../near/near_row.dart' show openDialer;
import 'best_plans.dart';

/// For how many a price is worked out. Holds until the app closes.
final travellers = ValueNotifier<int>(2);

/// How many go: minus, the number, plus.
class PeopleStepper extends StatelessWidget {
  const PeopleStepper({super.key});

  static const most = 12;

  void _set(int n) {
    if (n < 1 || n > most) return;
    HapticFeedback.selectionClick();
    travellers.value = n;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: travellers,
    builder: (context, n, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(tooltip: 'One fewer', onPressed: n > 1 ? () => _set(n - 1) : null, icon: const Icon(Iconsax.minus, size: 20)),
        Semantics(
          liveRegion: true,
          label: n == 1 ? 'one person' : '$n people',
          excludeSemantics: true,
          child: Row(
            children: [
              Icon(n == 1 ? Iconsax.user : Iconsax.people, size: 17, color: AppColors.primary),
              const SizedBox(width: AppSpacing.xs),
              SizedBox(
                width: 20,
                child: Text(
                  '$n',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
        ),
        IconButton(tooltip: 'One more', onPressed: n < most ? () => _set(n + 1) : null, icon: const Icon(Iconsax.add, size: 20)),
      ],
    ),
  );
}

IconData wayIcon(String how) => switch (how) {
  'bus' => Icons.directions_bus_outlined,
  'car' => Icons.directions_car_outlined,
  'jeep' => Icons.airport_shuttle_outlined,
  'auto' => Icons.electric_rickshaw_outlined,
  'walk' => Icons.directions_walk,
  'boat' => Icons.directions_boat_outlined,
  'train' => Icons.train_outlined,
  _ => Icons.tour_outlined,
};

class OfferCard extends StatefulWidget {
  const OfferCard(this.offer, {super.key, this.town, this.day, this.of = 0, this.onOwn, this.poster = false});

  final TourOffer offer;
  final String? town;

  /// For which day the message asks.
  final DateTime? day;

  /// How many places the plan has, to say how many of them it goes to.
  final int of;

  /// Goes to the same places without them.
  final VoidCallback? onOwn;

  /// It stands on a poster in front of them: nothing to report.
  final bool poster;

  @override
  State<OfferCard> createState() => _OfferCardState();
}

class _OfferCardState extends State<OfferCard> {
  /// Told as wrong: it does not stand there again until the app closes.
  static final _gone = <String>{};

  TourOffer get _o => widget.offer;

  String get _ask {
    final n = travellers.value, price = _o.prices.firstOrNull;
    return [
      'Hello, I would like to ask about "${_o.title}"${widget.town == null ? '' : ' in ${widget.town}'}',
      if (price != null) ' (${price.text} ${price.unit})',
      widget.day == null ? '.' : ' on ${DateFormat('EEEE d MMMM').format(widget.day!)}.',
      n == 1 ? ' It is for one person.' : ' We are $n people.',
      ' Is it available, and what is included in the price?',
    ].join();
  }

  Future<void> _write() async {
    HapticFeedback.selectionClick();
    final number = (_o.whatsapp ?? '').replaceAll(RegExp(r'\D'), '');
    final ok = await launchUrl(Uri.https('wa.me', '/$number', {'text': _ask}), mode: LaunchMode.externalApplication);
    if (!ok && mounted) AppFeedback.error(context, 'WhatsApp could not be opened.');
  }

  Future<void> _call() async {
    HapticFeedback.selectionClick();
    if (!await openDialer(_o.phone!) && mounted) AppFeedback.error(context, 'The phone could not be opened.');
  }

  Future<void> _wrong() async {
    final what = await showQuickCard<String>(
      context,
      padded: false,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'What is wrong?',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
              ),
            ),
          ),
          for (final (id, icon, title) in [
            if (_o.phone != null || _o.whatsapp != null) ('number', Iconsax.call_slash, 'The number does not work'),
            if (_o.prices.isNotEmpty) ('price', Iconsax.money_remove, 'The price is another one'),
            ('gone', Iconsax.close_circle, 'It is not offered any more'),
          ])
            ListTile(
              leading: Icon(icon, color: AppColors.primary),
              title: Text(title),
              onTap: () => Navigator.pop(context, id),
            ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
    if (what == null || !mounted) return;
    try {
      await BestPlansApi.instance.wrong(_o, what);
      if (!mounted) return;
      setState(() => _gone.add(_o.id));
      AppFeedback.show(context, 'Thank you. Two travellers saying so take it away for everyone.', kind: FeedbackKind.success);
    } catch (e) {
      debugPrint('[plans] not reported: $e');
      if (mounted) AppFeedback.error(context, e is ChatV2Exception ? e.message : 'That did not reach Saarthi. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_gone.contains(_o.id)) return const SizedBox(width: double.infinity);
    final o = _o, first = o.prices.firstOrNull, more = o.prices.skip(1).take(3).toList();
    final facts = [
      if (o.starts case final s?) (Iconsax.clock, s),
      if (widget.of > 0 && o.covers > 0)
        (Iconsax.location, 'Goes to ${o.covers == widget.of ? 'all ${widget.of}' : '${o.covers} of the ${widget.of}'} places'),
      if (widget.of == 0 && o.stops.isNotEmpty) (Iconsax.location, [for (final s in o.stops.take(8)) s.name].join(', ')),
      if (o.includes.isNotEmpty) (Iconsax.tick_circle, 'With ${o.includes.join(', ')}'),
      if (o.excludes.isNotEmpty) (Iconsax.minus_cirlce, 'Not in it: ${o.excludes.join(', ')}'),
    ];
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconDisc(wayIcon(o.how), size: 42),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      o.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    if (o.by ?? o.site case final by?) Text(by, style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary)),
                    if (o.government)
                      Row(
                        children: [
                          Icon(Icons.verified_outlined, size: 14, color: AppColors.successText),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            'Run by the state',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              if (!widget.poster)
                IconButton(
                  tooltip: 'Something is wrong',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => unawaited(_wrong()),
                  icon: Icon(Iconsax.flag, size: 18, color: AppColors.textSecondary),
                ),
            ],
          ),
          if (first != null) ...[
            const SizedBox(height: AppSpacing.md),
            _Price(first),
            for (final p in more)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: _Price(p, small: true),
              ),
          ],
          for (final (icon, text) in facts)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(icon, size: 15, color: AppColors.primary),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              if (o.phone != null)
                FilledButton.tonalIcon(onPressed: () => unawaited(_call()), icon: const Icon(Iconsax.call, size: 17), label: const Text('Call')),
              if (o.whatsapp != null)
                FilledButton.tonalIcon(
                  onPressed: () => unawaited(_write()),
                  icon: const Icon(Iconsax.message_text, size: 17),
                  label: const Text('WhatsApp'),
                ),
              if (o.url case final url? when o.phone == null && o.whatsapp == null)
                FilledButton.tonalIcon(
                  onPressed: () => unawaited(openPage(context, url)),
                  icon: const Icon(Iconsax.export_3, size: 16),
                  label: const Text('Their page'),
                ),
              if (widget.onOwn case final own?)
                OutlinedButton.icon(onPressed: own, icon: const Icon(Iconsax.routing_2, size: 17), label: const Text('On your own')),
            ],
          ),
          if (o.seenOn case final d? when !widget.poster)
            InkWell(
              borderRadius: AppRadii.smAll,
              onTap: o.url == null ? null : () => unawaited(openPage(context, o.url!)),
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xs),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Seen ${o.site == null ? '' : 'on ${o.site} '}on ${DateFormat('d MMM yyyy').format(d)}',
                        style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ),
                    if (o.url != null) ...[const SizedBox(width: AppSpacing.xs), Icon(Iconsax.export_3, size: 13, color: AppColors.primary)],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// What it costs, and what that is for all of them.
class _Price extends StatelessWidget {
  const _Price(this.price, {this.small = false});

  final OfferPrice price;
  final bool small;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: travellers,
    builder: (context, n, _) {
      final kind = [?price.car, if (price.seats case final s?) '$s seats'].join(', ');
      return Wrap(
        spacing: AppSpacing.md,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: price.text,
                  style: TextStyle(fontSize: small ? 14 : 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
                TextSpan(
                  text: '  ${price.unit}${kind.isEmpty ? '' : ' ($kind)'}',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          if (price.share(n) case final each?)
            Text(
              each,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
        ],
      );
    },
  );
}
