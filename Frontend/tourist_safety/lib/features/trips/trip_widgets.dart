import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import 'trip_plan.dart';

/// The colour of an item's kind: legs in the primary colour, stays in violet, visits in teal-green.
Color kindColor(ItemKind k) => switch (k) {
  ItemKind.travel => AppColors.primary,
  ItemKind.stay => const Color(0xFF7C3AED),
  ItemKind.visit => const Color(0xFF0E9F6E),
};

/// A small rounded label: a seat, a PNR, a status.
class TripChip extends StatelessWidget {
  const TripChip(this.text, {super.key, this.icon, this.color, this.onTap});

  final String text;
  final IconData? icon;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.textSecondary;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.10), borderRadius: AppRadii.pillAll),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12.5, color: c), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c),
            ),
          ),
        ],
      ),
    );
    return onTap == null ? chip : InkWell(borderRadius: AppRadii.pillAll, onTap: onTap, child: chip);
  }
}

/// One leg, stay or visit as a card: the icon of how or what, the name, the times, the booking.
class TripItemCard extends StatelessWidget {
  const TripItemCard({super.key, required this.item, this.suggestions = const [], this.onTap, this.onSuggestion});

  final TripItem item;
  final List<TripSuggestion> suggestions;
  final VoidCallback? onTap;
  final ValueChanged<TripSuggestion>? onSuggestion;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = kindColor(item.kind);
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.sm + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconDisc(item.icon, color: color, size: 38),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: switch (item.kind) {
                      ItemKind.travel => _TravelBody(item: item),
                      ItemKind.stay => _StayBody(item: item),
                      ItemKind.visit => _VisitBody(item: item),
                    },
                  ),
                ],
              ),
              if (suggestions.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                for (final s in suggestions.take(3)) SuggestionRow(s: s, dense: true, onTap: () => onSuggestion?.call(s)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700),
  );
}

class _TravelBody extends StatelessWidget {
  const _TravelBody({required this.item});

  final TripItem item;

  @override
  Widget build(BuildContext context) {
    final dep = clockText(item.start), arr = clockText(item.end);
    final dur = durationText(item.start, item.end);
    final nextDay = tripDay(item.end) != null && tripDay(item.start) != null && tripDay(item.end)!.isAfter(tripDay(item.start)!);
    final status = item.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Title(item.label),
        const SizedBox(height: AppSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _Stop(time: dep, name: item.from?.name, code: item.from?.code)),
            Padding(
              padding: const EdgeInsets.only(top: 3, left: 4, right: 4),
              child: Column(
                children: [
                  Icon(Icons.arrow_forward_rounded, size: 16, color: AppColors.textSecondary),
                  if (dur != null)
                    Text(dur, style: TextStyle(fontSize: 10.5, color: AppColors.textSecondary)),
                ],
              ),
            ),
            Expanded(
              child: _Stop(
                time: arr.isEmpty ? '' : (nextDay ? '$arr +1' : arr),
                name: item.to?.name,
                code: item.to?.code,
                end: true,
              ),
            ),
          ],
        ),
        if (item.seat != null || item.ref != null || status != null || (item.mode?.own ?? false)) ...[
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (status == 'waitlist' || status == 'rac' || status == 'cancelled')
                TripChip(
                  status == 'waitlist' ? 'Waitlisted' : (status == 'rac' ? 'RAC' : 'Cancelled'),
                  icon: Icons.hourglass_bottom_rounded,
                  color: status == 'cancelled' ? AppColors.errorText : AppColors.warningText,
                )
              else if (status == 'confirmed')
                TripChip('Confirmed', icon: Icons.check_circle_outline, color: AppColors.successText),
              if (item.seat != null) TripChip(item.seat!, icon: Icons.event_seat_outlined),
              if (item.ref != null)
                TripChip(
                  item.ref!,
                  icon: Icons.confirmation_number_outlined,
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: item.ref!));
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(content: Text('Booking number copied')),
                    );
                  },
                ),
              if (item.mode?.own ?? false) TripChip(item.mode!.label, icon: item.mode!.icon, color: AppColors.primary),
            ],
          ),
        ],
      ],
    );
  }
}

