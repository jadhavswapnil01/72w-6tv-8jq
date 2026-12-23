import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../core/ui/flush_icon.dart';
import '../../features/chat/ui/chat_sections.dart';
import '../theme/app_layout.dart';
import '../theme/tokens.dart';
import '../tour/spots.dart';
import '../tour/tour.dart';

/// The floating bottom bar: four tabs with the SOS button raised in the middle.
/// 12 dp from the edges, 68 dp high, radius 22, 8 dp above the system navigation inset.
class SaarthiBottomBar extends StatelessWidget {
  const SaarthiBottomBar({
    super.key,
    required this.index,
    required this.onSelect,
    required this.onSos,
    this.sosActive = false,
    this.sosPulse,
  });

  static const double sosSize = 60;
  static const double sosOverhang = 22;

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
    final scheme = Theme.of(context).colorScheme;
    final inset = MediaQuery.paddingOf(context).bottom;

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
          listenable: Listenable.merge([
            ChatSections.unread,
            ChatSections.assistantUnread,
          ]),
          builder: (context, _) => tab(
            ChatSections.unread.value,
            ChatSections.assistantUnread.value,
          ),
        ),
      );
    }

    return AppLayout.clampBar(
      Padding(
        padding: EdgeInsets.fromLTRB(
          AppBars.horizontalMargin,
          0,
          AppBars.horizontalMargin,
          inset + AppBars.gap,
        ),
        child: SizedBox(
          height: AppBars.bottomHeight + sosOverhang,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Container(
                height: AppBars.bottomHeight,
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(AppBars.radius),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                  boxShadow: AppBars.bottomShadow(Theme.of(context).brightness),
                ),
                child: Row(
                  children: [
                    item(0),
                    item(1),
                    const SizedBox(width: sosSize + AppSpacing.md),
                    item(2),
                    item(3),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                child: TourSpot(
                  Spots.sos,
                  child: _SosButton(
                    active: sosActive,
                    pulse: sosPulse,
                    onTap: onSos,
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
      label: badge > 0
          ? '$label, $badge unread'
          : (hasDot ? '$label, new answer' : label),
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 32,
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? scheme.primary.withValues(alpha: 0.14)
                          : Colors.transparent,
                      borderRadius: AppRadii.pillAll,
                    ),
                    child: FlushIcon(
                      selected ? selectedIcon : icon,
                      size: 22,
                      color: color,
                    ),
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
                          color: const Color(
                            0xFFB91C1C,
                          ), // white on it is 6.5:1 (on #EF4444 only 3.8:1)
                          borderRadius: AppRadii.pillAll,
                          border: Border.all(color: scheme.surface, width: 1.5),
                        ),
                        child: Text(
                          badge > 99 ? '99+' : '$badge',
                          style: const TextStyle(
                            fontSize: 9.5,
                            height: 1,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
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
              const SizedBox(height: 2),
              // Shrinks (never wraps or overflows) on narrow phones and large fonts.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedDefaultTextStyle(
                  duration: AppMotion.short,
                  style: TextStyle(
                    fontFamily: Theme.of(
                      context,
                    ).textTheme.labelSmall?.fontFamily,
                    fontSize: 11,
                    color: color,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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

class _SosButton extends StatelessWidget {
  const _SosButton({
    required this.active,
    required this.pulse,
    required this.onTap,
  });

  final bool active;
  final Animation<double>? pulse;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final button = Semantics(
      button: true,
      label: active ? 'SOS active' : 'SOS',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: SaarthiBottomBar.sosSize,
          height: SaarthiBottomBar.sosSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              colors: [Color(0xFFFF6B7D), Color(0xFFFD4C54)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.red.withValues(alpha: active ? 0.45 : 0.25),
                blurRadius: active ? 24 : 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Icon(
            active ? Iconsax.record_circle : Iconsax.warning_2,
            color: Colors.white,
            size: 26,
          ),
        ),
      ),
    );
    final p = pulse;
    if (!active || p == null) return button;
    return AnimatedBuilder(
      animation: p,
      builder: (context, child) =>
          Transform.scale(scale: 1.0 + 0.08 * p.value, child: child),
      child: button,
    );
  }
}
