// lib/screens/auth/welcome_screen.dart
//
// The signed-out welcome (spec §5.19, 3.0): a short introduction, one idea per page with a drawn
// illustration (what Saarthi is, exploring, the trip planned from tickets, asking and getting it done,
// safety without signal, travelling as a group),
// then the way in: "Create account" or "Sign in". Built from the theme's colour roles and tokens like
// the signed-in app; no motion under reduced motion.

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/app/widgets/saarthi_mark.dart';
import 'package:tourist_safety/features/onboarding/story_scenes.dart';
import 'package:tourist_safety/utils/app_config.dart';
import 'package:tourist_safety/utils/constants.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:tourist_safety/app/auth_state.dart';
import 'package:tourist_safety/features/update/update_sheet.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _Page {
  const _Page({required this.title, required this.points, required this.art, required this.color});
  final String title;

  /// Three short lines, each with its own icon: read at a glance, not a paragraph.
  final List<(IconData, String)> points;
  final Widget Function(double t) art; // t: 0 when centred, ±1 one page away
  final Color? color; // null: the theme's primary
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _pager = PageController();
  int _index = 0;

  static final _pages = <_Page>[
    _Page(
      title: 'Meet Saarthi, your local friend',
      color: null,
      points: const [
        (Iconsax.discover, 'Finds what is good to do right now'),
        (Iconsax.routing_2, 'Plans your trip from your tickets'),
        (Iconsax.shield_tick, 'Looks out for you, even offline'),
      ],
      art: (t) => const AppScene(),
    ),
    _Page(
      title: 'Explore like a local',
      color: const Color(0xFFF97316),
      points: const [
        (Iconsax.sun_1, 'Places that suit this hour'),
        (Iconsax.book_1, 'A city guide that works offline'),
        (Iconsax.sound, 'Stories read aloud at the sights'),
      ],
      art: (t) => const ExploreScene(),
    ),
    _Page(
      title: 'Your trip, planned for you',
      color: const Color(0xFF3B82F6),
      points: const [
        (Iconsax.ticket, 'Share tickets, reels or map links'),
        (Iconsax.calendar_tick, 'A day by day plan with times'),
        (Iconsax.notification_bing, 'Asks before it changes anything'),
      ],
      art: (t) => const TripScene(),
    ),
    _Page(
      title: 'Ask anything, get it done',
      color: const Color(0xFF8B5CF6),
      points: const [
        (Iconsax.car, 'Is this fare or price fair?'),
        (Iconsax.routing, 'The safest way, drawn on the map'),
        (Iconsax.cpu, 'Answers on your phone, no internet'),
      ],
      art: (t) => const FareScene(),
    ),
    _Page(
      title: 'Safe, even with no signal',
      color: const Color(0xFF10B981),
      points: const [
        (Iconsax.location, 'A live score and risky areas ahead'),
        (Iconsax.finger_scan, 'Hold SOS: nearby phones pass it on'),
        (Iconsax.timer_1, 'Walk me home: alerts if you are late'),
      ],
      art: (t) => const ScoreScene(),
    ),
    _Page(
      title: 'Travel together',
      color: const Color(0xFF0EA5E9),
      points: const [
        (Iconsax.people, 'One group for your trip'),
        (Iconsax.map_1, 'Everyone on one map'),
        (Iconsax.message_text, 'Chat even where there is no network'),
      ],
      art: (t) => const GroupScene(),
    ),
  ];

  int get _count => _pages.length + 1; // + the way in
  bool get _last => _index == _count - 1;

  @override
  void initState() {
    super.initState();
    // Signed out, the app shell (which normally asks) is not running: ask here, so a phone that is not signed
    // in still gets new versions.
    Future<void>.delayed(const Duration(seconds: 3), _offerUpdate);
    // Signed out by the app itself: say why once, and skip the tour (they have seen it).
    final note = AuthState.instance.signOutNote;
    if (note == null) return;
    AuthState.instance.signOutNote = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pager.jumpToPage(_count - 1);
      final gone = note == SignOutNote.accountGone;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          content: Row(
            children: [
              Icon(gone ? Iconsax.user_remove : Iconsax.lock_1, color: Theme.of(context).colorScheme.onInverseSurface),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(gone ? 'Saarthi has a fresh start. Create your account again.' : 'Signed out. Sign in again to continue.'),
              ),
            ],
          ),
        ),
      );
    });
  }

  Future<void> _offerUpdate() async {
    if (!mounted) return;
    final offer = await dueUpdate();
    if (offer == null || !mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    await showUpdateFlow(context, offer);
  }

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
      _pager.animateToPage(i, duration: AppMotion.long, curve: AppMotion.standard);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.6],
            colors: [scheme.primary.withValues(alpha: dark ? 0.16 : 0.10), scheme.surface],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Top row: the name, and Skip until the last page.
              SizedBox(
                height: 56,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: Row(
                    children: [
                      SaarthiMark(size: 26, color: scheme.primary, checkColor: scheme.onPrimary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          AppConstants.appName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      AnimatedOpacity(
                        duration: AppMotion.medium,
                        opacity: _last ? 0 : 1,
                        child: IgnorePointer(
                          ignoring: _last,
                          child: TextButton(
                            style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                            onPressed: () => _go(_count - 1),
                            child: const Text('Skip'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: PageView.builder(
                  controller: _pager,
                  itemCount: _count,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (context, i) => AnimatedBuilder(
                    animation: _pager,
                    builder: (context, _) {
                      final page = _pager.hasClients && _pager.position.haveDimensions
                          ? (_pager.page ?? _index.toDouble())
                          : _index.toDouble();
                      final t = reduce ? 0.0 : (i - page).clamp(-1.0, 1.0);
                      return i < _pages.length ? _IntroPage(page: _pages[i], t: t) : _WayIn(t: t);
                    },
                  ),
                ),
              ),
              // Bottom: where you are, and the next step.
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.xl, AppSpacing.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      label: 'Page ${_index + 1} of $_count',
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
                                color: i == _index ? scheme.primary : scheme.outlineVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    AnimatedSwitcher(
                      duration: reduce ? Duration.zero : AppMotion.medium,
                      child: _last
                          ? Column(
                              key: const ValueKey('in'),
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                FilledButton(
                                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                                  onPressed: () => context.push(Routes.register),
                                  child: const Text('Create account'),
                                ),
                                const SizedBox(height: AppSpacing.md),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                                  onPressed: () => context.push(Routes.login),
                                  child: const Text('I already have an account'),
                                ),
                              ],
                            )
                          : FilledButton.icon(
                              key: const ValueKey('next'),
                              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                              onPressed: () => _go(_index + 1),
                              iconAlignment: IconAlignment.end,
                              icon: const Icon(Iconsax.arrow_right_3, size: 18),
                              label: const Text('Next'),
                            ),
                    ),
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

/// One idea: the illustration, a title and a sentence. The art drifts a little slower than the words.
/// One line of a page: a tinted icon and a few words.
class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs + 1),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(11)),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.25),
            ),
          ),
        ],
      ),
    );
  }
}