class _Stop extends StatelessWidget {
  const _Stop({required this.time, this.name, this.code, this.end = false});

  final String time;
  final String? name;
  final String? code;
  final bool end;

  @override
  Widget build(BuildContext context) {
    final place = [?name, if (code != null && !(name ?? '').contains(code!)) code!].join(' · ');
    // No time yet (an own car, a day without a clock): the place itself is the headline.
    if (time.isEmpty) {
      return Column(
        crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(
            place.isEmpty ? 'Not set' : place,
            maxLines: 2,
            textAlign: end ? TextAlign.end : TextAlign.start,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: place.isEmpty ? AppColors.textHint : null),
          ),
        ],
      );
    }
    return _timed(place);
  }

  Widget _timed(String place) => Column(
    crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Text(time, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      Text(
        place,
        maxLines: 2,
        textAlign: end ? TextAlign.end : TextAlign.start,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, height: 1.3, color: AppColors.textSecondary),
      ),
    ],
  );
}

class _StayBody extends StatelessWidget {
  const _StayBody({required this.item});

  final TripItem item;

  @override
  Widget build(BuildContext context) {
    final a = tripDay(item.start), b = tripDay(item.end);
    final nights = a != null && b != null ? b.difference(a).inDays : null;
    final inAt = clockText(item.start), outAt = clockText(item.end);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Title(item.label),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (nights != null && nights > 0)
              TripChip('$nights night${nights == 1 ? '' : 's'}', icon: Icons.nights_stay_outlined, color: kindColor(ItemKind.stay)),
            if (inAt.isNotEmpty) TripChip('In $inAt', icon: Icons.login_rounded),
            if (b != null) TripChip('Out ${dayText(b)}${outAt.isEmpty ? '' : ', $outAt'}', icon: Icons.logout_rounded),
            if (item.ref != null) TripChip(item.ref!, icon: Icons.confirmation_number_outlined),
          ],
        ),
        if (item.place?.city != null || item.place?.address != null) ...[
          const SizedBox(height: 6),
          Text(
            item.place?.address ?? item.place!.city!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
        ],
      ],
    );
  }
}

class _VisitBody extends StatelessWidget {
  const _VisitBody({required this.item});

  final TripItem item;

  @override
  Widget build(BuildContext context) {
    final a = clockText(item.start), b = clockText(item.end);
    final when = a.isEmpty ? (item.start == null ? 'Any day' : 'Any time that day') : (b.isEmpty ? a : '$a to $b');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Title(item.label),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            TripChip(when, icon: Icons.schedule_rounded),
            if (item.place?.placeId != null) TripChip('In the guide', icon: Iconsax.book_1, color: kindColor(ItemKind.visit)),
            if (item.place != null && !item.place!.placed)
              TripChip('Not on the map', icon: Icons.location_off_outlined, color: AppColors.warningText),
          ],
        ),
      ],
    );
  }
}

/// A suggestion as one row: an icon, a title and its line.
class SuggestionRow extends StatelessWidget {
  const SuggestionRow({super.key, required this.s, this.onTap, this.dense = false});

  final TripSuggestion s;
  final VoidCallback? onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = s.warn ? AppColors.warningText : AppColors.primary;
    return InkWell(
      borderRadius: AppRadii.mdAll,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: dense ? 4 : 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconDisc(cardIcon(s.icon), color: c, size: dense ? 26 : 32),
            const SizedBox(width: AppSpacing.sm + 2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: dense ? 13 : 14, fontWeight: FontWeight.w600, height: 1.3),
                  ),
                  if (s.line.isNotEmpty && !dense)
                    Text(
                      s.line,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.3, color: AppColors.textSecondary),
                    ),
                ],
              ),
            ),
            if (onTap != null) Icon(Iconsax.arrow_right_3, size: 14, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }
}
