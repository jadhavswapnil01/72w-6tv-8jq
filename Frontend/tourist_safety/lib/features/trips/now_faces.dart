// lib/features/trips/now_faces.dart
//
// The card on top of the Trip page. It says one thing first, and which one depends on where the trip stands: before it, on the way to
// the station, on board, just arrived, at a place, with free time, for the night, over.
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../me/me_card.dart' show WayBar;
import '../me/me_state.dart';
import '../me/me_words.dart';
import '../me/timeline.dart' show metres;
import 'trip_next_up.dart';
import 'trip_plan.dart';
import 'trip_sections.dart';
import 'trip_widgets.dart';

/// What a button of the card does: the way to [NowFace.way], tick [NowFace.item], choose a bed, open the item, wake them before they
/// arrive, ask Saarthi [NowFace.ask], add something, make a story of the trip.
enum FaceDo { way, done, bed, open, wake, ask, add, show }

typedef FaceAction = ({FaceDo act, String label, IconData icon});

@immutable
class NowFace {
  const NowFace(
    this.icon,
    this.kicker,
    this.title, {
    this.line,
    this.hint,
    this.hintIcon = Iconsax.clock,
    this.late = false,
    this.lacks = false,
    this.live = false,
    this.part,
    this.from,
    this.to,
    this.item,
    this.way,
    this.ask,
    this.actions = const [],
  });

  final IconData icon;
  final String kicker, title;
  final String? line;

  /// The one thing to keep in mind: when to leave, what is first tomorrow. [late]: it is high time.
  final String? hint;
  final IconData hintIcon;
  final bool late;

  /// Something is missing: the sign stands out, the words stay calm.
  final bool lacks;

  /// Something is going on, not only planned.
  final bool live;

  /// How much of the way is behind them.
  final double? part;
  final String? from, to;
  final TripItem? item;
  final TripSpot? way;
  final String? ask;

  /// Two at most, the first one filled.
  final List<FaceAction> actions;
}

const FaceAction _way = (act: FaceDo.way, label: 'Directions', icon: Iconsax.routing_2);
const FaceAction _done = (act: FaceDo.done, label: 'Done', icon: Iconsax.tick_circle);
const FaceAction _bed = (act: FaceDo.bed, label: 'Pick a stay', icon: Iconsax.building);
const FaceAction _show = (act: FaceDo.show, label: 'Show it', icon: Iconsax.gallery);
const FaceAction _add = (act: FaceDo.add, label: 'Add something', icon: Iconsax.add);
FaceAction _ask(String label) => (act: FaceDo.ask, label: label, icon: Iconsax.magic_star);

/// A time of [MeState] (India's clock, marked as UTC) as the plan has its own, so that it can be compared with now.
DateTime? planClock(DateTime? t) => t == null ? null : DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);

