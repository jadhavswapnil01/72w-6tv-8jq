// lib/screens/auth/welcome_screen.dart
//
// The signed-out welcome (spec §5.19): a short introduction, one idea per page with a drawn
// illustration (what Saarthi is, the live safety score, SOS without internet, travelling as a group),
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
import 'package:tourist_safety/utils/app_config.dart';
import 'package:tourist_safety/utils/constants.dart';
import 'package:url_launcher/url_launcher.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _Page {
  const _Page({required this.title, required this.body, required this.art});
  final String title;
  final String body;
  final Widget Function(double t) art; // t: 0 when centred, ±1 one page away
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _pager = PageController();
  int _index = 0;

  static final _pages = <_Page>[
    _Page(
      title: 'Your travel safety companion',
      body: 'Saarthi watches out for you while you explore India: where you are, who is with you, and how to get help.',
      art: (t) => _MarkArt(t: t),
    ),
    _Page(
      title: 'Know how safe it is, wherever you are',
      body: 'A live safety score for the place around you, and a warning before you walk into a risky zone.',
      art: (t) => _ScoreArt(t: t),
    ),
    _Page(
      title: 'Help, even without internet',
      body: 'Hold SOS and your contacts are alerted. With no signal, phones nearby pass it on over Bluetooth.',
      art: (t) => _SosArt(t: t),
    ),
    _Page(
      title: 'Travel together',
      body: 'Make a group for your trip. See each other on the map and chat, even where there is no network.',
      art: (t) => _GroupArt(t: t),
    ),
  ];

  int get _count => _pages.length + 1; // + the way in
  bool get _last => _index == _count - 1;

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
                      Text(
                        AppConstants.appName,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const Spacer(),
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
        final art = math.min(260.0, box.maxHeight * 0.52);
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
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        page.body,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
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
                  'Travel safe. Stay connected.',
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

// ---------------------------------------------------------------- illustrations

/// A soft round stage the illustrations stand on.
class _Stage extends StatelessWidget {
  const _Stage({required this.child, this.tint});

  final Widget child;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final c = tint ?? Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [c.withValues(alpha: 0.20), c.withValues(alpha: 0.0)], stops: const [0.2, 1]),
      ),
      child: child,
    );
  }
}

class _MarkArt extends StatelessWidget {
  const _MarkArt({required this.t});
  final double t;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _Stage(
      child: LayoutBuilder(
        builder: (context, box) {
          final s = box.maxWidth;
          return Stack(
            alignment: Alignment.center,
            children: [
              for (final (f, a) in [(0.92, 0.10), (0.72, 0.18), (0.52, 0.28)])
                Container(
                  width: s * f,
                  height: s * f,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.primary.withValues(alpha: a), width: 1.5),
                  ),
                ),
              Transform.translate(
                offset: Offset(-t * 20, 0),
                child: SaarthiMark(size: s * 0.34, color: scheme.primary, checkColor: scheme.onPrimary),
              ),
              // Three small things it looks after, on the rings.
              for (final (angle, icon) in [(-0.9, Iconsax.location), (0.35, Iconsax.people), (2.3, Iconsax.call)])
                Transform.translate(
                  offset: Offset(math.cos(angle) * s * 0.36 - t * 34, math.sin(angle) * s * 0.36),
                  child: _Bubble(icon: icon, size: s * 0.16),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.icon, required this.size, this.color});
  final IconData icon;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.surface,
        shape: BoxShape.circle,
        border: Border.all(color: c.withValues(alpha: 0.35)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: Icon(icon, size: size * 0.46, color: c),
    );
  }
}

class _ScoreArt extends StatelessWidget {
  const _ScoreArt({required this.t});
  final double t;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const good = Color(0xFF10B981);
    return _Stage(
      tint: good,
      child: LayoutBuilder(
        builder: (context, box) {
          final s = box.maxWidth;
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: s * 0.62,
                height: s * 0.62,
                decoration: BoxDecoration(
                  color: scheme.surface,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 24, offset: const Offset(0, 8))],
                ),
              ),
              SizedBox.square(
                dimension: s * 0.62,
                child: CustomPaint(painter: _RingPainter(value: 0.82, color: good, track: scheme.outlineVariant)),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('82', style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800, fontSize: s * 0.15)),
                  Text('Safe area', style: theme.textTheme.labelLarge?.copyWith(color: good, fontWeight: FontWeight.w700)),
                ],
              ),
              Transform.translate(
                offset: Offset(s * 0.33 - t * 40, -s * 0.28),
                child: _Bubble(icon: Iconsax.location, size: s * 0.17),
              ),
              Transform.translate(
                offset: Offset(-s * 0.32 - t * 26, s * 0.30),
                child: _Chip(icon: Iconsax.warning_2, label: 'Zone ahead', color: const Color(0xFFF59E0B)),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: AppRadii.pillAll,
        border: Border.all(color: color.withValues(alpha: 0.4)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.color, required this.track});
  final double value;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(10, 10, size.width - 20, size.height - 20);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, base..color = track.withValues(alpha: 0.5));
    canvas.drawArc(r, -math.pi / 2, math.pi * 2 * value, false, base..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color || old.track != track;
}

