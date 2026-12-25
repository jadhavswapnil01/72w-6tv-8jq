// lib/features/onboarding/permission_story.dart
//
// First-run permissions, one idea at a time. Each step shows what a permission is for (an animated scene,
// a title, a sentence), what it covers on this phone, and one button that asks for the next missing part
// right there. Granted steps show as done; "Not now" moves on. The last step is the full checklist.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/core/ui/flush_icon.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/permissions/contextual_prompts.dart';
import '../../core/permissions/permission_orchestrator.dart';
import 'protection_items.dart';
import 'story_scenes.dart';

/// A step: which needs it covers and how it is told.
class PermissionChapter {
  const PermissionChapter({required this.needs, required this.title, required this.body, required this.scene});

  final List<Need> needs;
  final String title;
  final String body;
  final Widget scene;
}

const permissionChapters = [
  PermissionChapter(
    needs: [Need.location, Need.locationServices, Need.backgroundLocation, Need.activity],
    title: 'Know how safe it is around you',
    body: 'Location lets Saarthi score the area you are in and warn you before a risky zone. '
        'In the background it uses cell towers and Wi-Fi, not GPS, so it costs little battery.',
    scene: ScoreScene(),
  ),
  PermissionChapter(
    needs: [Need.nearby],
    title: 'SOS that works without signal',
    body: 'Nearby devices lets your SOS hop from one Saarthi phone to the next over Bluetooth, '
        'so help is alerted even where there is no network.',
    scene: SosScene(),
  ),
  PermissionChapter(
    needs: [Need.notifications],
    title: 'Never miss a call for help',
    body: 'Notifications tell you when someone in your group sends an SOS, and show your safety score at a glance.',
    scene: AlertScene(),
  ),
  PermissionChapter(
    needs: [Need.batteryOptimization, Need.autostart],
    title: 'Keep protection running',
    body: 'Some phones stop apps in the background to save power. Let Saarthi keep running so protection does not stop when the screen is off.',
    scene: BatteryScene(),
  ),
];

class PermissionStory extends StatefulWidget {
  const PermissionStory({
    super.key,
    required this.report,
    required this.busy,
    required this.onFix,
    required this.summary,
    required this.onFinish,
  });

  final PermissionReport report;
  final bool busy;

  /// Asks for one need (the screen runs it and refreshes [report]).
  final Future<void> Function(Need need) onFix;

  /// The full checklist, shown as the last step.
  final Widget summary;
  final VoidCallback onFinish;

  @override
  State<PermissionStory> createState() => _PermissionStoryState();
}

class _PermissionStoryState extends State<PermissionStory> {
  final _pager = PageController();
  int _index = 0;

  /// Steps with something on this phone (old Android has no Nearby or Notifications permission).
  late final List<PermissionChapter> _chapters = [
    for (final c in permissionChapters)
      if (c.needs.any(widget.report.states.containsKey)) c,
  ];

