import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/core/ui/flush_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/location/location_service.dart';
import '../../../core/ui/glance.dart';
import '../../../core/ui/place_picture.dart';
import '../../../core/ui/presentation.dart';
import '../../../utils/app_colors.dart';
import '../../../widgets/app_page.dart';
import '../../ai/assistant/chat_cards.dart' show cardIcon;
import '../../map/way_on_map.dart';
import '../../trips/trip_line.dart';
import '../city_pack.dart';
import '../guide_sheets.dart' show CategoryBand;
import 'guide_ask_sheet.dart';
import 'guide_walk.dart';
import 'tour.dart';
import 'tour_follow.dart';
import 'tour_parts.dart';

/// What the city guide hands the tour screen (`extra` of [Routes.tour]).
typedef TourArgs = ({PackPlace place, String? city, int? cityId});

/// Saarthi as a guide at one place: the tour as stops in visiting order, read aloud one after the
/// other like an audio guide, with a guide to ask about anything (or a photo of it).
class TourScreen extends StatefulWidget {
  const TourScreen({super.key, required this.placeId, this.pack, this.city, this.cityId, this.listen = false});

  final int placeId;

  /// Start reading the tour aloud as soon as it is ready (the notification's "Listen").
  final bool listen;

  /// The city guide's copy of the place, when the caller has it: the tour opens offline from it.
  final PackPlace? pack;
  final String? city;
  final int? cityId;

  @override
  State<TourScreen> createState() => _TourScreenState();
}

class _TourScreenState extends State<TourScreen> {
  TourState _state = const TourLoading();
  StreamSubscription<TourState>? _sub;
  late final _heard = Tours.instance.heard('${widget.placeId}');
  final _keys = <int, GlobalKey>{};
  bool _autoplayed = false;
  int? _shown;

  GuideWalk get _walk => GuideWalk.instance;
  bool get _on => _walk.isOf('${widget.placeId}');

  @override
  void initState() {
    super.initState();
    _load();
    _walk.addListener(_onWalk);
    _heard.addListener(_maybeDone);
  }

  void _load() {
    unawaited(_sub?.cancel());
    _sub = Tours.instance.load(widget.placeId, pack: widget.pack, city: widget.city, cityId: widget.cityId).listen((s) {
      if (!mounted) return;
      setState(() => _state = s);
      if (widget.listen && !_autoplayed && s is TourReady) {
        _autoplayed = true;
        // After the first frame, so the stops exist to scroll to.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_on) unawaited(_start(TourPlan.ofTour(s.place, s.tour), ask: false));
        });
      }
      // The always-on notification says where Saarthi is guiding, with a button back here.
      if (s is TourReady) TripLineSync.instance.touring(s.place.id, s.place.name);
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _walk.removeListener(_onWalk);
    _heard.removeListener(_maybeDone);
    // One after the other is for this page; with the traveller it goes on in the pocket.
    if (_on && !_walk.follows) _walk.end();
    super.dispose();
  }

  Tour? get _tour => switch (_state) {
    TourReady(:final tour) => tour,
    _ => null,
  };

  Object? _was;

