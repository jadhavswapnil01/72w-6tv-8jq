// lib/features/flex/flex_doors.dart
//
// The ways into the maker: a card with their own trip on three small templates, and the same on Home the morning after.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../trips/plan_row.dart' show dayCities;
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import 'book/pages.dart';
import 'maker_scope.dart';
import 'maker_taste.dart';
import 'scene.dart';
import 'telling.dart';
import 'template.dart';

class FlexDoor extends StatelessWidget {
  const FlexDoor({
    super.key,
    required this.args,
    this.title = 'Show this trip',
    this.line = 'Story, post or film with your photos',
    this.picture,
    this.onOpen,
    this.onClose,
  });

  final MakerArgs args;

  /// Instead of three small ones of theirs.
  final Widget? picture;
  final String title, line;

  /// Instead of opening the maker with [args].
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    if (args.empty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return PressScale(
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onOpen == null ? unawaited(context.push(Routes.flex, extra: args)) : onOpen!();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
            child: Row(
              children: [
                ExcludeSemantics(child: picture ?? FlexFan(args.scopes[args.at].telling)),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                if (onClose == null)
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
                  )
                else
                  IconButton(
                    tooltip: 'Not now',
                    onPressed: onClose,
                    icon: Icon(Icons.close_rounded, size: 20, color: AppColors.textSecondary),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Three small ones of theirs, like cards in a hand.
class FlexFan extends StatefulWidget {
  const FlexFan(this.telling, {super.key, this.style, this.look});

  final Telling telling;

  /// The template in the middle, on top of the two others.
  final String? style;

  /// Which look of a template, when not the usual one.
  final int Function(Template)? look;

  @override
  State<FlexFan> createState() => _FlexFanState();
}

class _FlexFanState extends State<FlexFan> {
  late List<Scene> _scenes = _make();
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    unawaited(MakerTaste.instance.known());
  }

  @override
  void didUpdateWidget(FlexFan old) {
    super.didUpdateWidget(old);
    if (old.telling.title != widget.telling.title || old.telling.halts.length != widget.telling.halts.length || old.style != widget.style)
      _scenes = _make();
  }

  List<Scene> _make() {
    final t = widget.telling, asked = widget.style == null ? null : templateOf(widget.style!);
    _asked = asked != null && (asked.fits?.call(t) ?? true);
    Scene of(Template x, int usual) {
      final look = widget.look?.call(x) ?? usual;
      return x.build(
        Sheet(shape: SceneShape.story, telling: t, look: x.looks[look], at: look, photos: List.filled(x.slots(t, SceneShape.story).length, null)),
      );
    }

    return [of(templateOf('postcard'), 0), _asked ? of(asked!, 0) : of(templateOf('cover'), 1), of(templateOf('clean'), 1)];
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 96,
    height: 84,
    child: Stack(
      alignment: Alignment.center,
      children: [
        for (final i in _asked ? const [0, 2, 1] : const [0, 1, 2])
          Transform.translate(
            offset: Offset((i - 1) * 23.0, (i - 1).abs() * 3.0),
            child: Transform.rotate(
              angle: (i - 1) * 9 * math.pi / 180,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  borderRadius: BorderRadius.all(Radius.circular(6)),
                  boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 5, offset: Offset(0, 2))],
                ),
                child: SizedBox(height: 74, child: SceneView(_scenes[i], SceneAssets.none, radius: 6)),
              ),
            ),
          ),
      ],
    ),
  );
}

/// On Home: the morning after a day with something to show, and in the first days after a trip. Once each: opened or closed, it is gone.
class LastDayCard extends StatefulWidget {
  const LastDayCard({super.key, this.padding = const EdgeInsets.only(top: AppSpacing.lg)});

  final EdgeInsets padding;

  @override
  State<LastDayCard> createState() => _LastDayCardState();
}

typedef _Last = ({String key, String title, String line, MakerArgs args, String? past});

class _LastDayCardState extends State<LastDayCard> {
  static const _seenKey = 'flex.seen';

  _Last? _last;

  @override
  void initState() {
    super.initState();
    TripApi.instance.changed.addListener(_look);
    unawaited(_look());
  }

  @override
  void dispose() {
    TripApi.instance.changed.removeListener(_look);
    super.dispose();
  }

  Future<void> _look() async {
    final v = await TripApi.instance.kept(), seen = (await SharedPreferences.getInstance()).getStringList(_seenKey) ?? const [];
    final last = v == null ? null : _of(v, DateTime.now());
    if (mounted) setState(() => _last = last == null || seen.contains(last.key) ? null : last);
  }

