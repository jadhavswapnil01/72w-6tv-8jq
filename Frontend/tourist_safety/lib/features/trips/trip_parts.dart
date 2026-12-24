// lib/features/trips/trip_parts.dart
//
// The parts of the Trip page, and the slim row that switches between them. It goes up with the page: nothing more covers the view.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';

enum TripPart {
  plan('Plan'),
  tickets('Tickets'),
  money('Money'),
  memories('Memories');

  const TripPart(this.label);

  final String label;
}

/// Another screen wants this part of the Trip page in front.
final askedTripPart = ValueNotifier<TripPart?>(null);

class TripPartsRow extends StatelessWidget {
  const TripPartsRow({super.key, required this.parts, required this.at, required this.onPick, this.look = const {}});

  final List<TripPart> parts;
  final TripPart at;
  final ValueChanged<TripPart> onPick;

  /// Where something waits for them.
  final Set<TripPart> look;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme, dark = scheme.brightness == Brightness.dark, n = parts.length, i = parts.indexOf(at);
    final d = MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: Container(
        height: 40,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: dark ? scheme.surface : AppColors.textSecondary.withValues(alpha: 0.10), borderRadius: AppRadii.mdAll),
        child: Stack(
          children: [
            AnimatedAlign(
              duration: d,
              curve: AppMotion.standard,
              alignment: Alignment(n < 2 ? 0 : -1 + 2 * i / (n - 1), 0),
              child: FractionallySizedBox(
                widthFactor: 1 / n,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: dark ? scheme.surfaceContainerHighest : scheme.surface,
                    borderRadius: BorderRadius.circular(AppRadii.md - 3),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 4, offset: const Offset(0, 1))],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (final p in parts)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: p == at,
                      label: look.contains(p) ? '${p.label}, something to look at' : p.label,
                      excludeSemantics: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: p == at
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                onPick(p);
                              },
                        child: Center(
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: AnimatedDefaultTextStyle(
                                  duration: d,
                                  style: DefaultTextStyle.of(context).style.copyWith(
                                    fontSize: 13.5,
                                    fontWeight: p == at ? FontWeight.w700 : FontWeight.w600,
                                    color: p == at ? AppColors.textPrimary : AppColors.textSecondary,
                                  ),
                                  child: Text(p.label, maxLines: 1),
                                ),
                              ),
                              if (look.contains(p))
                                Positioned(
                                  right: -9,
                                  top: 1,
                                  child: Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(color: AppColors.warning, shape: BoxShape.circle),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
