import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/fold.dart';
import '../../utils/app_colors.dart';
import '../../widgets/loading_skeleton.dart';
import '../../widgets/location_accuracy_note.dart';
import '../../app/widgets/settling_pill.dart';
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../guardian/risk_label.dart';
import '../guardian/score_presentation.dart';
import 'score_details_panel.dart';
import 'score_factors.dart';


/// What fixes a problem the guardian reports.
enum ScoreFix { location, permissions, restart }

/// The fix for the guardian's [blocked] reason; null when the user has nothing to tap (signing
/// in again happens on its own screen).
ScoreFix? scoreFix(String blocked) {
  final b = blocked.toLowerCase();
  if (b.contains('location is off')) return ScoreFix.location;
  if (b.contains('allow location') || b.contains('nearby devices') || b.contains('run unrestricted')) {
    return ScoreFix.permissions;
  }
  if (b.contains('could not start')) return ScoreFix.restart;
  return null;
}

/// Where the ring's fade lies: from under the round cap at the top, clockwise to under the cap
/// at the end of the arc ([value] of a turn), so it lightens evenly back to the start. The
/// notification draws its ring the same way.
({double rotation, double span}) ringGradient(double value, {required double stroke, required double diameter}) {
  final cap = (stroke / 2) / ((diameter - stroke) / 2);
  return (rotation: -math.pi / 2 - cap, span: math.min(2 * math.pi, 2 * math.pi * value.clamp(0, 1) + 2 * cap));
}

/// Home's safety card: the score and what it means where the user is, how fresh it is, and what
/// it rests on as one tile per factor. What stops it is shown with its fix. A tap opens it in
/// place: the tiles become written sections, with what the server found about the place.
class SafetyCard extends StatefulWidget {
  const SafetyCard({
    super.key,
    required this.score,
    required this.status,
    required this.now,
    required this.onRefresh,
    required this.onProtection,
    required this.loadDetails,
    required this.onFix,
    this.areaName,
    this.onUseGps,
    this.open,
    this.refreshing = false,
    this.loading = false,
  });

  final SafetyScoreSnapshot? score;
  final GuardianStatus? status;
  final DateTime now;
  final bool refreshing;

  /// True before the first score has been read: the card shows as a skeleton.
  final bool loading;
  final Future<void> Function() onRefresh;

  /// Resumes paused protection (pausing lives in Settings).
  final Future<void> Function(bool on) onProtection;

  /// The server's notes on the score (health, danger zones, advice).
  final Future<Map<String, dynamic>> Function() loadDetails;
  final ValueChanged<ScoreFix> onFix;

  /// "Malviya Nagar, Jaipur" (reverse-geocoded; the native score has no place name). Null hides the row.
  final String? areaName;

  /// One GPS fix on request (shown in the accuracy note only while the position is approximate).
  final Future<void> Function()? onUseGps;

  /// Whether it is open, for whoever needs to know it or closes it (the tour): the same one for as long as it is there.
  final ValueNotifier<bool>? open;

  @override
  State<SafetyCard> createState() => _SafetyCardState();
}

class _SafetyCardState extends State<SafetyCard> with SingleTickerProviderStateMixin {
  late final ValueNotifier<bool> _wanted = widget.open ?? ValueNotifier(false);
  late final AnimationController _open = AnimationController(vsync: this, value: _wanted.value ? 1 : 0)
    ..addStatusListener((s) {
      // All the way open the tiles leave the tree; all the way closed, the sections do.
      if ((s == AnimationStatus.dismissed || s == AnimationStatus.completed) && mounted) setState(() {});
    });

  // The tiles fold away in the first part; the sections unfold over the rest.
  late final Animation<double> _tilesOut = CurvedAnimation(
    parent: _open,
    curve: const Interval(0, 0.45, curve: Curves.easeInCubic),
    reverseCurve: const Interval(0.55, 1, curve: Curves.easeOutCubic),
  );
  late final Animation<double> _size = CurvedAnimation(
    parent: _open,
    curve: const Interval(0.15, 1, curve: Curves.easeOutCubic),
    reverseCurve: const Interval(0, 0.85, curve: Curves.easeInCubic),
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _open,
    curve: const Interval(0.4, 1, curve: Curves.easeOut),
    reverseCurve: const Interval(0, 0.5, curve: Curves.easeIn),
  );
  Future<Map<String, dynamic>>? _details;
  bool get _isOpen => _wanted.value;