/// The face for [now]. [me]: what Saarthi knows of them, when the sections were made with it.
/// [woken]: an alarm for where a journey ends is set.
NowFace faceOf(TripSections s, DateTime now, {MeState? me, bool Function(TripItem leg)? woken}) {
  final m = s.seen ? me : null;
  final next = s.next, town = m?.town?.name ?? s.now?.spot?.city ?? s.tonight?.place?.city ?? s.town ?? next?.spot?.city;
  String clock(DateTime t) => clockWords(t);
  bool placed(TripSpot? x) => x?.placed ?? false;
  final leaveBy = m?.next != null && m!.next!.item == next?.id ? planClock(m.next!.leaveBy) : null;

  if (s.stage == TripStage.over) {
    final places = [for (final (_, its) in s.earlier) ...its, ...s.today].where((i) => i.isSight && i.mark != TripMark.skipped).length;
    return NowFace(
      Iconsax.flag,
      'TRIP OVER',
      [if (s.days > 0) '${s.days} ${s.days == 1 ? 'day' : 'days'}', if (places > 0) '$places ${places == 1 ? 'place' : 'places'}'].join(', '),
      line: 'Welcome back',
      ask: 'Help me plan my next trip',
      actions: [if (places > 0) _show, _ask('Plan the next one')],
    );
  }
  if (s.stage == TripStage.open) {
    final to = [...s.towns, ...s.anyDay].map((i) => i.spot?.city ?? i.spot?.name).nonNulls.firstOrNull;
    return NowFace(
      Iconsax.calendar_1,
      'NO DATES YET',
      'When do you go?',
      line: 'Give it a day, or let Saarthi plan it',
      ask: 'Make a plan for my trip${to == null ? '' : ' to $to'}',
      actions: [_ask('Plan my days'), _add],
    );
  }
  if (s.stage == TripStage.before) {
    final all = [...s.today, for (final (_, its) in s.coming) ...its, ...s.towns], n = daysBetween(s.day, s.first!);
    final f = all.where((i) => i.status != 'cancelled').firstOrNull ?? all.first;
    final to = f.spot?.city ?? f.spot?.name;
    final way = n <= 1 && f.kind == ItemKind.travel && placed(f.from);
    final at = hasClock(f.start) ? tripTime(f.start) : null;
    // The train leaves tonight at two: that is what counts, not that the calendar says tomorrow.
    if (at != null && f.kind == ItemKind.travel && at.difference(now) < const Duration(hours: 14)) {
      final from = f.from?.name;
      return NowFace(
        f.icon,
        'LEAVES ${untilText(at, now).toUpperCase()}',
        f.label,
        line: [clock(at), if (from != null) 'from $from'].join(' '),
        hint: leaveBy == null ? 'Your trip begins ${at.hour < 5 ? 'tonight' : n == 1 ? 'tomorrow' : 'today'}' : 'Leave by ${clock(leaveBy)}',
        item: f,
        way: f.from,
        ask: 'How do I get ready for my trip${to == null ? '' : ' to $to'}? What should I pack and book?',
        actions: [if (placed(f.from)) _way, _ask('Get ready')],
      );
    }
    return NowFace(
      Iconsax.calendar_1,
      'BEFORE THE TRIP',
      n == 1 ? 'It starts tomorrow' : '$n days to go',
      line: '${f.label}, ${whenText(f.start)}',
      item: f,
      way: way ? f.from : null,
      ask: 'How do I get ready for my trip${to == null ? '' : ' to $to'}? What should I pack and book?',
      actions: [if (way) _way, _ask('Get ready')],
    );
  }

  final on = s.now;
  // On board.
  if (on != null && on.kind == ItemKind.travel) {
    final start = tripTime(on.start), end = hasClock(on.end) ? tripTime(on.end) : null;
    final leg = m?.leg?.item == on.id ? m!.leg : null;
    final part =
        leg?.part ?? (start == null || end == null || !end.isAfter(start) ? null : now.difference(start).inSeconds / end.difference(start).inSeconds);
    final to = on.to?.city ?? on.to?.name;
    final wake = (on.mode == TravelMode.train || on.mode == TravelMode.bus) && placed(on.to);
    return NowFace(
      on.icon,
      'ON THE WAY',
      to == null ? on.label : 'To $to',
      line: [on.label, if (end != null) 'arrives ${whenWords(end, now)}'].join('  ·  '),
      live: s.seen,
      part: part?.clamp(0.0, 1.0),
      from: on.from?.city ?? on.from?.name,
      to: to,
      item: on,
      ask: 'I am on ${on.label}. What should I know before I arrive?',
      actions: [
        if (wake && (woken?.call(on) ?? false))
          (act: FaceDo.wake, label: 'Alarm is on', icon: Icons.alarm_on_rounded)
        else if (wake)
          (act: FaceDo.wake, label: 'Wake me', icon: Icons.alarm_rounded),
        _ask('Ask Saarthi'),
      ],
    );
  }

  // To the station, or there.
  final leaving = next != null && next.kind == ItemKind.travel && hasClock(next.start) ? next : null;
  final starts = leaving == null ? null : tripTime(leaving.start)!;
  final toStation = m?.phase == MePhase.toStation, waiting = m?.phase == MePhase.waiting;
  if (leaving != null && (toStation || waiting || (on == null || on.kind == ItemKind.stay) && starts!.difference(now) <= const Duration(hours: 5))) {
    final from = leaving.from?.name ?? leaving.from?.city;
    final late = !waiting && leaveBy != null && leaveBy.isBefore(now);
    return NowFace(
      leaving.icon,
      waiting ? 'WAITING' : 'NEXT, YOUR ${(leaving.mode?.label ?? 'journey').toUpperCase()}',
      waiting
          ? 'At ${from ?? 'your departure'}'
          : late
          ? 'Time to go'
          : leaveBy != null
          ? 'Leave by ${clock(leaveBy)}'
          : 'Leaves ${untilText(starts!, now)}',
      line: '${leaving.label}, ${clock(starts!)}${waiting ? ', ${untilText(starts, now)}' : from == null ? '' : ' from $from'}',
      hintIcon: leaving.status == 'waitlist' || leaving.status == 'rac' ? Icons.hourglass_bottom_rounded : Icons.event_seat_outlined,
      hint: leaving.status == 'waitlist' || leaving.status == 'rac'
          ? 'Your ticket is not confirmed yet'
          : (leaving.seat == null ? null : 'Seat ${leaving.seat}'),
      late: late,
      live: toStation || waiting,
      item: leaving,
      way: waiting ? null : leaving.from,
      actions: [
        if (!waiting && placed(leaving.from)) _way,
        (act: FaceDo.open, label: leaving.ref != null || leaving.locked ? 'Ticket' : 'See it', icon: Icons.confirmation_number_outlined),
      ],
    );
  }

  // Just arrived.
  final came = m != null
      ? (m.phase == MePhase.arriving ? m.leg?.item : null)
      : s.today
            .where(
              (i) =>
                  i.kind == ItemKind.travel &&
                  i.mark == null &&
                  hasClock(i.end) &&
                  !tripTime(i.end)!.isAfter(now) &&
                  now.difference(tripTime(i.end)!).inMinutes < 90,
            )
            .lastOrNull
            ?.id;
  final leg = came == null ? null : s.today.where((i) => i.id == came).firstOrNull;
  if (leg != null && (on == null || on.kind == ItemKind.stay)) {
    final bed = s.tonight ?? s.today.where((i) => i.kind == ItemKind.stay && !s.behind.contains(i.id)).firstOrNull;
    final at = leg.to?.name ?? 'the station';
    return NowFace(
      Iconsax.location_tick,
      'ARRIVED',
      leg.to?.city ?? at,
      line: bed == null ? null : 'Your stay: ${bed.label}',
      live: m != null,
      item: leg,
      way: bed?.place,
      ask: bed == null
          ? 'I just arrived at $at. How do I get into town, and what is a fair fare?'
          : 'What is a fair auto fare from $at to ${bed.label}?',
      actions: [if (placed(bed?.place)) _way else if (s.needsBed) _bed, _ask('Usual fare')],
    );
  }

  final n = next == null || tripDay(next.start) == null
      ? null
      : (time: tripTime(next.start)!, clock: hasClock(next.start), today: s.today.any((i) => i.id == next.id));
  // At a place.
  if (on != null && on.kind == ItemKind.visit) {
    final since = m?.place?.item == on.id ? planClock(m?.place?.since) : null;
    final after = next != null && n != null && n.today && next.kind != ItemKind.stay ? next : null;
    return NowFace(
      on.icon,
      'NOW',
      on.label,
      line: since != null ? 'since ${whenWords(since, now)}' : [if (hasClock(on.end)) 'until ${clockText(on.end)}', ?on.place?.city].join('  ·  '),
      hint: after == null
          ? null
          : leaveBy != null
          ? '${leaveBy.isBefore(now) ? 'Time to go' : 'Leave by ${clock(leaveBy)}'} for ${after.label}'
          : (n!.clock ? 'Next at ${clock(n.time)}: ${after.label}' : 'Next: ${after.label}'),
      late: after != null && leaveBy != null && leaveBy.isBefore(now),
      live: since != null,
      item: on,
      way: since != null ? (after?.kind == ItemKind.travel ? after?.from : after?.place) : on.place,
      actions: since != null
          ? [
              _done,
              if (placed(after?.kind == ItemKind.travel ? after?.from : after?.place))
                (act: FaceDo.way, label: 'Way to next', icon: Iconsax.routing_2),
            ]
          : [if (placed(on.place)) _way, _done],
    );
  }

  // For the night.
  final first = s.coming.firstOrNull;
  final tomorrow = first != null && daysBetween(s.day, first.$1) == 1 ? first.$2.where((i) => i.kind != ItemKind.stay).firstOrNull : null;
  final wake = tomorrow == null ? null : 'First tomorrow: ${hasClock(tomorrow.start) ? '${clockText(tomorrow.start)}, ' : ''}${tomorrow.label}';
  if (m?.phase == MePhase.night || ((now.hour >= 20 || now.hour < 4) && s.today.every((i) => s.behind.contains(i.id) || shutNow(i, now)))) {
    final bed = s.tonight;
    return NowFace(
      Iconsax.moon,
      'TONIGHT',
      bed?.label ?? (s.needsBed ? 'No bed for tonight yet' : 'Nothing more today'),
      line: bed?.place?.city ?? town,
      hint: wake,
      lacks: bed == null && s.needsBed,
      live: m?.phase == MePhase.night,
      item: bed,
      way: bed?.place,
      ask: s.needsBed
          ? 'Good and safe places to stay tonight${town == null ? ' near me' : ' in $town'}'
          : 'What can I do tonight${town == null ? '' : ' in $town'}?',
      actions: bed != null
          ? [if (m?.phase != MePhase.night && placed(bed.place)) _way, _ask('Ask Saarthi')]
          : [if (s.needsBed) _bed, _ask(s.needsBed ? 'Find one' : 'Ask Saarthi')],
    );
  }

  // What is next today, or free time. A sight for any time of these days waits while they are in another part of the country.
  final far = next != null && n != null && !n.clock && next.isSight && placed(next.spot) && m?.town?.lat != null && m?.town?.lng != null
      && metres(m!.town!.lat!, m.town!.lng!, next.spot!.lat!, next.spot!.lng!) > 60000;
  if (next != null && n != null && n.today && !far && !shutNow(next, now) && next.id != s.tonight?.id) {
    final it = next, away = n.time.difference(now), to = it.kind == ItemKind.travel ? it.from : it.place;
    if (n.clock && away > const Duration(minutes: 100)) {
      return NowFace(
        Iconsax.coffee,
        'FREE TIME',
        'Free until ${clock(n.time)}',
        line: 'then ${it.label}',
        hint: leaveBy == null ? null : 'Leave by ${clock(leaveBy)}',
        live: s.seen,
        item: it,
        way: to,
        ask: 'What should I do${town == null ? ' near me' : ' in $town'} until ${clock(n.time)}?',
        actions: [_ask('What now?'), if (placed(to)) (act: FaceDo.way, label: 'Way to next', icon: Iconsax.routing_2)],
      );
    }
    final late = leaveBy != null && leaveBy.isBefore(now), gone = n.clock && away < const Duration(minutes: -5);
    return NowFace(
      it.icon,
      gone ? 'NEXT' : (n.clock ? 'NEXT, ${untilText(n.time, now).toUpperCase()}' : 'TODAY, ANY TIME'),
      it.label,
      line: [if (n.clock) '${gone ? 'Planned for ' : ''}${clock(n.time)}', ?it.spot?.city].join('  ·  '),
      hint: leaveBy == null ? null : (late ? 'Time to go' : 'Leave by ${clock(leaveBy)}'),
      late: late,
      live: s.seen,
      item: it,
      way: to,
      ask: 'What should I know before I go to ${it.label}?',
      actions: [if (placed(to)) _way, _ask('Ask Saarthi')],
    );
  }
  return NowFace(
    Iconsax.coffee,
    'FREE TIME',
    far ? 'In ${m.town!.name}' : 'Nothing more today',
    line: wake ?? (first == null ? town : 'Next: ${dayText(first.$1)}, ${first.$2.first.label}'),
    hint: s.needsBed ? 'No bed for tonight yet' : null,
    late: s.needsBed,
    live: s.seen,
    ask: 'What should I do now${town == null ? ' near me' : ' in $town'}?',
    actions: [_ask('What now?'), if (s.needsBed) _bed else _add],
  );
}