class _SosArt extends StatelessWidget {
  const _SosArt({required this.t});
  final double t;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sos = scheme.error;
    return _Stage(
      tint: sos,
      child: LayoutBuilder(
        builder: (context, box) {
          final s = box.maxWidth;
          return Stack(
            alignment: Alignment.center,
            children: [
              SizedBox.square(dimension: s, child: CustomPaint(painter: _WavesPainter(color: sos))),
              Container(
                width: s * 0.30,
                height: s * 0.30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: sos,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: sos.withValues(alpha: 0.4), blurRadius: 24, offset: const Offset(0, 8))],
                ),
                child: Text(
                  'SOS',
                  style: theme.textTheme.titleLarge?.copyWith(color: scheme.onError, fontWeight: FontWeight.w900, letterSpacing: 1),
                ),
              ),
              // Phones nearby that pass it on.
              for (final (angle, icon) in [(-2.4, Iconsax.mobile), (-0.6, Iconsax.mobile), (1.6, Iconsax.profile_2user)])
                Transform.translate(
                  offset: Offset(math.cos(angle) * s * 0.40 - t * 36, math.sin(angle) * s * 0.40),
                  child: _Bubble(icon: icon, size: s * 0.16, color: scheme.primary),
                ),
              Transform.translate(
                offset: Offset(s * 0.22 - t * 20, s * 0.40),
                child: _Chip(icon: Iconsax.bluetooth, label: 'No signal needed', color: scheme.primary),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _WavesPainter extends CustomPainter {
  _WavesPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    for (var i = 1; i <= 3; i++) {
      canvas.drawCircle(
        c,
        size.width * (0.15 + i * 0.09),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: 0.32 - i * 0.08),
      );
    }
  }

  @override
  bool shouldRepaint(_WavesPainter old) => old.color != color;
}

class _GroupArt extends StatelessWidget {
  const _GroupArt({required this.t});
  final double t;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _Stage(
      child: LayoutBuilder(
        builder: (context, box) {
          final s = box.maxWidth;
          final people = [
            (Offset(-s * 0.22, -s * 0.10), 'A', scheme.primary),
            (Offset(s * 0.20, -s * 0.20), 'R', const Color(0xFF8B5CF6)),
            (Offset(s * 0.06, s * 0.18), 'S', const Color(0xFFF59E0B)),
          ];
          return Stack(
            alignment: Alignment.center,
            children: [
              // A little map.
              ClipRRect(
                borderRadius: BorderRadius.circular(s * 0.12),
                child: Container(
                  width: s * 0.78,
                  height: s * 0.62,
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(s * 0.12),
                  ),
                  child: CustomPaint(
                    painter: _MapPainter(
                      line: scheme.outlineVariant,
                      route: scheme.primary,
                      points: [for (final p in people) p.$1 + Offset(s * 0.39, s * 0.31)],
                    ),
                  ),
                ),
              ),
              for (final (o, letter, c) in people)
                Transform.translate(
                  offset: o + Offset(-t * 30, 0),
                  child: Container(
                    width: s * 0.15,
                    height: s * 0.15,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.surface, width: 3),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 10, offset: const Offset(0, 4))],
                    ),
                    child: Text(letter, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
                  ),
                ),
              Transform.translate(
                offset: Offset(s * 0.30 - t * 44, s * 0.32),
                child: _Bubble(icon: Iconsax.message, size: s * 0.17),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({required this.line, required this.route, required this.points});
  final Color line;
  final Color route;
  final List<Offset> points;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = line.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (var x = size.width / 6; x < size.width; x += size.width / 6) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = size.height / 5; y < size.height; y += size.height / 5) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (points.length < 2) return;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    final dash = Paint()
      ..color = route.withValues(alpha: 0.7)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 12) {
        canvas.drawPath(metric.extractPath(d, math.min(d + 6, metric.length)), dash);
      }
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) => old.points != points || old.line != line || old.route != route;
}