  /// The stop that is told comes into view.
  void _onWalk() {
    final at = _on ? _walk.telling?.id : null;
    final now = (_on, at, _walk.playing, _walk.welcoming);
    if (now == _was || !mounted) return;
    _was = now;
    setState(() {});
    if (at == _shown) return;
    _shown = at;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_keys[at]?.currentContext case final c? when mounted) {
        unawaited(
          Scrollable.ensureVisible(
            c,
            duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : AppMotion.long,
            alignment: 0.15,
          ),
        );
      }
    });
  }

  /// Whether they stand at the sight, so near that its stories can follow them.
  bool _here(TourPlan plan) {
    final f = LocationService.instance.lastFix.value;
    return plan.follows &&
        f != null &&
        f.age < const Duration(minutes: 15) &&
        (plan.metresFrom(f.lat, f.lon) ?? 1e9) < 400;
  }

  Future<void> _start(TourPlan plan, {bool ask = true, int? at}) async {
    var follow = at == null && _here(plan);
    if (follow) follow = ask ? await mayFollow() : (await LocationService.instance.grant()).allowed;
    if (mounted) _walk.start(plan, follow: follow, at: at);
  }

  void _tell(TourPlan plan, int i) {
    if (!_on) {
      unawaited(_start(plan, at: i));
    } else if (_walk.telling?.id == i) {
      _walk.toggle();
    } else {
      _walk.tell(i);
    }
  }

  void _toggleSeen(int i) {
    final seen = _heard.value;
    final now = seen.contains(i) ? ({...seen}..remove(i)) : {...seen, i};
    _on ? _walk.setHeard(now) : Tours.instance.setHeard('${widget.placeId}', now);
  }

  /// Every stop seen: the notification goes back to the trip.
  void _maybeDone() {
    if (mounted) setState(() {});
    final tour = _tour;
    if (tour != null && tour.stops.indexed.every((s) => _heard.value.contains(s.$1))) {
      TripLineSync.instance.toured();
    }
  }

  void _ask({String? question, bool photo = false}) {
    final s = _state;
    if (s is! TourReady) return;
    if (_on) _walk.hold();
    unawaited(
      showGuideAsk(
        context,
        place: s.place,
        tour: s.tour,
        stop: _on ? _walk.telling?.id ?? _walk.last : null,
        question: question,
        photo: photo,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Guided tour',
    fallbackRoute: widget.cityId != null ? Routes.cityGuide(widget.cityId!) : Routes.home,
    actions: [
      if (_state is TourReady)
        IconButton(
          tooltip: 'What is this? Ask with a photo',
          icon: const Icon(Iconsax.camera),
          onPressed: () => _ask(photo: true),
        ),
    ],
    bodyBuilder: (context, inset) => switch (_state) {
      TourLoading() => const Center(child: CircularProgressIndicator()),
      TourWriting(:final place) => ListView(
        padding: inset,
        children: [_Writing(name: place?.name ?? widget.pack?.name)],
      ),
      TourMissing(:final message, :final offline) => ListView(
        padding: inset,
        children: [_Missing(message: message, offline: offline, onRetry: _load)],
      ),
      TourReady(:final place, :final tour) => _ready(context, place, tour, TourPlan.ofTour(place, tour), inset),
    },
  );

  Widget _ready(BuildContext context, TourPlace place, Tour tour, TourPlan plan, EdgeInsets inset) {
    final seen = _heard.value;
    final n = tour.stops.indexed.where((s) => seen.contains(s.$1)).length;
    final playing = _on && _walk.playing;
    return Stack(
      children: [
        ListView(
          padding: inset.copyWith(bottom: inset.bottom + 150),
          children: [
            _Hero(
              place: place,
              tour: tour,
              playing: playing,
              begun: _on,
              onPlay: () => _on ? _walk.toggle() : unawaited(_start(plan)),
              onAsk: () => _ask(),
            ),
            if (!_on && _here(plan)) ...[
              const SizedBox(height: AppSpacing.md),
              const PointLine(
                icon: Iconsax.location,
                text: 'You are here: each story begins by itself when you reach its stop. Bring headphones.',
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            _Tiles(place: place, tour: tour),
            if (tour.etiquette.isNotEmpty) ...[
              const TourHeading('Before you go in', Iconsax.info_circle),
              _Etiquette(lines: tour.etiquette),
            ],
            if (tour.welcome.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              _GuideSays(
                text: tour.welcome,
                speaking: playing && _walk.welcoming,
                onListen: () => _on && _walk.welcoming ? _walk.toggle() : _walk.welcome(plan),
              ),
            ],
            TourHeading('The tour', Iconsax.routing_2, trailing: '$n of ${tour.stops.length} seen'),
            TourProgress(seen: n, total: tour.stops.length),
            const SizedBox(height: AppSpacing.md),
            for (final (i, stop) in tour.stops.indexed)
              StopRail(
                key: _keys.putIfAbsent(i, GlobalKey.new),
                n: i + 1,
                last: i == tour.stops.length - 1,
                seen: seen.contains(i),
                current: _on && _walk.telling?.id == i,
                child: _Stop(
                  stop: stop,
                  seen: seen.contains(i),
                  speaking: playing && _walk.telling?.id == i,
                  onListen: () => _tell(plan, i),
                  onSeen: () => _toggleSeen(i),
                  onAsk: () => _ask(question: 'Tell me more about ${stop.title}.'),
                ),
              ),
            if (tour.didYouKnow.isNotEmpty) ...[
              const TourHeading('Did you know', Iconsax.lamp_on),
              _DidYouKnow(lines: tour.didYouKnow),
            ],
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                if (place.lat != null && place.lng != null)
                  DetailsLink(
                    label: 'Directions',
                    icon: Iconsax.routing,
                    onTap: () => WayOnMap.show(
                      context,
                      place.name,
                      lat: place.lat,
                      lng: place.lng,
                      googleId: place.googlePlaceId,
                    ),
                  ),
                if (tour.sources.isNotEmpty)
                  DetailsLink(
                    label: 'Sources (${tour.sources.length})',
                    icon: Iconsax.document_text,
                    onTap: () => _showSources(context, place.name, tour),
                  ),
              ],
            ),
          ],
        ),
        Positioned(
          left: AppSpacing.md,
          right: AppSpacing.md,
          bottom: MediaQuery.paddingOf(context).bottom + AppSpacing.md,
          child: StoryBar(plan: plan, onStart: () => unawaited(_start(plan)), onAsk: () => _ask()),
        ),
      ],
    );
  }
}

void _showSources(BuildContext context, String name, Tour tour) => unawaited(
  showQuickCard<void>(
    context,
    builder: (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Where this tour comes from', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Saarthi wrote the tour of $name only from these sources. A stop with nothing behind it was left out.',
          style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.md),
        for (final s in tour.sources)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: IconDisc(s.url == null ? Iconsax.book_1 : Iconsax.global, size: 32, iconSize: 16),
            title: Text(s.label, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: s.licence == null ? null : Text(s.licence!),
            trailing: s.url == null ? null : const Icon(Iconsax.export_3, size: 16),
            onTap: s.url == null
                ? null
                : () => unawaited(launchUrl(Uri.parse(s.url!), mode: LaunchMode.externalApplication)),
          ),
      ],
    ),
  ),
);