class _IntroPage extends StatelessWidget {
  const _IntroPage({required this.page, required this.t});

  final _Page page;
  final double t;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fade = (1 - t.abs()).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, box) {
        // Large text or a short screen: the picture gives up room first, so the words fit.
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final share = (0.52 - (scale - 1) * 0.35 - (box.maxHeight < 460 ? 0.08 : 0)).clamp(0.3, 0.52);
        final art = math.min(260.0, math.max(120.0, box.maxHeight * share));
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Transform.translate(
                  offset: Offset(t * 60, 0),
                  child: Opacity(
                    opacity: fade,
                    child: ExcludeSemantics(child: SizedBox.square(dimension: art, child: page.art(t))),
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                Opacity(
                  opacity: fade,
                  child: Column(
                    children: [
                      Text(
                        page.title,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.2),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      for (final (i, (icon, text)) in page.points.indexed)
                        // Each line trails the one above a little as the page slides: they arrive in order.
                        Transform.translate(
                          offset: Offset(t * (40 + 24 * i), 0),
                          child: _Point(icon: icon, text: text, color: page.color ?? scheme.primary),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The last page: the promise and the way in (the buttons sit in the bottom bar).
class _WayIn extends StatelessWidget {
  const _WayIn({required this.t});

  final double t;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fade = (1 - t.abs()).clamp(0.0, 1.0);
    Widget point(IconData icon, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: AppRadii.mdAll),
            child: Icon(icon, size: 20, color: scheme.onPrimaryContainer),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(child: Text(text, style: theme.textTheme.bodyLarge?.copyWith(height: 1.35))),
        ],
      ),
    );
    return Opacity(
      opacity: fade,
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: SaarthiMark(size: 72, color: scheme.primary, checkColor: scheme.onPrimary)),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  'Explore more. Worry less.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: AppSpacing.xl),
                point(Iconsax.sms, 'Sign in with your email. No password to remember.'),
                point(Iconsax.shield_tick, 'You choose who sees your location. Nobody else does.'),
                point(Iconsax.setting_2, 'See, change or delete your data any time in Settings.'),
                if (AppConfig.privacyPolicyUrl.isNotEmpty)
                  Center(
                    child: TextButton(
                      style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                      onPressed: () => launchUrl(
                        Uri.parse(AppConfig.privacyPolicyUrl),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: const Text('Privacy policy'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
