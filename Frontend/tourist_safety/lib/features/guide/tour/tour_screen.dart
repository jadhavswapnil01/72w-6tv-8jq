import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/core/ui/flush_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/ui/glance.dart';
import '../../../core/ui/place_picture.dart';
import '../../../core/ui/presentation.dart';
import '../../../utils/app_colors.dart';
import '../../../widgets/app_page.dart';
import '../../ai/assistant/assistant_language.dart';
import '../../ai/assistant/chat_cards.dart' show cardIcon;
import '../../ai/assistant/voice_io.dart';
import '../../map/way_on_map.dart';
import '../../trips/trip_line.dart';
import '../city_pack.dart';
import '../guide_sheets.dart' show CategoryBand;
import 'guide_ask_sheet.dart';
import 'tour.dart';

/// What the city guide hands the tour screen (`extra` of [Routes.tour]).
typedef TourArgs = ({PackPlace place, String? city, int? cityId});

/// Saarthi as a guide at one place: the tour as stops in visiting order, read aloud one after the
/// other like an audio guide, with a guide to ask about anything (or a photo of it).
class TourScreen extends StatefulWidget {
  const TourScreen({
    super.key,
    required this.placeId,
    this.pack,
    this.city,
    this.cityId,
    this.listen = false,
  });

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
  Set<int> _seen = {};
  final _keys = <int, GlobalKey>{};
  final _scroll = ScrollController();