class _Hero extends StatelessWidget {
  const _Hero({
    required this.place,
    required this.tour,
    required this.playing,
    required this.begun,
    required this.onPlay,
    required this.onAsk,
  });

  final TourPlace place;
  final Tour tour;
  final bool playing, begun;
  final VoidCallback onPlay;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sub = [placeCategoryLabel(place.category), ?place.city, ?tour.era].join('  ·  ');
    final picture = place.picture;
    final words = Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (picture == null) ...[IconDisc(cardIcon(tour.icon), size: 48), const SizedBox(width: AppSpacing.md)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'YOUR GUIDE AT',
                      style: TextStyle(
                        fontSize: 10.5,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                    Text(
                      place.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 21,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (tour.hook.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              tour.hook,
              style: TextStyle(fontSize: 15, height: 1.35, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onPlay,
                  icon: Icon(playing ? Iconsax.pause : Iconsax.headphone, size: 18),
                  label: Text(playing ? 'Pause' : begun ? 'Go on' : 'Start tour'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onAsk,
                  icon: const Icon(Iconsax.message_question, size: 18),
                  label: const Text('Ask the guide'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: AppRadii.lgAll,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.primary.withValues(alpha: 0.16), scheme.surfaceContainer],
        ),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: picture == null
          ? words
          : Column(
              children: [
                SightBanner(place.photos, picture: picture, height: 184, meanwhile: CategoryBand(place.category)),
                words,
              ],
            ),
    );
  }
}

class _Tiles extends StatelessWidget {
  const _Tiles({required this.place, required this.tour});

  final TourPlace place;
  final Tour tour;

  @override
  Widget build(BuildContext context) {
    final tiles = <Glance>[
      Glance(Iconsax.routing_2, 'Stops', '${tour.stops.length} stops'),
      if (tour.timeNeeded case final t?) Glance(Iconsax.timer_1, 'Time needed', t),
      if (place.hours case final h?) Glance(Iconsax.clock, 'Open', h, wide: h.length > 26),
      if (place.tickets case final t?) Glance(Iconsax.ticket, 'Tickets', t, wide: t.length > 26),
    ];
    return GlanceGrid(tiles);
  }
}

/// Etiquette as icon chips: shoes, dress, photos, silence.
class _Etiquette extends StatelessWidget {
  const _Etiquette({required this.lines});

  final List<String> lines;

  static IconData _icon(String l) {
    final t = l.toLowerCase();
    if (t.contains('no photo') || t.contains('not allowed') && (t.contains('photo') || t.contains('camera'))) {
      return Icons.no_photography_outlined;
    }
    if (t.contains('photo') || t.contains('camera')) return Iconsax.camera;
    if (t.contains('shoe') || t.contains('footwear') || t.contains('barefoot')) return Icons.do_not_step_outlined;
    if (t.contains('dress') || t.contains('cover') || t.contains('shoulder')) return Icons.checkroom_outlined;
    if (t.contains('silen') || t.contains('quiet')) return Icons.volume_off_outlined;
    if (t.contains('touch')) return Icons.do_not_touch_outlined;
    if (t.contains('guide') || t.contains('₹') || t.contains('rs')) return Iconsax.danger;
    return Iconsax.info_circle;
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [for (final l in lines) PointLine(icon: _icon(l), text: l)],
  );
}

/// The guide speaking: an avatar and a bubble, with Listen.
class _GuideSays extends StatelessWidget {
  const _GuideSays({required this.text, required this.speaking, required this.onListen});

  final String text;
  final bool speaking;
  final VoidCallback onListen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const IconDisc(Icons.record_voice_over_outlined, size: 36),
        const SizedBox(width: AppSpacing.sm + 2),
        Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm + 2, AppSpacing.sm, AppSpacing.xs),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.07),
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(16),
                topLeft: Radius.circular(4),
              ),
              border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InlineExpand(
                  text: text,
                  style: TextStyle(fontSize: 14, height: 1.45, color: AppColors.textPrimary),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: onListen,
                    icon: Icon(speaking ? Iconsax.pause : Iconsax.volume_high, size: 16),
                    label: Text(speaking ? 'Pause' : 'Listen'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// What there is to see at one stop.
class _Stop extends StatelessWidget {
  const _Stop({
    required this.stop,
    required this.seen,
    required this.speaking,
    required this.onListen,
    required this.onSeen,
    required this.onAsk,
  });

  final TourStop stop;
  final bool seen, speaking;
  final VoidCallback onListen, onSeen, onAsk;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconDisc(cardIcon(stop.icon), size: 32, iconSize: 17),
            const SizedBox(width: AppSpacing.sm + 2),
            Expanded(
              child: Text(
                stop.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
            ),
          ],
        ),
        if (stop.points.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm + 2),
          for (final p in stop.points) _Dot(p),
        ],
        if (stop.lookFor case final l?) ...[const SizedBox(height: AppSpacing.xs), _LookFor(l)],
        if (stop.story.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          InlineExpand(
            text: stop.story,
            collapsedLines: 2,
            style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textSecondary),
          ),
        ],
        Row(
          children: [
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              ),
              onPressed: onListen,
              icon: Icon(speaking ? Iconsax.pause : Iconsax.volume_high, size: 16),
              label: Text(speaking ? 'Pause' : 'Listen'),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              ),
              onPressed: onAsk,
              icon: const Icon(Iconsax.message_question, size: 16),
              label: const Text('Ask'),
            ),
            const Spacer(),
            IconButton(
              tooltip: seen ? 'Mark as not seen' : 'Mark as seen',
              visualDensity: VisualDensity.compact,
              onPressed: onSeen,
              icon: FlushIcon(
                seen ? Iconsax.tick_circle5 : Iconsax.tick_circle,
                size: 20,
                color: seen ? AppColors.success : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.xs + 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 7, left: 2, right: AppSpacing.sm + 2),
          child: Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
          ),
        ),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 13.5, height: 1.4, color: AppColors.textPrimary)),
        ),
      ],
    ),
  );
}

