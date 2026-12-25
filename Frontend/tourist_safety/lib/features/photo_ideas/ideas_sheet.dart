// lib/features/photo_ideas/ideas_sheet.dart
//
// Photo ideas for one stop: the light of the day with the visit in it, then three to five drawn framings. Seen first, read second.
import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/location/geo.dart' show distanceM;
import '../../core/location/location_service.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../flex/telling.dart';
import '../flex/template.dart' show Role;
import '../map/way_on_map.dart';
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import 'frame_camera.dart';
import 'frames.dart';
import 'photo_ideas.dart';

/// For a stop of the plan.
Future<void> showPhotoIdeas(BuildContext context, TripItem item) => showQuickCard<void>(
  context,
  builder: (_) => PhotoIdeasSheet(name: item.place?.name ?? item.label, load: () => PhotoIdeas.instance.of(item), item: item),
);

/// For all stops of a day.
Future<void> showDayIdeas(BuildContext context, DateTime day, List<TripItem> items) => showQuickCard<void>(
  context,
  builder: (_) => DayIdeasSheet(day: day, load: () => PhotoIdeas.instance.ofDay(items)),
);

/// For a place on the map.
Future<void> showPhotoIdeasAt(BuildContext context, String name, double lat, double lng, {String? category, int? placeId, String? googleId}) =>
    showQuickCard<void>(
      context,
      builder: (_) => PhotoIdeasSheet(
        name: name,
        load: () {
          final me = LocationService.instance.lastFix.value;
          final there = me != null && DateTime.now().difference(me.at).inMinutes < 30 && distanceM(me.lat, me.lon, lat, lng) < 1500;
          return Stream.fromFuture(PhotoIdeas.instance.around(name, lat, lng, category: category, placeId: placeId, googleId: googleId, now: there));
        },
      ),
    );

class PhotoIdeasSheet extends StatefulWidget {
  const PhotoIdeasSheet({super.key, required this.name, required this.load, this.item, this.missing});

  final String name;
  final Stream<Ideas> Function() load;
  final TripItem? item;

  /// For drawings: what the story still lacks.
  final Set<Role>? missing;

  @override
  State<PhotoIdeasSheet> createState() => _PhotoIdeasSheetState();
}

class _PhotoIdeasSheetState extends State<PhotoIdeasSheet> {
  /// What they chose last holds for the next stop too.
  static bool? _chosen;

  StreamSubscription<Ideas>? _sub;
  Ideas? _got;
  bool _failed = false;
  late Set<Role> _missing = widget.missing ?? const {};

