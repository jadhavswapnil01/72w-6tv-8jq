import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/location/location_service.dart';
import '../../../core/ui/motion.dart';
import '../../../utils/app_colors.dart';
import '../../location/location_switch.dart';
import '../../near/near.dart' show metresText;
import 'guide_walk.dart';
import 'tour_follow.dart';

/// What a tour of one sight and a walk past several have in common: headings, the rail of stops, and the sound at the lower edge.

const _figures = [FontFeature.tabularFigures()];

String _clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// "45 min", "1 h 10 min".
String longText(int minutes) {
  final five = minutes < 20 ? minutes : (minutes / 5).round() * 5;
  return five < 60 ? '$five min' : ['${five ~/ 60} h', if (five % 60 > 0) '${five % 60} min'].join(' ');
}

class TourHeading extends StatelessWidget {
  const TourHeading(this.text, this.icon, {super.key, this.trailing});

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
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
        ),
        if (trailing case final t?)
          Text(
            t,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
          ),
      ],
    ),
  );
}

class TourProgress extends StatelessWidget {
  const TourProgress({super.key, required this.seen, required this.total});

  final int seen, total;

  @override
  Widget build(BuildContext context) => _Bar(value: total == 0 ? 0 : seen / total, height: 6);
}

class _Bar extends StatelessWidget {
  const _Bar({required this.value, this.height = 4});

  final double value;
  final double height;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: value.clamp(0, 1)),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.long,
    curve: AppMotion.standard,
    builder: (context, v, _) => ClipRRect(
      borderRadius: AppRadii.pillAll,
      child: LinearProgressIndicator(value: v, minHeight: height, backgroundColor: AppColors.primary.withValues(alpha: 0.12)),
    ),
  );
}

/// One stop on the rail: its number, or a tick once it was heard, beside its card. [gap] stands on the rail below it.
class StopRail extends StatelessWidget {
  const StopRail({super.key, required this.n, required this.last, required this.seen, required this.current, required this.child, this.gap});

  final int n;
  final bool last, seen, current;
  final Widget child;
  final String? gap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final filled = seen || current;
    final still = MediaQuery.disableAnimationsOf(context);
    return Stack(
      children: [
        if (!last)
          Positioned(
            left: 13,
            top: 30,
            bottom: 0,
            child: Container(width: 2, color: seen ? AppColors.primary.withValues(alpha: 0.5) : scheme.outlineVariant.withValues(alpha: 0.7)),
          ),
        Padding(
          padding: EdgeInsets.only(left: 40, bottom: gap == null ? AppSpacing.md : 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AnimatedContainer(
                duration: still ? Duration.zero : AppMotion.medium,
                curve: AppMotion.standard,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: AppRadii.mdAll,
                  border: Border.all(
                    color: current ? AppColors.primary.withValues(alpha: 0.6) : scheme.outlineVariant.withValues(alpha: 0.5),
                    width: current ? 1.5 : 1,
                  ),
                ),
                child: child,
              ),
              if (gap case final g?)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm, horizontal: AppSpacing.xs),
                  child: Row(
                    children: [
                      Icon(Icons.directions_walk_rounded, size: 15, color: AppColors.textSecondary),
                      const SizedBox(width: AppSpacing.xs + 2),
                      Text(
                        g,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Positioned(
          left: 0,
          top: AppSpacing.md,
          child: AnimatedContainer(
            duration: still ? Duration.zero : AppMotion.medium,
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
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: filled ? scheme.onPrimary : AppColors.primary),
                  ),
          ),
        ),
      ],
    );
  }
}

/// The sound, always at hand: what is told and how far in it is, or the next stop and how far away it is.
class StoryBar extends StatelessWidget {
  const StoryBar({super.key, required this.plan, required this.onStart, this.onAsk, this.label = 'AUDIO GUIDE'});

  final TourPlan plan;
  final String label;
  final VoidCallback onStart;
  final VoidCallback? onAsk;