  @override
  void initState() {
    super.initState();
    _wanted.addListener(_onWanted);
    if (_isOpen) _details = _loadDetails();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.of(context).disableAnimations;
    _open.duration = still ? Duration.zero : const Duration(milliseconds: 380);
  }

  @override
  void didUpdateWidget(SafetyCard old) {
    super.didUpdateWidget(old);
    // A new score has new reasons behind it.
    if (old.score?.updatedAtMs != widget.score?.updatedAtMs) {
      _details = _isOpen ? _loadDetails() : null;
    }
  }

  @override
  void dispose() {
    _wanted.removeListener(_onWanted);
    if (widget.open == null) _wanted.dispose();
    _open.dispose();
    super.dispose();
  }

  /// A failure shows in the panel; one that comes before the panel listens is not an uncaught
  /// error.
  Future<Map<String, dynamic>> _loadDetails() {
    final f = widget.loadDetails();
    f.ignore();
    return f;
  }

  void _toggle() {
    HapticFeedback.selectionClick();
    _wanted.value = !_isOpen;
  }

  void _onWanted() => setState(() {
    if (_isOpen) {
      _details ??= _loadDetails();
      _open.forward();
    } else {
      foldIntoView(context, duration: _open.duration!);
      _open.reverse();
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final skeleton = widget.loading && widget.score == null;
    final s = widget.score;
    final color = s == null ? scheme.outline : riskColor(s.score);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadii.lgAll,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.alphaBlend(color.withValues(alpha: 0.10), scheme.surfaceContainer), scheme.surfaceContainer],
        ),
        border: Border.all(color: color.withValues(alpha: 0.30)),
        boxShadow: [BoxShadow(color: color.withValues(alpha: 0.10), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: AppRadii.lgAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: s == null ? null : _toggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.sm),
            child: AnimatedSwitcher(
              duration: AppMotion.medium,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous, ?current],
              ),
              child: skeleton
                  ? KeyedSubtree(key: const ValueKey('skeleton'), child: LoadingSkeleton(child: _placeholder(context)))
                  : KeyedSubtree(key: const ValueKey('card'), child: _content(context, s, color)),
            ),
          ),
        ),
      ),
    );
  }

  /// The card's shape while the first score is read.
  Widget _placeholder(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Bone.circle(size: _Ring.size),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Bone.text(words: 2, style: text.headlineSmall),
                  const SizedBox(height: AppSpacing.xs),
                  Bone.text(words: 3, style: text.bodyMedium),
                  const SizedBox(height: AppSpacing.xs),
                  Bone.text(words: 4, style: text.bodySmall),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        const Row(
          children: [
            Expanded(child: Bone(height: 64, borderRadius: AppRadii.mdAll)),
            SizedBox(width: AppSpacing.sm),
            Expanded(child: Bone(height: 64, borderRadius: AppRadii.mdAll)),
            SizedBox(width: AppSpacing.sm),
            Expanded(child: Bone(height: 64, borderRadius: AppRadii.mdAll)),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        const Row(children: [Bone.button(words: 1), Spacer(), Bone.button(words: 2)]),
        const SizedBox(height: AppSpacing.xs),
      ],
    );
  }

  Widget _content(BuildContext context, SafetyScoreSnapshot? s, Color color) {
    final g = widget.status;
    final paused = g != null && !g.enabled;
    final blocked = paused ? null : g?.blockedReason;
    final opened = s != null && !_open.isDismissed;
    final showTiles = s != null && !_open.isCompleted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Header(
          score: s,
          color: color,
          now: widget.now,
          areaName: widget.areaName,
          locationOff: blocked != null && scoreFix(blocked) == ScoreFix.location,
          // Never "no score": what is happening instead, and what (if anything) to do.
          waiting: paused
              ? ('Not checking right now', 'Resume protection for a live safety score')
              : blocked != null
              ? ('Needs your location', 'Allow location so Saarthi can score where you are')
              : ('Checking your safety', 'Working out where you are, usually a few seconds'),
        ),
        if (s != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.lg),
            child: _ScaleBar(score: s.score, color: color),
          ),
        if (s != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: LocationAccuracyNote(accuracyM: s.accuracyM, onUseGps: widget.onUseGps),
          ),
        if (showTiles)
          // Folds away as the sections open in its place.
          SizeTransition(
            key: const ValueKey('tiles'),
            sizeFactor: ReverseAnimation(_tilesOut),
            alignment: Alignment.topCenter,
            child: FadeTransition(
              opacity: ReverseAnimation(_tilesOut),
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.lg),
                child: FactorTiles(factors: scoreFactors(s.reasons)),
              ),
            ),
          ),
        if (opened)
          SizeTransition(
            key: const ValueKey('sections'),
            sizeFactor: _size,
            alignment: Alignment.topCenter,
            // A tap anywhere on it closes the card (its Try again button keeps its own tap).
            child: FadeTransition(
              opacity: _fade,
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ScoreDetailsPanel(
                      reasons: s.reasons,
                      details: _details,
                      onRetry: () => setState(() {
                        _details = _loadDetails();
                      }),
                      footnote: s.source == ScoreSource.offline
                          ? 'Scored on this phone from the offline map, without internet.'
                          : 'Scored online for where you are.',
                    ),
                    HelpfulBar(
                      place: SmartPlace.score,
                      subject: '${s.updatedAtMs}',
                      label: 'Does this fit where you are?',
                      shown: () => {
                        'score': s.score,
                        'reasons': s.reasons,
                        'by': s.source.name,
                        'within_m': s.accuracyM,
                        'area': widget.areaName,
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (paused) ...[
          const SizedBox(height: AppSpacing.md),
          _Problem(
            text: 'Protection is paused',
            icon: Iconsax.pause_circle,
            action: 'Resume',
            onAction: () {
              HapticFeedback.selectionClick();
              widget.onProtection(true);
            },
          ),
        ] else if (blocked != null) ...[
          const SizedBox(height: AppSpacing.md),
          _Problem.forBlocked(blocked, onFix: widget.onFix, score: s, now: widget.now),
        ],
        const SizedBox(height: AppSpacing.xs),
        // A tap beside the buttons opens or closes the card like anywhere else on it; Refresh
        // keeps its tap even while it runs (disabled), so it never toggles the card.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: s == null ? null : _toggle,
          child: Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: s == null
                    ? FilledButton.tonalIcon(
                        onPressed: widget.refreshing ? null : widget.onRefresh,
                        icon: _refreshIcon(),
                        label: const Text('Refresh'),
                      )
                    : TextButton.icon(
                        onPressed: widget.refreshing ? null : widget.onRefresh,
                        icon: _refreshIcon(),
                        label: const Text('Refresh'),
                      ),
              ),
              const Spacer(),
              if (s != null)
                TextButton(
                  onPressed: _toggle,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_isOpen ? 'Show less' : 'Why this score'),
                      const SizedBox(width: 2),
                      AnimatedRotation(
                        turns: _isOpen ? 0.5 : 0,
                        duration: _open.duration!,
                        curve: Curves.easeOutCubic,
                        child: const Icon(Iconsax.arrow_down_1, size: 16),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _refreshIcon() => widget.refreshing
      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
      : const Icon(Iconsax.refresh, size: 18);
}

/// The ring, then the verdict across the rest of the row: risk, where, and when and how it was
/// scored.
class _Header extends StatelessWidget {
  const _Header({
    required this.score,
    required this.color,
    required this.now,
    this.areaName,
    this.locationOff = false,
    this.waiting = ('Checking your safety', 'Working out where you are'),
  });

  /// Location is off: the score is for the last known place, and says so.
  final bool locationOff;

  /// Shown until the first score: a headline and a line.
  final (String, String) waiting;

  final SafetyScoreSnapshot? score;
  final Color color;
  final DateTime now;
  final String? areaName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = score;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final offline = s?.source == ScoreSource.offline;
    return Row(
      children: [
        _Ring(score: s?.score, color: color),
        const SizedBox(width: AppSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s == null ? waiting.$1 : riskLabel(s.score),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: s == null ? null : color,
                  height: 1.1,
                  letterSpacing: -0.3,
                ),
              ),
              if ((areaName ?? s?.areaName) case final area? when area.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xxs + 2),
                  child: Row(
                    children: [
                      Icon(Iconsax.location, size: 14, color: scheme.onSurfaceVariant),
                      const SizedBox(width: AppSpacing.xxs + 2),
                      Expanded(
                        child: Text(
                          area,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: AppSpacing.xs),
              if (s == null)
                Text(waiting.$2, maxLines: 2, style: muted)
              else
                Row(
                  children: [
                    Icon(Iconsax.clock, size: 14, color: scheme.onSurfaceVariant),
                    const SizedBox(width: AppSpacing.xxs + 2),
                    Expanded(
                      child: Text(
                        locationOff ? 'Last known place · ${agoLabel(s, now)}' : scoreAgeLabel(s, now),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    // Says where the score came from, then rests as its icon so the line above keeps its words.
                    SettlingPill(
                      icon: offline ? Iconsax.mobile : Iconsax.global,
                      label: offline ? 'Offline' : 'Online',
                      color: scheme.onSurfaceVariant,
                      placement: PillPlacement.inline,
                      semanticLabel: offline
                          ? 'Worked out on this phone, without the server'
                          : 'From Saarthi\'s server',
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What stops live scores, with the one tap that fixes it.
class _Problem extends StatelessWidget {
  const _Problem({required this.text, required this.icon, this.action, this.onAction});

  /// The guardian's [blocked] reason with its fix.
  factory _Problem.forBlocked(
    String blocked, {
    required ValueChanged<ScoreFix> onFix,
    SafetyScoreSnapshot? score,
    DateTime? now,
  }) {
    final f = scoreFix(blocked);
    // Compact next to its "Turn on" (which shows the system's dialog, not Settings): "Location off · last known
    // 25 min ago" while an older score stays on the card.
    final title = f != ScoreFix.location
        ? blocked
        : score != null && now != null
        ? 'Location off · last known ${agoLabel(score, now)}'
        : 'Location is off';
    final (icon, action) = switch (f) {
      ScoreFix.location => (Iconsax.location_slash, 'Turn on'),
      ScoreFix.permissions => (Iconsax.lock_1, 'Allow'),
      ScoreFix.restart => (Iconsax.refresh, 'Restart'),
      null => (Iconsax.info_circle, null),
    };
    return _Problem(text: title, icon: icon, action: action, onAction: f == null ? null : () => onFix(f));
  }

  final String text;
  final IconData icon;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
      decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: AppRadii.mdAll),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.warning),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          if (action != null && onAction != null)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: AppColors.warning),
              onPressed: onAction,
              child: Text(action!, style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
        ],
      ),
    );
  }
}

/// Where the score sits between risky and safe: a bar from red to green with a marker that slides
/// to it, so the number reads at a glance.
class _ScaleBar extends StatelessWidget {
  const _ScaleBar({required this.score, required this.color});

  final int score;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final still = MediaQuery.of(context).disableAnimations;
    final label = theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600);
    return Semantics(
      excludeSemantics: true,
      label: 'Between risky and safe: $score out of 100',
      child: Column(
        children: [
          SizedBox(
            height: 18,
            child: LayoutBuilder(
              builder: (context, box) => TweenAnimationBuilder<double>(
                tween: Tween(end: score.clamp(0, 100) / 100),
                duration: still ? Duration.zero : const Duration(milliseconds: 900),
                curve: Curves.easeOutCubic,
                builder: (context, v, _) => Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      height: 6,
                      decoration: BoxDecoration(
                        borderRadius: AppRadii.pillAll,
                        gradient: LinearGradient(
                          colors: [
                            AppColors.error.withValues(alpha: 0.55),
                            AppColors.warning.withValues(alpha: 0.55),
                            AppColors.success.withValues(alpha: 0.55),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: (box.maxWidth - 18) * v,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: color, width: 4),
                          boxShadow: [BoxShadow(color: color.withValues(alpha: 0.4), blurRadius: 8)],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Row(children: [Text('Risky', style: label), const Spacer(), Text('Safe', style: label)]),
        ],
      ),
    );
  }
}

/// The score in a ring that fills to it; counts up when it first shows or changes.
class _Ring extends StatelessWidget {
  const _Ring({required this.score, required this.color});

  static const double size = 88;

  final int? score;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final still = MediaQuery.of(context).disableAnimations;
    return Semantics(
      label: score == null ? 'No safety score yet' : 'Safety score $score out of 100',
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: (score ?? 0).toDouble()),
        duration: still ? Duration.zero : const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => CustomPaint(
          painter: _RingPainter(value: value / 100, color: color),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Text(
                score == null ? '--' : '${value.round()}',
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: color, height: 1),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.color});

  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 8.5;
    final rect = Offset.zero & size;
    final arc = rect.deflate(stroke / 2);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = color.withValues(alpha: 0.15);
    canvas.drawArc(arc, 0, math.pi * 2, false, track);
    if (value <= 0) return;
    final g = ringGradient(value, stroke: stroke, diameter: size.shortestSide);
    final fill = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        endAngle: g.span,
        colors: [color.withValues(alpha: 0.35), color],
        transform: GradientRotation(g.rotation),
      ).createShader(rect);
    canvas.drawArc(arc, -math.pi / 2, math.pi * 2 * value.clamp(0, 1), false, fill);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color;
}