  bool get _solo => _chosen ?? _got?.alone ?? false;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.item != null && widget.missing == null) unawaited(_trip());
  }

  void _load() {
    unawaited(_sub?.cancel());
    _sub = widget.load().listen(
      (v) => setState(() {
        _got = v;
        _failed = false;
      }),
      onError: (Object _) => setState(() => _failed = _got == null),
    );
  }

  /// The rest of the day for the way, and what the story of the trip still lacks.
  Future<void> _trip() async {
    final items = (await TripApi.instance.kept())?.plan.items ?? const <TripItem>[];
    final day = widget.item!.start?.split('T').first;
    if (day != null) unawaited(PhotoIdeas.instance.ahead(items.where((i) => i.start?.split('T').first == day)));
    final now = DateTime.now(), trip = Telling.of(items, now: now);
    if (trip.halts.isEmpty) return;
    final missing = await stillMissing(trip);
    if (mounted && missing.isNotEmpty) setState(() => _missing = missing);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stop = _got?.stop, w = stop?.weather;
    final when = stop?.from == null ? null : [_clock(stop!.from!), if (stop.until != null) _clock(stop.until!)].join(' to ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Photo ideas', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, height: 1.2)),
                  const SizedBox(height: 3),
                  Text(
                    [widget.name, if (when != null) stop!.planned ? when : 'best $when'].join('  ·  '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, height: 1.3, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            if (w?.icon != null)
              Padding(
                padding: const EdgeInsets.only(left: AppSpacing.md),
                child: Row(
                  children: [
                    Icon(cardIcon(w!.icon), size: 20, color: AppColors.textSecondary),
                    if ((w.rain ?? 0) >= 20) Text('  ${w.rain}%', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        SwapFade(
          alignment: Alignment.topCenter,
          child: switch ((stop, _failed)) {
            (final s?, _) when s.ideas.isNotEmpty || s.first != null => _found(s),
            (_, true) => IdeaNone(
              Iconsax.wifi_square,
              'No answer just now',
              'Ideas you opened before are kept on the phone.',
              onAgain: () {
                setState(() => _failed = false);
                _load();
              },
            ),
            _ when _got != null => const IdeaNone(
              Iconsax.camera_slash,
              'Nothing for this one',
              'It is dark on this part of the way, or its place is not known.',
            ),
            _ => const LoadingSkeleton(key: ValueKey('wait'), child: _Waiting()),
          },
        ),
      ],
    );
  }

  Widget _found(IdeaStop s) {
    final both = s.ideas.any((i) => i.helper && i.solo != null);
    // What holds for more than one idea is said once, above them.
    Set<String> often(String? Function(PhotoIdea) of) {
      final seen = <String>{};
      return {
        for (final i in s.ideas)
          if (of(i) case final v? when !seen.add(v)) v,
      };
    }

    final places = often((i) => i.where), warnings = often((i) => i.warning);
    return Column(
      key: const ValueKey('found'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s.first != null) ...[_Rule(s.first!), const SizedBox(height: AppSpacing.md)],
        if (s.rises != null && s.sets != null && s.from != null) ...[DayLight(stop: s), const SizedBox(height: AppSpacing.md)],
        if (s.stay != null) PointLine(icon: Icons.wb_twilight, text: s.stay!, color: AppColors.warning),
        if (s.fee != null) PointLine(icon: Iconsax.ticket, text: s.fee!),
        for (final p in places)
          if (s.ideas.firstWhere((i) => i.where == p) case final i)
            InkWell(
              onTap: i.lat == null || i.lng == null ? null : () => WayOnMap.show(context, s.name, lat: i.lat, lng: i.lng),
              borderRadius: AppRadii.smAll,
              child: PointLine(icon: Iconsax.location, text: p, maxLines: 3),
            ),
        for (final w in warnings) PointLine(icon: Iconsax.warning_2, text: w, color: AppColors.warning),
        if (both)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: const [
                ButtonSegment(value: false, icon: Icon(Iconsax.profile_2user, size: 16), label: _Fit('With somebody')),
                ButtonSegment(value: true, icon: Icon(Iconsax.timer_1, size: 16), label: _Fit('On my own')),
              ],
              selected: {_solo},
              onSelectionChanged: (v) => setState(() => _chosen = v.first),
            ),
          ),
        for (final (n, i) in s.ideas.indexed)
          Entrance(
            order: n,
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
              child: IdeaCard(i, solo: _solo, missing: _missing.contains(i.role), said: {...places, ...warnings}),
            ),
          ),
        if (s.ideas.isNotEmpty)
          HelpfulBar(
            place: SmartPlace.photoIdea,
            subject: '${s.item ?? s.name}.${s.ideas.length}',
            label: 'Do these ideas help?',
            shown: () => {
              'place': s.name,
              'light': [s.weather?.text, s.stay].nonNulls.toList(),
              'ideas': [for (final i in s.ideas) [i.title, i.at, i.light, i.where].nonNulls.join(', ')],
              'first': ?s.first,
            },
          ),
      ],
    );
  }
}

/// Nothing to show, and why.
class IdeaNone extends StatelessWidget {
  const IdeaNone(this.icon, this.title, this.line, {super.key, this.onAgain});

  final IconData icon;
  final String title, line;
  final VoidCallback? onAgain;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
    child: Column(
      children: [
        IconDisc(icon, size: 48),
        const SizedBox(height: AppSpacing.md),
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.xs),
        Text(
          line,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.35, color: AppColors.textSecondary),
        ),
        if (onAgain != null) TextButton(onPressed: onAgain, child: const Text('Try again')),
      ],
    ),
  );
}

/// A day at a glance: every stop with its best moment. A tap opens the ideas of that stop.
class DayIdeasSheet extends StatefulWidget {
  const DayIdeasSheet({super.key, required this.day, required this.load});

  final DateTime day;
  final Future<List<(TripItem, IdeaStop)>> Function() load;

  @override
  State<DayIdeasSheet> createState() => _DayIdeasSheetState();
}

class _DayIdeasSheetState extends State<DayIdeasSheet> {
  late Future<List<(TripItem, IdeaStop)>> _got = widget.load();

