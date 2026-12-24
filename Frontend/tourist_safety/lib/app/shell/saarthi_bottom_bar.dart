import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../core/ui/flush_icon.dart';
import '../../features/chat/ui/chat_sections.dart';
import '../theme/app_layout.dart';
import '../theme/tokens.dart';
import '../tour/spots.dart';
import '../tour/tour.dart';

/// The floating bottom bar: four tabs, and the SOS button in the middle, where the bar rises a little around it. As low as
/// thumbs allow, because everything else on the screen is behind it.
class SaarthiBottomBar extends StatelessWidget {
  const SaarthiBottomBar({
    super.key,
    required this.index,
    required this.onSelect,
    required this.onSos,
    this.sosActive = false,
    this.sosPulse,
  });

  static const double sosSize = 48;

  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onSos;
  final bool sosActive;

  /// 0..1 pulse that scales the SOS button while an SOS is active.
  final Animation<double>? sosPulse;

  static const _items = <(IconData, IconData, String)>[
    (Iconsax.home_2, Iconsax.home_25, 'Home'),
    (Iconsax.message_text_1, Iconsax.message_text5, 'Chat'),
    (Iconsax.routing_2, Iconsax.routing_25, 'Trip'),
    (Iconsax.map_1, Iconsax.map5, 'Map'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget item(int i) {
      final (icon, selectedIcon, label) = _items[i];
      Widget tab(int badge, bool assistantDot) => _NavItem(
        icon: icon,
        selectedIcon: selectedIcon,
        label: label,
        selected: index == i,
        badge: badge,
        hasDot: assistantDot,
        onTap: () => onSelect(i),
      );
      if (i != 1) return Expanded(child: tab(0, false));
      return Expanded(
        child: ListenableBuilder(
          listenable: Listenable.merge([ChatSections.unread, ChatSections.assistantUnread]),
          builder: (context, _) => tab(ChatSections.unread.value, ChatSections.assistantUnread.value),
        ),
      );
    }

    return AppLayout.clampBar(
      Padding(
        padding: EdgeInsets.fromLTRB(
          AppBars.horizontalMargin,
          0,
          AppBars.horizontalMargin,
          MediaQuery.paddingOf(context).bottom + AppBars.bottomGap,
        ),
        child: SizedBox(
          height: AppBars.bottomHeight + AppBars.bottomRise,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Container(
                height: AppBars.bottomHeight,
                decoration: ShapeDecoration(
                  color: scheme.surface,
                  shape: _BarShape(BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6))),
                  shadows: AppBars.bottomShadow(theme.brightness),
                ),
                // Ink shows on the bar itself.
                child: Material(
                  type: MaterialType.transparency,
                  child: Row(
                    children: [
                      item(0),
                      item(1),
                      const SizedBox(width: sosSize + AppSpacing.lg),
                      item(2),
                      item(3),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 0,
                bottom: 0,
                child: _SosButton(active: sosActive, pulse: sosPulse, onTap: onSos),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded ends, and a soft rise in the middle: one outline around the tabs and the SOS button.
class _BarShape extends ShapeBorder {
  const _BarShape(this.edge);

  final BorderSide edge;

  /// Half the width of the rise, at its foot.
  static const _foot = 50.0;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(edge.width);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const r = AppBars.radius, round = Radius.circular(r);
    final x = rect.center.dx, y = rect.top;
    return Path()
      ..moveTo(rect.left + r, y)
      ..lineTo(x - _foot, y)
      ..cubicTo(x - _foot * 0.6, y, x - _foot * 0.52, y - AppBars.bottomRise, x, y - AppBars.bottomRise)
      ..cubicTo(x + _foot * 0.52, y - AppBars.bottomRise, x + _foot * 0.6, y, x + _foot, y)
      ..lineTo(rect.right - r, y)
      ..arcToPoint(Offset(rect.right, y + r), radius: round)
      ..lineTo(rect.right, rect.bottom - r)
      ..arcToPoint(Offset(rect.right - r, rect.bottom), radius: round)
      ..lineTo(rect.left + r, rect.bottom)
      ..arcToPoint(Offset(rect.left, rect.bottom - r), radius: round)
      ..lineTo(rect.left, y + r)
      ..arcToPoint(Offset(rect.left + r, y), radius: round)
      ..close();
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect.deflate(edge.width));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) =>
      canvas.drawPath(getOuterPath(rect.deflate(edge.width / 2)), edge.toPaint()..style = PaintingStyle.stroke);

  @override
  ShapeBorder scale(double t) => _BarShape(edge.scale(t));
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge = 0,
    this.hasDot = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badge;
  final bool hasDot;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: badge > 0 ? '$label, $badge unread' : (hasDot ? '$label, new answer' : label),
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 30,
        child: SizedBox(
          height: AppBars.bottomHeight,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: AppMotion.medium,
                    curve: AppMotion.standard,
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xxs + 1),
                    decoration: BoxDecoration(
                      color: selected ? scheme.primary.withValues(alpha: 0.14) : Colors.transparent,
                      borderRadius: AppRadii.pillAll,
                    ),
                    child: FlushIcon(selected ? selectedIcon : icon, size: 21, color: color),
                  ),
                  if (badge > 0)
                    Positioned(
                      top: -3,
                      right: -3,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 16),
                        height: 16,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFB91C1C), // white on it is 6.5:1 (on #EF4444 only 3.8:1)
                          borderRadius: AppRadii.pillAll,
                          border: Border.all(color: scheme.surface, width: 1.5),
                        ),
                        child: Text(
                          badge > 99 ? '99+' : '$badge',
                          style: const TextStyle(fontSize: 9.5, height: 1, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                    )
                  else if (hasDot)
                    Positioned(
                      top: -2,
                      right: -2,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: scheme.surface, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 1),
              // Shrinks (never wraps or overflows) on narrow phones and large fonts.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedDefaultTextStyle(
                  duration: AppMotion.short,
                  style: TextStyle(
                    fontFamily: Theme.of(context).textTheme.labelSmall?.fontFamily,
                    fontSize: 11,
                    height: 1.2,
                    color: color,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  child: Text(label, maxLines: 1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The red button in the rise. The whole height of the bar around it takes the tap.
class _SosButton extends StatelessWidget {
  const _SosButton({required this.active, required this.pulse, required this.onTap});

  final bool active;
  final Animation<double>? pulse;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Widget button = Material(
      type: MaterialType.circle,
      color: const Color(0xFFD92D3A),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        width: SaarthiBottomBar.sosSize,
        height: SaarthiBottomBar.sosSize,
        decoration: const BoxDecoration(
          // White letters on it are 4.5:1 at its lightest.
          gradient: LinearGradient(
            colors: [Color(0xFFE02F3C), Color(0xFFC81E2B)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: active
                ? const Icon(Iconsax.record_circle, color: Colors.white, size: 24)
                : const Text(
                    'SOS',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(fontSize: 14.5, height: 1, letterSpacing: 0.4, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
          ),
        ),
      ),
    );
    button = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFD92D3A).withValues(alpha: active ? 0.45 : 0.30),
            blurRadius: active ? 16 : 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: button,
    );
    button = TourSpot(Spots.sos, child: button);
    if (pulse case final p? when active) {
      button = AnimatedBuilder(
        animation: p,
        builder: (context, child) => Transform.scale(scale: 1 + 0.06 * p.value, child: child),
        child: button,
      );
    }
    return Semantics(
      button: true,
      label: active ? 'SOS active' : 'SOS',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: SaarthiBottomBar.sosSize + AppSpacing.md,
          child: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs + 1),
            child: Align(alignment: Alignment.topCenter, child: button),
          ),
        ),
      ),
    );
  }
}