  @override
  Widget build(BuildContext context) {
    final walk = GuideWalk.instance;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: AppRadii.lgAll,
      clipBehavior: Clip.antiAlias,
      child: ListenableBuilder(
        listenable: walk,
        builder: (context, _) => AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
          curve: AppMotion.standard,
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
            child: !walk.isOf(plan.key)
                ? _ready(context)
                : walk.over
                ? _over(context, walk)
                : walk.telling != null || walk.welcoming || !walk.follows
                ? _telling(context, walk)
                : _between(context, walk),
          ),
        ),
      ),
    );
  }

  Widget _head(BuildContext context, String caption, String title, List<Widget> actions) => Row(
    children: [
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10, letterSpacing: 0.7, fontWeight: FontWeight.w700, color: AppColors.primary, fontFeatures: _figures),
            ),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
          ],
        ),
      ),
      ...actions,
    ],
  );

  Widget? get _ask =>
      onAsk == null ? null : IconButton(tooltip: 'Ask the guide', onPressed: onAsk, icon: const Icon(Iconsax.message_question, size: 20));

  Widget _ready(BuildContext context) => _head(context, label, '${plan.stops.length} stories, ${longText(plan.minutes)} to listen', [
    IconButton.filled(tooltip: 'Start', onPressed: onStart, icon: const Icon(Iconsax.play, size: 20)),
    ?_ask,
  ]);

  Widget _end(GuideWalk walk) => IconButton(
    tooltip: 'End',
    onPressed: walk.end,
    icon: Icon(Icons.close_rounded, size: 20, color: AppColors.textSecondary),
  );

  Widget _over(BuildContext context, GuideWalk walk) => _head(context, 'ALL HEARD', 'That was ${plan.title}', [
    TextButton(
      onPressed: () {
        final follow = walk.follows;
        walk.start(plan, follow: follow);
      },
      child: const Text('Again'),
    ),
    _end(walk),
  ]);

  Widget _telling(BuildContext context, GuideWalk walk) {
    // Between two stories that follow each other the last one stays.
    final v = walk.voice, stop = walk.telling ?? (walk.welcoming ? null : plan.stop(walk.last));
    final n = stop == null ? 0 : plan.stops.indexWhere((s) => s.id == stop.id) + 1;
    final long = v.length > Duration.zero;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _head(context, stop == null ? 'WELCOME' : 'STOP $n OF ${plan.stops.length}', stop?.title ?? 'Before you start', [?_ask, _end(walk)]),
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.sm),
          child: Row(
            children: [
              SizedBox(width: 34, child: Text(_clock(v.at), style: _small)),
              Expanded(
                child: SizedBox(
                  height: 28,
                  child: v.loading
                      ? const Center(child: LinearProgressIndicator(minHeight: 3))
                      : SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                          ),
                          child: Slider(
                            value: long ? (v.at.inMilliseconds / v.length.inMilliseconds).clamp(0, 1).toDouble() : 0,
                            semanticFormatterCallback: (_) => '${_clock(v.at)} of ${_clock(v.length)}',
                            onChanged: v.winds ? (x) => unawaited(v.seek(v.length * x)) : null,
                          ),
                        ),
                ),
              ),
              SizedBox(
                width: 34,
                child: Text(long ? _clock(v.length) : '', textAlign: TextAlign.end, style: _small),
              ),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            SizedBox(
              width: 58,
              child: TextButton(
                onPressed: () => unawaited(v.faster()),
                child: Text(
                  '${v.speed == v.speed.roundToDouble() ? v.speed.round() : v.speed}x',
                  semanticsLabel: 'Speed ${v.speed}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: _figures),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Back 15 seconds',
              onPressed: v.winds ? () => unawaited(v.wind(const Duration(seconds: -15))) : null,
              icon: const Icon(Iconsax.backward_15_seconds, size: 24),
            ),
            IconButton.filled(
              tooltip: v.playing ? 'Pause' : 'Play',
              iconSize: 24,
              onPressed: walk.toggle,
              icon: Icon(v.playing ? Iconsax.pause : Iconsax.play),
            ),
            IconButton(
              tooltip: 'Forward 15 seconds',
              onPressed: v.winds ? () => unawaited(v.wind(const Duration(seconds: 15))) : null,
              icon: const Icon(Iconsax.forward_15_seconds, size: 24),
            ),
            SizedBox(
              width: 58,
              child: IconButton(
                tooltip: 'Next story',
                onPressed: nextStop(plan, walk.heard, last: walk.last) == null ? null : walk.skip,
                icon: const Icon(Iconsax.next, size: 20),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static TextStyle get _small => TextStyle(fontSize: 11, color: AppColors.textSecondary, fontFeatures: _figures);

  Widget _between(BuildContext context, GuideWalk walk) {
    final s = walk.step;
    if (walk.rest != WalkRest.none) {
      final still = walk.rest == WalkRest.still;
      return _head(context, still ? 'RESTING' : 'LOCATION IS OFF', still ? 'You have not moved for a while' : 'Stories cannot follow you', [
        TextButton(onPressed: walk.carryOn, child: Text(still ? 'Carry on' : 'Try again')),
        _end(walk),
      ]);
    }
    final m = s.metres;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: _head(context, walk.heard.isEmpty ? 'FIRST STOP' : 'UP NEXT', s.next?.title ?? '', const [])),
            const SizedBox(width: AppSpacing.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  m == null ? 'Looking' : metresText(m),
                  style: TextStyle(fontSize: 18, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.textPrimary, fontFeatures: _figures),
                ),
                Text(m == null ? 'for you' : s.way ?? 'here', style: _small),
              ],
            ),
            _end(walk),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, AppSpacing.sm, AppSpacing.sm, 0),
          child: _Bar(value: walk.nearer),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                'The story begins when you are there.',
                maxLines: 2,
                style: TextStyle(fontSize: 12, height: 1.3, color: AppColors.textSecondary),
              ),
            ),
            TextButton(onPressed: walk.toggle, child: const Text('Play it now')),
          ],
        ),
      ],
    );
  }
}