  /// The hour with the best light of the stop, else its first idea.
  static PhotoIdea? _best(IdeaStop s) =>
      s.ideas.where((i) => i.lightIcon == 'wb_twilight').firstOrNull ?? s.ideas.where((i) => i.at != null).firstOrNull ?? s.ideas.firstOrNull;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      const Text('Photo ideas', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, height: 1.2)),
      const SizedBox(height: 3),
      Text(dayText(widget.day), style: TextStyle(fontSize: 13.5, height: 1.3, color: AppColors.textSecondary)),
      const SizedBox(height: AppSpacing.md),
      FutureBuilder(
        future: _got,
        builder: (context, v) => SwapFade(
          alignment: Alignment.topCenter,
          child: switch (v) {
            AsyncSnapshot(connectionState: != ConnectionState.done) => const LoadingSkeleton(key: ValueKey('wait'), child: _Waiting()),
            AsyncSnapshot(hasError: true) => IdeaNone(
              Iconsax.wifi_square,
              'No answer just now',
              'Ideas you opened before are kept on the phone.',
              onAgain: () => setState(() => _got = widget.load()),
            ),
            AsyncSnapshot(data: final all?) when all.isNotEmpty => Column(
              key: const ValueKey('found'),
              children: [for (final (n, (item, s)) in all.indexed) Entrance(order: n, child: _row(item, s))],
            ),
            _ => const IdeaNone(Iconsax.camera, 'Nothing for this day', 'Add a sight, a meal or a ride, and its ideas come here.'),
          },
        ),
      ),
    ],
  );

  Widget _row(TripItem item, IdeaStop s) {
    final i = _best(s);
    final small = TextStyle(fontSize: 13, height: 1.3, color: AppColors.textSecondary);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
      child: Material(
        color: AppColors.surfaceVariant.withValues(alpha: 0.55),
        borderRadius: AppRadii.lgAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => unawaited(showPhotoIdeas(context, item)),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm + 2),
            child: Row(
              children: [
                if (i != null)
                  FrameArt(i.frame, light: FrameLight.of(i.lightIcon, i.light), width: 60, radius: 11)
                else
                  const IconDisc(Iconsax.camera_slash, size: 60),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.25),
                      ),
                      const SizedBox(height: 3),
                      if (s.first != null)
                        Row(
                          children: [
                            Icon(Iconsax.camera_slash, size: 14, color: AppColors.errorText),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(s.first!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                            ),
                          ],
                        )
                      else if (i != null)
                        Text(i.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                      if (i?.at != null) ...[
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Icon(i!.lightIcon == null ? Iconsax.clock : cardIcon(i.lightIcon), size: 14, color: AppColors.textSecondary),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text([hourWords(i.at), ?i.light].join('  ·  '), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (s.ideas.length > 1) Text('${s.ideas.length}', style: small.copyWith(fontWeight: FontWeight.w600)),
                Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textHint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _clock(DateTime t) => hourWords('${t.hour}:${t.minute}');

/// A label that gets smaller rather than being cut.
class _Fit extends StatelessWidget {
  const _Fit(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));
}

/// What is not allowed.
class _Rule extends StatelessWidget {
  const _Rule(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: AppColors.error.withValues(alpha: 0.08), borderRadius: AppRadii.mdAll),
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Iconsax.camera_slash, size: 20, color: AppColors.errorText),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 14, height: 1.35, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    ),
  );
}

/// The day from first to last light in its colours, with the visit as a window in it and a mark for every idea.
class DayLight extends StatelessWidget {
  const DayLight({super.key, required this.stop});

  final IdeaStop stop;

  @override
  Widget build(BuildContext context) {
    final a = stop.from!, b = stop.until ?? a;
    final from = a.hour * 60 + a.minute, until = b.day == a.day ? b.hour * 60 + b.minute : 24 * 60;
    final start = [stop.rises! - 80, from - 20].reduce((x, y) => x < y ? x : y), end = [stop.sets! + 80, until + 20].reduce((x, y) => x > y ? x : y);
    final style = TextStyle(fontSize: 12, color: AppColors.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]);
    Widget edge(IconData icon, int minute) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: AppColors.textSecondary),
        const SizedBox(width: 4),
        Text(hourWords('${minute ~/ 60}:${minute % 60}'), style: style),
      ],
    );
    return Semantics(
      label: 'Sunrise ${hourWords('${stop.rises! ~/ 60}:${stop.rises! % 60}')}, sunset ${hourWords('${stop.sets! ~/ 60}:${stop.sets! % 60}')}',
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: 26,
            width: double.infinity,
            child: CustomPaint(
              painter: _LightPainter(
                start: start,
                end: end,
                rises: stop.rises!,
                sets: stop.sets!,
                from: from,
                until: until,
                marks: [for (final i in stop.ideas) ?minuteOf(i.at)],
                frame: AppColors.textPrimary,
                paper: AppColors.surface,
              ),
            ),
          ),
          const SizedBox(height: 5),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [edge(Iconsax.sun_1, stop.rises!), edge(Iconsax.moon, stop.sets!)]),
        ],
      ),
    );
  }
}

class _LightPainter extends CustomPainter {
  const _LightPainter({
    required this.start,
    required this.end,
    required this.rises,
    required this.sets,
    required this.from,
    required this.until,
    required this.marks,
    required this.frame,
    required this.paper,
  });

  final int start, end, rises, sets, from, until;
  final List<int> marks;
  final Color frame, paper;

