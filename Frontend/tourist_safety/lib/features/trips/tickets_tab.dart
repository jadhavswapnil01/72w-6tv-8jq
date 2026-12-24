// lib/features/trips/tickets_tab.dart
//
// Every ticket and booking of the trip, as a ticket: from where to where, when, the seat, the number to show. The next one first.
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import 'day_line.dart';
import 'money.dart';
import 'rail.dart';
import 'trip_next_up.dart';
import 'trip_plan.dart';
import 'trip_widgets.dart';

/// What somebody has to show there: a ticket, a booking.
bool isTicket(TripItem it) =>
    it.ref != null || it.seat != null || it.locked || (it.kind == ItemKind.travel && it.number != null && (it.mode?.ticketed ?? false));

class TicketsPart extends StatelessWidget {
  const TicketsPart({super.key, required this.items, required this.rail, required this.now, required this.onOpen, this.onImport});

  final List<TripItem> items;
  final Map<String, RailTicket> rail;
  final DateTime now;
  final ValueChanged<TripItem> onOpen;
  final VoidCallback? onImport;

  static bool _used(TripItem it, DateTime now) => it.status == 'cancelled' || it.mark != null || (itemEnd(it)?.isBefore(now) ?? false);

  @override
  Widget build(BuildContext context) {
    final all = [
      for (final i in items)
        if (isTicket(i)) i,
    ];
    final ahead = [
          for (final i in all)
            if (!_used(i, now)) i,
        ],
        used = [
          for (final i in all.reversed)
            if (_used(i, now)) i,
        ];
    var order = 0;
    Widget ticket(TripItem it, {bool old = false}) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Entrance(
        order: order++,
        child: TicketCard(item: it, rail: rail[it.id], now: now, used: old, onTap: () => onOpen(it)),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (all.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
            child: Column(
              children: [
                const IconDisc(Icons.confirmation_number_outlined, size: 64),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'No tickets yet',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(
                  'Trains, flights, buses and hotels, all in one place',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, height: 1.4, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        for (final it in ahead) ticket(it),
        if (onImport != null)
          FilledButton.tonalIcon(
            onPressed: onImport,
            icon: const Icon(Iconsax.document_upload, size: 18),
            label: Text(all.isEmpty ? 'Add tickets' : 'Add another'),
          ),
        if (used.isNotEmpty) ...[PartTitle(ahead.isEmpty && onImport == null ? 'Tickets' : 'Used'), for (final it in used) ticket(it, old: true)],
      ],
    );
  }
}

class TicketCard extends StatelessWidget {
  const TicketCard({super.key, required this.item, required this.now, required this.onTap, this.rail, this.used = false});

  final TripItem item;
  final RailTicket? rail;
  final DateTime now;
  final bool used;
  final VoidCallback onTap;

  (String, IconData, Color)? get _state {
    final t = rail;
    return switch (item.status) {
      'cancelled' => ('Cancelled', Icons.close_rounded, AppColors.errorText),
      _ when used => null,
      'confirmed' => ('Confirmed', Icons.check_rounded, AppColors.successText),
      'rac' => ('RAC, you may board', Icons.airline_seat_recline_normal_rounded, AppColors.successText),
      'waitlist' when t?.chart != null && !t!.chartMade(now) => (
        'Waiting, chart ${whenShort(t.chart!, now)}',
        Icons.hourglass_top_rounded,
        AppColors.warningText,
      ),
      'waitlist' when t?.chart != null => ('Chart is made: check it', Icons.fact_check_outlined, AppColors.warningText),
      'waitlist' => ('Waiting list', Icons.hourglass_top_rounded, AppColors.warningText),
      _ when t != null => ('Is it confirmed?', Icons.help_outline_rounded, AppColors.primary),
      _ => null,
    };
  }

  static String _clock(String? v) => hasClock(v) ? clockText(v) : '';
  static String _day(String? v) => switch (tripDay(v)) {
    null => '',
    final d => DateFormat('EEE d MMM').format(d),
  };

  Widget _end(String name, String? at, {bool right = false}) => Expanded(
    child: Column(
      crossAxisAlignment: right ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Text(
          _clock(at).isEmpty ? _day(at) : _clock(at),
          textAlign: right ? TextAlign.end : TextAlign.start,
          style: TextStyle(fontSize: 19, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
        Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: right ? TextAlign.end : TextAlign.start,
          style: TextStyle(fontSize: 12.5, height: 1.3, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
        ),
        if (_clock(at).isNotEmpty) Text(_day(at), style: TextStyle(fontSize: 12, height: 1.4, color: AppColors.textSecondary)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final it = item, leg = it.kind == ItemKind.travel, stay = it.kind == ItemKind.stay, state = _state, takes = durationText(it.start, it.end);
    final from = leg ? it.from?.name ?? '' : (stay ? 'Check-in' : it.place?.city ?? 'Entry'), to = leg ? it.to?.name ?? '' : 'Check-out';
    final both = leg || (stay && it.end != null);
    final facts = [if (it.seat != null) (leg ? 'Seat' : 'Room', it.seat!) else if (it.price != null) ('Price', rupees(it.price!))];
    final edge = Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6);
    return Opacity(
      opacity: used ? 0.62 : 1,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        shape: _TicketShape(
          notch: 7,
          tear: it.ref == null && facts.isEmpty ? null : 58,
          side: BorderSide(color: edge),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        IconDisc(it.icon, size: 32, color: kindColor(it.kind)),
                        const SizedBox(width: AppSpacing.sm + 2),
                        Expanded(
                          child: Text(
                            it.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14.5, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                          ),
                        ),
                      ],
                    ),
                    if (state != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.sm),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TripChip(state.$1, icon: state.$2, color: state.$3),
                        ),
                      ),
                    if (it.start != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _end(from, it.start),
                          if (both)
                            SizedBox(
                              width: 74,
                              child: Column(
                                children: [
                                  const SizedBox(height: 4),
                                  Icon(leg ? Icons.arrow_forward_rounded : Icons.nights_stay_outlined, size: 17, color: AppColors.textSecondary),
                                  if (takes != null && leg)
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(takes, maxLines: 1, style: TextStyle(fontSize: 11, height: 1.5, color: AppColors.textSecondary)),
                                    )
                                  else if (!leg && tripDay(it.end) != null)
                                    Text(switch (daysBetween(tripDay(it.start)!, tripDay(it.end)!)) {
                                      1 => '1 night',
                                      final n => '$n nights',
                                    }, style: TextStyle(fontSize: 11, height: 1.5, color: AppColors.textSecondary)),
                                ],
                              ),
                            ),
                          if (both) _end(to, it.end, right: true),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (it.ref != null || facts.isNotEmpty)
                SizedBox(
                  height: 58,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                    child: Row(
                      children: [
                        for (final (k, v) in facts)
                          Flexible(
                            child: Padding(
                              padding: const EdgeInsets.only(right: AppSpacing.lg),
                              child: _Fact(k, v),
                            ),
                          ),
                        if (facts.isEmpty) const Spacer(),
                        if (it.ref != null)
                          Flexible(
                            flex: 2,
                            child: InkWell(
                              borderRadius: AppRadii.smAll,
                              onTap: () async {
                                final messenger = ScaffoldMessenger.maybeOf(context);
                                await Clipboard.setData(ClipboardData(text: it.ref!));
                                if (messenger != null) AppFeedback.showOn(messenger, '${it.ref} copied', kind: FeedbackKind.success);
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: _Fact(
                                      it.mode == TravelMode.train || it.mode == TravelMode.flight ? 'PNR' : 'Booking',
                                      it.ref!,
                                      wide: true,
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Icon(Iconsax.copy, size: 15, color: AppColors.primary),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.name, this.value, {this.wide = false});

  final String name, value;

  /// A number somebody reads out.
  final bool wide;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        name,
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: 11, height: 1.3, color: AppColors.textSecondary),
      ),
      Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
        style: TextStyle(
          fontSize: wide ? 15.5 : 14,
          height: 1.3,
          letterSpacing: wide ? 0.6 : 0,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
      ),
    ],
  );
}

/// A card with a notch on both sides and a dashed line between them, [tear] above its lower edge.
class _TicketShape extends ShapeBorder {
  const _TicketShape({required this.notch, required this.tear, required this.side});

  final double notch;
  final double? tear;
  final BorderSide side;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final card = Path()..addRRect(AppRadii.lgAll.toRRect(rect));
    if (tear == null) return card;
    final y = rect.bottom - tear!;
    final cuts = Path()
      ..addOval(Rect.fromCircle(center: Offset(rect.left, y), radius: notch))
      ..addOval(Rect.fromCircle(center: Offset(rect.right, y), radius: notch));
    return Path.combine(PathOperation.difference, card, cuts);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final line = side.toPaint()..style = PaintingStyle.stroke;
    canvas.drawPath(getOuterPath(rect), line);
    if (tear == null) return;
    final y = rect.bottom - tear!;
    for (var x = rect.left + notch + 6; x < rect.right - notch - 6; x += 8) {
      canvas.drawLine(Offset(x, y), Offset(x + 4, y), line);
    }
  }

  @override
  ShapeBorder scale(double t) => _TicketShape(notch: notch * t, tear: tear == null ? null : tear! * t, side: side.scale(t));
}