  static String _count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

  static _Last? _of(TripView v, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    // A trip that is over: said first, and for some days.
    for (final t in v.trips) {
      final to = t.to;
      if (to == null || t.visits < 2 || !to.isBefore(today) || today.difference(to).inDays > 5) continue;
      return (
        key: 'trip ${t.id}',
        title: t.title,
        line: 'Story, post or film with your photos',
        args: MakerArgs([Scope(t.title, Telling(title: t.title, trip: t.id, from: t.from, until: to, halts: const [], rides: const [], nights: 0))]),
        past: t.id,
      );
    }
    if (now.hour < 6 || now.hour >= 15) return null;
    final day = DateTime(now.year, now.month, now.day - 1);
    final items = [
      for (final i in v.plan.items)
        if (tripDay(i.actualStart ?? i.start) == day) i,
    ];
    final telling = Telling.of(items, now: now);
    if (telling.halts.length < 2) return null;
    final town = dayCities(items);
    return (
      key: 'day $day',
      title: town == null ? 'Yesterday' : 'Yesterday in $town',
      line: '${_count(telling.halts.length, 'place')} to show, with your photos',
      args: MakerArgs.trip(v.plan.items, now: now, day: day),
      past: null,
    );
  }

  Future<void> _seen() async {
    final last = _last;
    if (last == null) return;
    setState(() => _last = null);
    final prefs = await SharedPreferences.getInstance(), seen = prefs.getStringList(_seenKey) ?? const [];
    await prefs.setStringList(_seenKey, [...seen.reversed.take(20).toList().reversed, last.key]);
  }

  @override
  Widget build(BuildContext context) {
    final last = _last;
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
      curve: AppMotion.standard,
      alignment: Alignment.topCenter,
      child: last == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: widget.padding,
              child: FlexDoor(
                args: last.args,
                title: last.title,
                line: last.line,
                onOpen: () {
                  unawaited(last.past == null ? context.push(Routes.flex, extra: last.args) : context.push(Routes.flexOf(last.past!)));
                  unawaited(_seen());
                },
                onClose: _seen,
              ),
            ),
    );
  }
}

/// To the trip as a book, once there are two days or more.
class BookDoor extends StatelessWidget {
  const BookDoor({super.key, required this.args});

  final MakerArgs args;

  @override
  Widget build(BuildContext context) => switch (args.book) {
    null => const SizedBox.shrink(),
    final t => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: FlexDoor(
        args: args,
        title: 'Trip book',
        line: 'A page for each day, to share or print',
        picture: BookSmall(t),
        onOpen: () => unawaited(context.push(Routes.flexBook, extra: args)),
      ),
    ),
  };
}

/// The closed book, seen from the front, with its pages at the side.
class BookSmall extends StatefulWidget {
  const BookSmall(this.telling, {super.key, this.look = 0});

  final Telling telling;
  final int look;

  @override
  State<BookSmall> createState() => _BookSmallState();
}

class _BookSmallState extends State<BookSmall> {
  late Scene _cover = bookCover(widget.telling, look: widget.look);

  @override
  void didUpdateWidget(BookSmall old) {
    super.didUpdateWidget(old);
    if (old.telling.title != widget.telling.title || old.telling.when != widget.telling.when || old.look != widget.look)
      _cover = bookCover(widget.telling, look: widget.look);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 96,
    height: 84,
    child: Center(
      child: Stack(
        children: [
          for (final d in const [4.0, 2.0])
            Positioned.fill(
              left: d,
              top: d / 2,
              right: 4 - d,
              bottom: 2 - d / 2,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xFFF3EFE6),
                  border: Border.fromBorderSide(BorderSide(color: Color(0x33000000), width: 0.6)),
                  borderRadius: BorderRadius.all(Radius.circular(3)),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 4, bottom: 2),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 1))],
              ),
              child: SizedBox(height: 76, child: SceneView(_cover, SceneAssets.none, radius: 3)),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The small sign beside a day or a place.
class FlexSign extends StatelessWidget {
  const FlexSign({super.key, required this.args, required this.label});

  final MakerArgs Function() args;
  final String label;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    visualDensity: VisualDensity.compact,
    onPressed: () {
      unawaited(HapticFeedback.selectionClick());
      unawaited(context.push(Routes.flex, extra: args()));
    },
    icon: Icon(Iconsax.export_1, size: 19, color: AppColors.primary),
  );
}