  @override
  void paint(Canvas canvas, Size size) {
    double x(num minute) => ((minute - start) / (end - start)).clamp(0.0, 1.0) * size.width;
    final stops = <(int, Color)>[
      (start, const Color(0xFF263159)),
      (rises - 30, const Color(0xFF5B6BB0)),
      (rises, const Color(0xFFFFB38A)),
      (rises + 35, const Color(0xFFFFCB6B)),
      (rises + 110, const Color(0xFFA9DCF0)),
      ((rises + sets) ~/ 2, const Color(0xFF7CC5EA)),
      (sets - 110, const Color(0xFFA9DCF0)),
      (sets - 35, const Color(0xFFFFCB6B)),
      (sets, const Color(0xFFFF8F5E)),
      (sets + 30, const Color(0xFF4B4F94)),
      (end, const Color(0xFF263159)),
    ];
    final bar = Rect.fromLTRB(0, 6, size.width, size.height - 6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bar, const Radius.circular(7)),
      Paint()
        ..shader = LinearGradient(
          colors: [for (final (_, c) in stops) c],
          stops: [for (final (m, _) in stops) (x(m) / size.width).clamp(0.0, 1.0)],
        ).createShader(Offset.zero & size),
    );
    final left = x(from), window = Rect.fromLTRB(left, 1.5, x(until).clamp(left + 14, size.width), size.height - 1.5);
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(window.inflate(1.2), const Radius.circular(8)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = paper,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(window, const Radius.circular(7)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = frame,
      );
    for (final m in marks.toSet()) {
      canvas
        ..drawCircle(Offset(x(m), size.height / 2), 4, Paint()..color = frame)
        ..drawCircle(Offset(x(m), size.height / 2), 2.4, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_LightPainter old) =>
      old.from != from || old.until != until || old.frame != frame || old.rises != rises || old.marks.length != marks.length;
}

class IdeaCard extends StatelessWidget {
  const IdeaCard(this.idea, {super.key, required this.solo, this.missing = false, this.said = const {}});

  final PhotoIdea idea;
  final bool solo, missing;

  /// Said above all ideas already.
  final Set<String> said;

  @override
  Widget build(BuildContext context) {
    final i = idea, light = FrameLight.of(i.lightIcon, i.light);
    final small = TextStyle(fontSize: 12.5, height: 1.3, color: AppColors.textSecondary);
    Widget line(IconData icon, String text, {Color? color, VoidCallback? onTap}) => Padding(
      padding: const EdgeInsets.only(top: 5),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.smAll,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 14, color: color ?? AppColors.textSecondary),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                text,
                style: small.copyWith(color: onTap != null ? AppColors.primary : null, fontWeight: onTap != null ? FontWeight.w600 : null),
              ),
            ),
          ],
        ),
      ),
    );
    return Material(
      color: AppColors.surfaceVariant.withValues(alpha: 0.55),
      borderRadius: AppRadii.lgAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => FrameCamera.open(context, i),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm + 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FrameArt(i.frame, light: light, width: 92),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (missing)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Icon(Iconsax.gallery_add, size: 14, color: AppColors.primary),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                'Your story still needs one',
                                style: small.copyWith(color: AppColors.primary, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(i.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.25)),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Icon(Iconsax.camera, size: 18, color: AppColors.primary, semanticLabel: 'Open the camera with this frame'),
                      ],
                    ),
                    const SizedBox(height: 3),
                    AnimatedSwitcher(
                      duration: AppMotion.short,
                      layoutBuilder: (now, before) => Stack(children: [...before, ?now]),
                      child: Text(
                        solo && i.solo != null ? i.solo! : i.how,
                        key: ValueKey(solo && i.solo != null),
                        style: TextStyle(fontSize: 13.5, height: 1.35, color: AppColors.textPrimary),
                      ),
                    ),
                    if (i.at != null) line(i.lightIcon == null ? Iconsax.clock : cardIcon(i.lightIcon), [hourWords(i.at), ?i.light].join('  ·  ')),
                    if (i.where != null && !said.contains(i.where))
                      line(
                        Iconsax.location,
                        i.where!,
                        onTap: i.lat == null || i.lng == null ? null : () => WayOnMap.show(context, i.title, lat: i.lat, lng: i.lng),
                      ),
                    if (i.warning != null && !said.contains(i.warning)) line(Iconsax.warning_2, i.warning!, color: AppColors.warningText),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) {
    final tone = AppColors.surfaceVariant;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: tone, borderRadius: AppRadii.smAll),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        bar(double.infinity, 16),
        const SizedBox(height: AppSpacing.lg),
        for (var n = 0; n < 4; n++)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                bar(92, 123),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 6),
                      bar(150, 15),
                      const SizedBox(height: 10),
                      bar(double.infinity, 12),
                      const SizedBox(height: 7),
                      bar(170, 12),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