  int get _count => _chapters.length + 1;
  bool get _onSummary => _index == _chapters.length;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _go(int i) {
    HapticFeedback.selectionClick();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pager.jumpToPage(i);
    } else {
      unawaited(_pager.animateToPage(i, duration: AppMotion.long, curve: AppMotion.standard));
    }
  }

  List<Need> _present(PermissionChapter c) => [for (final n in c.needs) if (widget.report.states.containsKey(n)) n];

  bool _done(Need n) {
    final s = widget.report.states[n];
    return s == NeedState.granted || s == NeedState.checked;
  }

  bool get _locationGranted => widget.report.states[Need.location] == NeedState.granted;

  /// The first part of [c] still to do that can be done now.
  Need? _next(PermissionChapter c) {
    for (final n in _present(c)) {
      if (_done(n)) continue;
      final a = actionFor(n, widget.report.states[n]!, locationGranted: _locationGranted);
      if (a != NeedAction.none && a != NeedAction.waitForLocation) return n;
    }
    return null;
  }

  String _label(Need n) {
    final state = widget.report.states[n]!;
    final a = actionFor(n, state, locationGranted: _locationGranted);
    if (a == NeedAction.openSettings) return 'Open settings';
    return switch (n) {
      Need.location => 'Allow location',
      Need.locationServices => 'Turn on location',
      Need.backgroundLocation => 'Allow all the time',
      Need.activity => 'Allow activity',
      Need.nearby => 'Allow nearby devices',
      Need.notifications => 'Allow notifications',
      Need.batteryOptimization => 'Allow background use',
      Need.autostart => 'Open autostart',
    };
  }

  Future<void> _fix(Need n) async {
    final state = widget.report.states[n]!;
    if (actionFor(n, state, locationGranted: _locationGranted) == NeedAction.openSettings &&
        state == NeedState.blocked &&
        n != Need.autostart) {
      if (!await confirmOpenSettings(context, n)) return;
    }
    await widget.onFix(n);
    if (!mounted) return;
    // All of this step done: on to the next by itself, after a moment to see the ticks.
    final c = _chapters[_index];
    if (_next(c) == null && _present(c).every(_done)) {
      HapticFeedback.lightImpact();
      await Future<void>.delayed(const Duration(milliseconds: 650));
      if (mounted && _index < _count - 1) _go(_index + 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final chapter = _onSummary ? null : _chapters[_index];
    final next = chapter == null ? null : _next(chapter);
    final allDone = chapter != null && _present(chapter).every(_done);
    return PopScope(
      // Back is one step back; only from the first step it closes the page.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(_index - 1);
      },
      child: Column(
      children: [
        Expanded(
          child: PageView.builder(
            controller: _pager,
            itemCount: _count,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) => i < _chapters.length
                ? _ChapterPage(
                    chapter: _chapters[i],
                    needs: _present(_chapters[i]),
                    report: widget.report,
                  )
                : widget.summary,
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.xl, AppSpacing.lg + bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                label: 'Step ${_index + 1} of $_count',
                excludeSemantics: true,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _count; i++)
                      AnimatedContainer(
                        duration: AppMotion.medium,
                        curve: AppMotion.standard,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _index ? 22 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          borderRadius: AppRadii.pillAll,
                          color: i < _chapters.length && _present(_chapters[i]).every(_done)
                              ? const Color(0xFF10B981)
                              : (i == _index ? scheme.primary : scheme.outlineVariant),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              if (next == Need.batteryOptimization && widget.report.states.containsKey(Need.autostart))
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text(
                    'On the page that opens, choose "No restrictions"',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: scheme.onSurface),
                  ),
                ),
              AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
                child: _onSummary
                    ? FilledButton(
                        key: const ValueKey('finish'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: widget.onFinish,
                        child: Text(widget.report.missing.isEmpty ? 'Start exploring' : 'Continue'),
                      )
                    : allDone || next == null
                        ? FilledButton.icon(
                            key: ValueKey('next$_index'),
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                            onPressed: () => _go(_index + 1),
                            iconAlignment: IconAlignment.end,
                            icon: const Icon(Iconsax.arrow_right_3, size: 18),
                            label: Text(allDone ? 'All set, next' : 'Next'),
                          )
                        : FilledButton(
                            key: ValueKey('fix$_index${next.name}'),
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                            onPressed: widget.busy ? null : () => _fix(next),
                            child: widget.busy
                                ? SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2.5, color: scheme.onPrimary),
                                  )
                                : Text(_label(next)),
                          ),
              ),
              SizedBox(
                height: 48,
                child: _onSummary || allDone
                    ? null
                    : TextButton(
                        style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                        onPressed: () => _go(_index + 1),
                        child: const Text('Not now'),
                      ),
              ),
            ],
          ),
        ),
      ],
      ),
    );
  }
}

class _ChapterPage extends StatelessWidget {
  const _ChapterPage({required this.chapter, required this.needs, required this.report});

  final PermissionChapter chapter;
  final List<Need> needs;
  final PermissionReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox.square(dimension: (box.maxHeight * 0.44).clamp(160.0, 250.0), child: chapter.scene),
              const SizedBox(height: AppSpacing.lg),
              Text(
                chapter.title,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.2),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                chapter.body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
              ),
              const SizedBox(height: AppSpacing.lg),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [for (final n in needs) _NeedPill(need: n, state: report.states[n]!)],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One part of a step and whether it is done.
class _NeedPill extends StatelessWidget {
  const _NeedPill({required this.need, required this.state});

  final Need need;
  final NeedState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final done = state == NeedState.granted || state == NeedState.checked;
    const green = Color(0xFF10B981);
    return AnimatedContainer(
      duration: AppMotion.medium,
      padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
      decoration: BoxDecoration(
        color: done ? green.withValues(alpha: 0.12) : scheme.surfaceContainerHighest,
        borderRadius: AppRadii.pillAll,
        border: Border.all(color: done ? green.withValues(alpha: 0.5) : scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: AppMotion.medium,
            transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
            child: FlushIcon(
              done ? Iconsax.tick_circle5 : Iconsax.record,
              key: ValueKey(done),
              size: 16,
              color: done ? green : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            needCopy(need).title,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: done ? green : scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