/// Draws a [NowFace]. The next one takes its place softly.
class NowCard extends StatelessWidget {
  const NowCard({super.key, required this.face, required this.onDo, this.onOpen, this.sure, this.onHow, this.planOnly = false});

  final NowFace face;
  final ValueChanged<FaceDo> onDo;
  final VoidCallback? onOpen;

  /// How sure Saarthi is, with the page that says how it knows. Without it, [planOnly] says that only the plan is speaking.
  final double? sure;
  final VoidCallback? onHow;
  final bool planOnly;

  @override
  Widget build(BuildContext context) {
    final f = face, tint = f.late || f.lacks ? AppColors.warningText : AppColors.primary;
    return PressScale(
      child: Material(
        type: MaterialType.transparency,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: AppRadii.lgAll,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.primary.withValues(alpha: 0.16), AppColors.primary.withValues(alpha: 0.05)],
            ),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
          ),
          child: InkWell(
            borderRadius: AppRadii.lgAll,
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg),
              child: AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
                curve: AppMotion.enter,
                alignment: Alignment.topCenter,
                child: SwapFade(
                  alignment: Alignment.topLeft,
                  child: Column(
                    key: ValueKey('${f.kicker.split(',').first} ${f.title}'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 32),
                        child: Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: f.live ? AppColors.success : tint.withValues(alpha: 0.6)),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                f.kicker,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.primary, letterSpacing: 0.4),
                              ),
                            ),
                            if (sure != null)
                              Semantics(
                                button: true,
                                label: '${sureWords(sure!)}. How Saarthi knows',
                                excludeSemantics: true,
                                child: InkWell(
                                  borderRadius: AppRadii.pillAll,
                                  onTap: onHow,
                                  child: Padding(
                                    padding: const EdgeInsets.all(AppSpacing.sm),
                                    child: SegmentMeter(value: sure!),
                                  ),
                                ),
                              )
                            else if (planOnly)
                              const TripChip('By your plan', icon: Iconsax.calendar_1),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Row(
                        children: [
                          Icon(f.icon, size: 26, color: tint),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  f.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.15, color: AppColors.textPrimary),
                                ),
                                if (f.line?.isNotEmpty ?? false)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      f.line!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (f.part != null) ...[const SizedBox(height: AppSpacing.md), WayBar(part: f.part!, from: f.from, to: f.to)],
                      if (f.hint != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: [
                            SizedBox(
                              width: 26,
                              child: Icon(f.late ? Iconsax.flag : f.hintIcon, size: 16, color: f.late ? tint : AppColors.textSecondary),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: Text(
                                f.hint!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.3,
                                  fontWeight: FontWeight.w700,
                                  color: f.late ? tint : AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (f.actions.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: [
                            for (final (i, a) in f.actions.take(2).indexed) ...[
                              if (i > 0) const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: _Button(action: a, filled: i == 0, onTap: () => onDo(a.act)),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({required this.action, required this.filled, required this.onTap});

  final FaceAction action;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.md);
    final label = Text(action.label, maxLines: 1, overflow: TextOverflow.ellipsis), icon = Icon(action.icon, size: 17);
    return filled
        ? FilledButton.icon(
            style: FilledButton.styleFrom(padding: padding),
            onPressed: onTap,
            icon: icon,
            label: label,
          )
        : OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: padding,
              side: BorderSide(color: AppColors.primary.withValues(alpha: 0.45)),
            ),
            onPressed: onTap,
            icon: icon,
            label: label,
          );
  }
}