class _LookFor extends StatelessWidget {
  const _LookFor(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 2, vertical: AppSpacing.sm),
    decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.1), borderRadius: AppRadii.smAll),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Iconsax.eye, size: 16, color: AppColors.warning),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'Look for  ',
                  style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                TextSpan(text: text),
              ],
            ),
            style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textPrimary),
          ),
        ),
      ],
    ),
  );
}

class _DidYouKnow extends StatelessWidget {
  const _DidYouKnow({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: lines.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
        itemBuilder: (context, i) => Container(
          width: lines.length == 1 ? MediaQuery.sizeOf(context).width - AppSpacing.lg * 2 : 248,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: AppRadii.mdAll,
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconDisc(Iconsax.lamp_on, color: AppColors.warning, size: 28, iconSize: 15),
              const SizedBox(height: AppSpacing.sm),
              Expanded(
                child: Text(
                  lines[i],
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, height: 1.35, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Writing extends StatelessWidget {
  const _Writing({this.name});

  final String? name;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xxl),
    child: Column(
      children: [
        const IconDisc(Icons.history_edu_outlined, size: 64),
        const SizedBox(height: AppSpacing.lg),
        Text(
          name == null ? 'Saarthi is preparing your tour' : 'Preparing your tour of $name',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Reading what is known about the place. Under a minute, and only the first time.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.4, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.lg),
        const SizedBox(width: 160, child: LinearProgressIndicator()),
        const SizedBox(height: AppSpacing.xl),
        for (final (icon, text) in const [
          (Iconsax.book_1, 'History and stories from checked sources'),
          (Iconsax.routing_2, 'Stops in the order you will meet them'),
          (Iconsax.headphone, 'Read aloud, one stop after the other'),
        ])
          PointLine(icon: icon, text: text),
      ],
    ),
  );
}

class _Missing extends StatelessWidget {
  const _Missing({required this.message, required this.offline, required this.onRetry});

  final String message;
  final bool offline;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xxl),
    child: Column(
      children: [
        IconDisc(offline ? Iconsax.wifi_square : Iconsax.book_1, size: 64, color: AppColors.textSecondary),
        const SizedBox(height: AppSpacing.lg),
        Text(
          offline ? 'No tour on this phone yet' : 'No tour for this place yet',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.4, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.lg),
        OutlinedButton.icon(
          onPressed: onRetry,
          icon: const Icon(Iconsax.refresh, size: 18),
          label: const Text('Try again'),
        ),
      ],
    ),
  );
}
