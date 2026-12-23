import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import 'smart_actions.dart';

/// What a shared location says: a map link that opens on any phone.
String locationShareText(double lat, double lon) =>
    'My location, shared from Saarthi: https://maps.google.com/?q=${lat.toStringAsFixed(5)},${lon.toStringAsFixed(5)}';

/// Home's quick actions: what needs the user now (see [homeActions]), then everyday tools.
/// Something waiting is tinted and counted; someone in danger is red.
class QuickActions extends StatefulWidget {
  const QuickActions({super.key, required this.actions, required this.onAction, this.hint});

  /// A note shown under the tile of the first action that needs attention (null: none).
  final String? hint;

  final List<HomeAction> actions;

  /// Does the action; the tile shows it is working until the future completes.
  final Future<void> Function(HomeAction action) onAction;

  @override
  State<QuickActions> createState() => _QuickActionsState();
}

class _QuickActionsState extends State<QuickActions> {
  HomeActionKind? _busy;

  Future<void> _run(HomeAction a) async {
    if (_busy != null) return;
    a.urgent ? HapticFeedback.mediumImpact() : HapticFeedback.selectionClick();
    setState(() => _busy = a.kind);
    try {
      await widget.onAction(a);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final at = widget.actions.indexWhere((a) => a.attention);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final a in widget.actions)
          Expanded(
            child: AnimatedSwitcher(
              duration: AppMotion.medium,
              child: _Action(
                key: ValueKey((a.kind, a.target)),
                action: a,
                icon: _icon(a),
                tint: _tint(a, scheme),
                busy: _busy == a.kind,
                onTap: () => _run(a),
              ),
            ),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        AnimatedSize(
          duration: AppMotion.medium,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: AppMotion.medium,
            child: widget.hint == null || at < 0
                ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                : _Hint(key: ValueKey(widget.hint), text: widget.hint!, at: at, of: widget.actions.length),
          ),
        ),
      ],
    );
  }

  static IconData _icon(HomeAction a) => switch (a.kind) {
        HomeActionKind.sosActive => Iconsax.danger,
        HomeActionKind.sosNearby => Iconsax.radar_2,
        HomeActionKind.dangerAlert => Iconsax.warning_2,
        HomeActionKind.replyChat => Iconsax.message_text,
        HomeActionKind.openMessages => Iconsax.messages_2,
        HomeActionKind.turnOnLocation => Iconsax.location_slash,
        HomeActionKind.resumeProtection => Iconsax.shield_slash,
        HomeActionKind.turnOnBluetooth => Iconsax.bluetooth,
        HomeActionKind.call112 => Iconsax.call,
        HomeActionKind.shareLocation => Iconsax.location,
        HomeActionKind.askSaarthi => Iconsax.magic_star,
        HomeActionKind.groupChat => Iconsax.people,
        HomeActionKind.remindAtPlace => Iconsax.location_tick,
        HomeActionKind.walkHome => Iconsax.routing_2,
        HomeActionKind.eatNearby => Icons.restaurant_outlined,
        HomeActionKind.tripToday => Iconsax.calendar_1,
      };

  static Color _tint(HomeAction a, ColorScheme scheme) => switch (a.kind) {
        _ when a.urgent => AppColors.error,
        HomeActionKind.turnOnLocation || HomeActionKind.resumeProtection || HomeActionKind.turnOnBluetooth =>
          AppColors.warning,
        HomeActionKind.call112 => AppColors.error,
        HomeActionKind.askSaarthi => scheme.tertiary,
        HomeActionKind.groupChat => AppColors.success,
        HomeActionKind.remindAtPlace => const Color(0xFF7C4DFF),
        HomeActionKind.walkHome => AppColors.success,
        HomeActionKind.eatNearby => const Color(0xFFE8710A),
        _ => scheme.primary,
      };
}

/// A small bubble under a tile: a pointer to the tile, and a line of words.
class _Hint extends StatelessWidget {
  const _Hint({super.key, required this.text, required this.at, required this.of});

  final String text;
  final int at;
  final int of;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment((2 * at + 1) / of - 1, 0),
              child: CustomPaint(size: const Size(16, 8), painter: _Pointer(scheme.inverseSurface)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: AppRadii.mdAll),
              child: Row(
                children: [
                  Icon(Iconsax.info_circle, size: 18, color: scheme.onInverseSurface),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      text,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onInverseSurface, height: 1.3),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pointer extends CustomPainter {
  const _Pointer(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(0, size.height)
        ..lineTo(size.width / 2, 0)
        ..lineTo(size.width, size.height)
        ..close(),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Pointer old) => old.color != color;
}

class _Action extends StatelessWidget {
  const _Action({
    super.key,
    required this.action,
    required this.icon,
    required this.tint,
    required this.onTap,
    this.busy = false,
  });

  final HomeAction action;
  final IconData icon;
  final Color tint;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = action;
    // Waiting on the user: a solid tile; everyday tools: a light one.
    final strong = a.attention;
    final fill = strong ? tint : tint.withValues(alpha: busy ? 0.08 : 0.12);
    final ink = strong ? Colors.white : tint;
    return Semantics(
      button: true,
      label: a.badge > 0 ? '${a.label}, ${a.badge} new' : a.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: AppRadii.lgAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm, horizontal: AppSpacing.xxs),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: AppMotion.short,
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: fill,
                      borderRadius: AppRadii.lgAll,
                      border: strong ? null : Border.all(color: tint.withValues(alpha: 0.24)),
                      boxShadow: strong
                          ? [BoxShadow(color: tint.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 5))]
                          : null,
                    ),
                    child: Center(
                      child: busy
                          ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: ink))
                          : Icon(icon, color: ink, size: 24),
                    ),
                  ),
                  if (a.badge > 0)
                    Positioned(
                      top: -6,
                      right: -6,
                      child: _Badge(count: a.badge, color: strong ? theme.colorScheme.surface : tint, ink: strong ? tint : Colors.white),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                a.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
                  height: 1.2,
                  color: a.urgent ? AppColors.error : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.count, required this.color, required this.ink});

  final int count;
  final Color color;
  final Color ink;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 22),
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          borderRadius: AppRadii.pillAll,
          border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
        ),
        child: Text(
          count > 99 ? '99+' : '$count',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: ink, fontWeight: FontWeight.w800, height: 1),
        ),
      );
}