  /// The stop being read (-1 is the welcome); null when the guide is quiet.
  int? _at;
  bool _playing = false;
  bool _autoplayed = false;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(
      Tours.instance
          .seen(widget.placeId)
          .then((s) => mounted ? setState(() => _seen = s) : null),
    );
    VoiceIo.instance.speaking.addListener(_onSpeaking);
  }

  void _load() {
    unawaited(_sub?.cancel());
    _sub = Tours.instance
        .load(
          widget.placeId,
          pack: widget.pack,
          city: widget.city,
          cityId: widget.cityId,
        )
        .listen((s) {
          if (!mounted) return;
          setState(() => _state = s);
          if (widget.listen && !_autoplayed && s is TourReady) {
            _autoplayed = true;
            // After the first frame, so the stops exist to scroll to.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_playing)
                unawaited(_play(s.tour.welcome.isNotEmpty ? -1 : 0));
            });
          }
          // The always-on notification says where Saarthi is guiding, with a button back here.
          if (s is TourReady)
            TripLineSync.instance.touring(s.place.id, s.place.name);
        });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    VoiceIo.instance.speaking.removeListener(_onSpeaking);
    if (_playing) unawaited(VoiceIo.instance.stopSpeaking());
    _scroll.dispose();
    super.dispose();
  }

  Tour? get _tour => switch (_state) {
    TourReady(:final tour) => tour,
    _ => null,
  };

  /// A stop finished: the next one follows after a breath, as a guide walks on.
  void _onSpeaking() {
    if (VoiceIo.instance.speaking.value || !_playing) return;
    final tour = _tour, at = _at;
    if (tour == null || at == null) return;
    if (at + 1 >= tour.stops.length) {
      setState(() => _playing = false);
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      if (mounted && _playing && !VoiceIo.instance.speaking.value && _at == at)
        unawaited(_play(at + 1));
    });
  }

  Future<void> _play(int i) async {
    final tour = _tour;
    if (tour == null) return;
    final text = i < 0 ? tour.welcome : tour.stops[i].spoken(i + 1);
    setState(() {
      _at = i;
      _playing = true;
      if (i >= 0) _seen = {..._seen, i};
    });
    if (i >= 0) {
      unawaited(Tours.instance.setSeen(widget.placeId, _seen));
      _maybeDone();
      final key = _keys[i];
      if (key?.currentContext case final c?) {
        unawaited(
          Scrollable.ensureVisible(
            c,
            duration: const Duration(milliseconds: 350),
            alignment: 0.15,
          ),
        );
      }
    }
    await VoiceIo.instance.stopSpeaking();
    // stopSpeaking reports "not speaking"; keep the guide going.
    if (!mounted || _at != i) return;
    setState(() => _playing = true);
    await VoiceIo.instance.speak(
      text.isEmpty ? tour.stops.first.spoken(1) : text,
      language: AssistantLanguage.english,
    );
  }

  Future<void> _pause() async {
    setState(() => _playing = false);
    await VoiceIo.instance.stopSpeaking();
  }

  void _toggle() {
    if (_playing) {
      unawaited(_pause());
    } else {
      final at = _at;
      unawaited(_play(at ?? (_tour?.welcome.isNotEmpty == true ? -1 : 0)));
    }
  }

  void _step(int by) {
    final tour = _tour;
    if (tour == null) return;
    final next = ((_at ?? -1) + by).clamp(0, tour.stops.length - 1);
    unawaited(_play(next));
  }

  void _toggleSeen(int i) {
    setState(
      () => _seen = _seen.contains(i) ? ({..._seen}..remove(i)) : {..._seen, i},
    );
    unawaited(Tours.instance.setSeen(widget.placeId, _seen));
    _maybeDone();
  }

  /// Every stop seen: the notification goes back to the trip.
  void _maybeDone() {
    final tour = _tour;
    if (tour != null &&
        _seen.where((i) => i < tour.stops.length).length == tour.stops.length) {
      TripLineSync.instance.toured();
    }
  }

  void _ask({String? question, bool photo = false}) {
    final s = _state;
    if (s is! TourReady) return;
    if (_playing) unawaited(_pause());
    final at = _at;
    unawaited(
      showGuideAsk(
        context,
        place: s.place,
        tour: s.tour,
        stop: at != null && at >= 0 ? at : null,
        question: question,
        photo: photo,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Guided tour',
    fallbackRoute: widget.cityId != null
        ? Routes.cityGuide(widget.cityId!)
        : Routes.home,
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
        children: [
          _Missing(message: message, offline: offline, onRetry: _load),
        ],
      ),
      TourReady(:final place, :final tour) => Stack(
        children: [
          ListView(
            controller: _scroll,
            padding: inset.copyWith(bottom: inset.bottom + 88),
            children: [
              _Hero(
                place: place,
                tour: tour,
                playing: _playing,
                onPlay: _toggle,
                onAsk: () => _ask(),
              ),
              const SizedBox(height: AppSpacing.md),
              _Tiles(place: place, tour: tour),
              if (tour.etiquette.isNotEmpty) ...[
                const _Heading('Before you go in', Iconsax.info_circle),
                _Etiquette(lines: tour.etiquette),
              ],
              if (tour.welcome.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                _GuideSays(
                  text: tour.welcome,
                  speaking: _playing && _at == -1,
                  onListen: () => _at == -1 && _playing ? _pause() : _play(-1),
                ),
              ],
              _Heading(
                'The tour',
                Iconsax.routing_2,
                trailing:
                    '${_seen.where((i) => i < tour.stops.length).length} of ${tour.stops.length} seen',
              ),
              _Progress(
                seen: _seen.where((i) => i < tour.stops.length).length,
                total: tour.stops.length,
              ),
              const SizedBox(height: AppSpacing.md),
              for (final (i, stop) in tour.stops.indexed)
                _StopTile(
                  key: _keys.putIfAbsent(i, GlobalKey.new),
                  n: i + 1,
                  stop: stop,
                  last: i == tour.stops.length - 1,
                  seen: _seen.contains(i),
                  current: _at == i,
                  speaking: _playing && _at == i,
                  onListen: () => _playing && _at == i ? _pause() : _play(i),
                  onSeen: () => _toggleSeen(i),
                  onAsk: () =>
                      _ask(question: 'Tell me more about ${stop.title}.'),
                ),
              if (tour.didYouKnow.isNotEmpty) ...[
                const _Heading('Did you know', Iconsax.lamp_on),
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
            child: _AudioBar(
              tour: tour,
              at: _at,
              playing: _playing,
              onToggle: _toggle,
              onPrev: (_at ?? 0) > 0 ? () => _step(-1) : null,
              onNext: (_at ?? -1) < tour.stops.length - 1
                  ? () => _step(1)
                  : null,
              onAsk: () => _ask(),
            ),
          ),
        ],
      ),
    },
  );
}

void _showSources(BuildContext context, String name, Tour tour) => unawaited(
  showQuickCard<void>(
    context,
    builder: (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Where this tour comes from',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Saarthi wrote the tour of $name only from these sources. A stop with nothing behind it was left out.',
          style: TextStyle(
            fontSize: 12.5,
            height: 1.4,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        for (final s in tour.sources)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: IconDisc(
              s.url == null ? Iconsax.book_1 : Iconsax.global,
              size: 32,
              iconSize: 16,
            ),
            title: Text(s.label, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: s.licence == null ? null : Text(s.licence!),
            trailing: s.url == null
                ? null
                : const Icon(Iconsax.export_3, size: 16),
            onTap: s.url == null
                ? null
                : () => unawaited(
                    launchUrl(
                      Uri.parse(s.url!),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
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
    required this.onPlay,
    required this.onAsk,
  });

  final TourPlace place;
  final Tour tour;
  final bool playing;
  final VoidCallback onPlay;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sub = [
      placeCategoryLabel(place.category),
      ?place.city,
      ?tour.era,
    ].join('  ·  ');
    final picture = place.picture;
    final words = Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (picture == null) ...[
                IconDisc(cardIcon(tour.icon), size: 48),
                const SizedBox(width: AppSpacing.md),
              ],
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
          if (tour.hook.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              tour.hook,
              style: TextStyle(
                fontSize: 15,
                height: 1.35,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onPlay,
                  icon: Icon(
                    playing ? Iconsax.pause : Iconsax.headphone,
                    size: 18,
                  ),
                  label: Text(playing ? 'Pause' : 'Start tour'),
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
          colors: [
            AppColors.primary.withValues(alpha: 0.16),
            scheme.surfaceContainer,
          ],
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
      if (tour.timeNeeded case final t?)
        Glance(Iconsax.timer_1, 'Time needed', t),
      if (place.hours case final h?)
        Glance(Iconsax.clock, 'Open', h, wide: h.length > 26),
      if (place.tickets case final t?)
        Glance(Iconsax.ticket, 'Tickets', t, wide: t.length > 26),
    ];
    return GlanceGrid(tiles);
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, this.icon, {this.trailing});

  final String text;
  final IconData icon;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.sm),
    child: Row(
      children: [
        Icon(icon, size: 18, color: AppColors.primary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        if (trailing case final t?)
          Text(
            t,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
      ],
    ),
  );
}

class _Progress extends StatelessWidget {
  const _Progress({required this.seen, required this.total});

  final int seen;
  final int total;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: AppRadii.pillAll,
    child: LinearProgressIndicator(
      value: total == 0 ? 0 : seen / total,
      minHeight: 6,
      backgroundColor: AppColors.primary.withValues(alpha: 0.12),
    ),
  );
}

/// Etiquette as icon chips: shoes, dress, photos, silence.
class _Etiquette extends StatelessWidget {
  const _Etiquette({required this.lines});

  final List<String> lines;

  static IconData _icon(String l) {
    final t = l.toLowerCase();
    if (t.contains('no photo') ||
        t.contains('not allowed') &&
            (t.contains('photo') || t.contains('camera'))) {
      return Icons.no_photography_outlined;
    }
    if (t.contains('photo') || t.contains('camera')) return Iconsax.camera;
    if (t.contains('shoe') || t.contains('footwear') || t.contains('barefoot'))
      return Icons.do_not_step_outlined;
    if (t.contains('dress') || t.contains('cover') || t.contains('shoulder'))
      return Icons.checkroom_outlined;
    if (t.contains('silen') || t.contains('quiet'))
      return Icons.volume_off_outlined;
    if (t.contains('touch')) return Icons.do_not_touch_outlined;
    if (t.contains('guide') || t.contains('₹') || t.contains('rs'))
      return Iconsax.danger;
    return Iconsax.info_circle;
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [for (final l in lines) PointLine(icon: _icon(l), text: l)],
  );
}

/// The guide speaking: an avatar and a bubble, with Listen.
class _GuideSays extends StatelessWidget {
  const _GuideSays({
    required this.text,
    required this.speaking,
    required this.onListen,
  });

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
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm + 2,
              AppSpacing.sm,
              AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.07),
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(16),
                topLeft: Radius.circular(4),
              ),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InlineExpand(
                  text: text,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.45,
                    color: AppColors.textPrimary,
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: onListen,
                    icon: Icon(
                      speaking ? Iconsax.pause : Iconsax.volume_high,
                      size: 16,
                    ),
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

/// One stop on the timeline: a numbered marker on the rail, then the card.
class _StopTile extends StatelessWidget {
  const _StopTile({
    super.key,
    required this.n,
    required this.stop,
    required this.last,
    required this.seen,
    required this.current,
    required this.speaking,
    required this.onListen,
    required this.onSeen,
    required this.onAsk,
  });

  final int n;
  final TourStop stop;
  final bool last;
  final bool seen;
  final bool current;
  final bool speaking;
  final VoidCallback onListen;
  final VoidCallback onSeen;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final filled = seen || current;
    return Stack(
      children: [
        if (!last)
          Positioned(
            left: 13,
            top: 30,
            bottom: 0,
            child: Container(
              width: 2,
              color: seen
                  ? AppColors.primary.withValues(alpha: 0.5)
                  : scheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(left: 40, bottom: AppSpacing.md),
          child: Container(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: AppRadii.mdAll,
              border: Border.all(
                color: current
                    ? AppColors.primary.withValues(alpha: 0.6)
                    : scheme.outlineVariant.withValues(alpha: 0.5),
                width: current ? 1.5 : 1,
              ),
            ),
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
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (stop.points.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm + 2),
                  for (final p in stop.points) _Dot(p),
                ],
                if (stop.lookFor case final l?) ...[
                  const SizedBox(height: AppSpacing.xs),
                  _LookFor(l),
                ],
                if (stop.story.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  InlineExpand(
                    text: stop.story,
                    collapsedLines: 2,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                Row(
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                        ),
                      ),
                      onPressed: onListen,
                      icon: Icon(
                        speaking ? Iconsax.pause : Iconsax.volume_high,
                        size: 16,
                      ),
                      label: Text(speaking ? 'Pause' : 'Listen'),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                        ),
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
                        color: seen
                            ? AppColors.success
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 0,
          top: AppSpacing.md,
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: filled ? AppColors.primary : scheme.surface,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.primary, width: 2),
            ),
            child: seen && !current
                ? Icon(Icons.check_rounded, size: 15, color: scheme.onPrimary)
                : Text(
                    '$n',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: filled ? scheme.onPrimary : AppColors.primary,
                    ),
                  ),
          ),
        ),
      ],
    );
  }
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
          padding: const EdgeInsets.only(
            top: 7,
            left: 2,
            right: AppSpacing.sm + 2,
          ),
          child: Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
            ),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: AppColors.textPrimary,
            ),
          ),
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
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.sm + 2,
      vertical: AppSpacing.sm,
    ),
    decoration: BoxDecoration(
      color: AppColors.warning.withValues(alpha: 0.1),
      borderRadius: AppRadii.smAll,
    ),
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
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                TextSpan(text: text),
              ],
            ),
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: AppColors.textPrimary,
            ),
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
          width: lines.length == 1
              ? MediaQuery.sizeOf(context).width - AppSpacing.lg * 2
              : 248,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: AppRadii.mdAll,
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconDisc(
                Iconsax.lamp_on,
                color: AppColors.warning,
                size: 28,
                iconSize: 15,
              ),
              const SizedBox(height: AppSpacing.sm),
              Expanded(
                child: Text(
                  lines[i],
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    color: AppColors.textPrimary,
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

/// The audio guide, always at hand: what is playing, back, play or pause, next, and the guide.
class _AudioBar extends StatelessWidget {
  const _AudioBar({
    required this.tour,
    required this.at,
    required this.playing,
    required this.onToggle,
    required this.onPrev,
    required this.onNext,
    required this.onAsk,
  });

  final Tour tour;
  final int? at;
  final bool playing;
  final VoidCallback onToggle;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final i = at;
    final (label, title) = switch (i) {
      null => ('AUDIO GUIDE', '${tour.stops.length} stops, read aloud'),
      -1 => ('WELCOME', 'Before you start'),
      _ => ('STOP ${i + 1} OF ${tour.stops.length}', tour.stops[i].title),
    };
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: AppRadii.lgAll,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.sm,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 10,
                      letterSpacing: 0.7,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Previous stop',
              onPressed: onPrev,
              icon: const Icon(Iconsax.previous, size: 20),
            ),
            IconButton.filled(
              tooltip: playing ? 'Pause' : 'Play',
              onPressed: onToggle,
              icon: Icon(playing ? Iconsax.pause : Iconsax.play, size: 20),
            ),
            IconButton(
              tooltip: 'Next stop',
              onPressed: onNext,
              icon: const Icon(Iconsax.next, size: 20),
            ),
            IconButton(
              tooltip: 'Ask the guide',
              onPressed: onAsk,
              icon: const Icon(Iconsax.message_question, size: 20),
            ),
          ],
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
          name == null
              ? 'Saarthi is preparing your tour'
              : 'Preparing your tour of $name',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Reading what is known about the place. Under a minute, and only the first time.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.4,
            color: AppColors.textSecondary,
          ),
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
  const _Missing({
    required this.message,
    required this.offline,
    required this.onRetry,
  });

  final String message;
  final bool offline;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xxl),
    child: Column(
      children: [
        IconDisc(
          offline ? Iconsax.wifi_square : Iconsax.book_1,
          size: 64,
          color: AppColors.textSecondary,
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          offline ? 'No tour on this phone yet' : 'No tour for this place yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.4,
            color: AppColors.textSecondary,
          ),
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