/// Over every tab while a walk follows the traveller: how far the next stop is, or what is told, and the way back to it.
class WalkStrip extends StatelessWidget {
  const WalkStrip({super.key});

  static const double height = 56;

  @override
  Widget build(BuildContext context) {
    final walk = GuideWalk.instance;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: walk,
      builder: (context, _) {
        final p = walk.plan;
        if (p == null) return const SizedBox.shrink();
        final told = walk.telling;
        final s = walk.step;
        final (title, sub) = switch (walk) {
          _ when walk.over => ('All stories heard', p.title),
          _ when told != null => (told.title, walk.playing ? 'Your guide is speaking' : 'Paused'),
          _ when walk.welcoming => ('Welcome', p.title),
          _ when walk.rest != WalkRest.none => ('The walk rests', p.title),
          _ => (s.next?.title ?? p.title, s.metres == null ? 'Looking for you' : ['Up next', metresText(s.metres!), ?s.way].join('  ·  ')),
        };
        return PressScale(
          child: Material(
            color: scheme.surfaceContainerHigh,
            elevation: 3,
            shadowColor: Colors.black26,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadii.lgAll,
              side: BorderSide(color: AppColors.primary.withValues(alpha: 0.35)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => context.push(p.route),
              child: SizedBox(
                height: height,
                child: Row(
                  children: [
                    const SizedBox(width: AppSpacing.md),
                    Icon(told == null ? Icons.directions_walk_rounded : Iconsax.headphone, size: 20, color: AppColors.primary),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                          ),
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, height: 1.25, color: AppColors.textSecondary, fontFeatures: _figures),
                          ),
                        ],
                      ),
                    ),
                    if (walk.voice.id != null)
                      IconButton(
                        tooltip: walk.playing ? 'Pause' : 'Play',
                        onPressed: walk.toggle,
                        icon: Icon(walk.playing ? Iconsax.pause : Iconsax.play, size: 20, color: AppColors.primary),
                      ),
                    IconButton(
                      tooltip: 'End the walk',
                      onPressed: walk.end,
                      icon: Icon(Icons.close_rounded, size: 18, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Lets the stories follow the traveller: asks for Location when it is off. False when it may not be read.
Future<bool> mayFollow() async {
  if (!LocationSwitch.instance.current && !await LocationSwitch.instance.turnOn()) return false;
  return (await LocationService.instance.grant(request: true)).allowed;
}
