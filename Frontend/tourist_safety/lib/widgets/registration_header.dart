// NEW FILE  ->  lib/widgets/registration_header.dart
//
// Replaces: _RegistrationHeader + _RegistrationProgressIndicator (ai_suggestions), _RegistrationHeader +
// RegistrationProgressIndicator (registration_final), _Header + TripProgressIndicator (itenarary.dart),
// _Header + TripProgressIndicator (emergency.dart). The flow now has FIVE steps (the identity step is gone):
//   1 Personal info   2 Trip itinerary   3 AI suggestions   4 Health & emergency   5 Complete registration
import 'package:material_ui/material_ui.dart';

import '../app/theme/tokens.dart';

abstract final class RegistrationFlow {
  static const int totalSteps = 5;
  static const List<String> titles = [
    'Personal info',
    'Trip itinerary',
    'AI suggestions',
    'Health & emergency',
    'Complete registration',
  ];
}

class RegistrationHeader extends StatelessWidget {
  const RegistrationHeader({super.key, required this.step, this.icon, this.title})
      : assert(step >= 1 && step <= RegistrationFlow.totalSteps);

  /// 1-based.
  final int step;
  final IconData? icon;

  /// Defaults to the step's name in [RegistrationFlow.titles].
  final String? title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = title ?? RegistrationFlow.titles[step - 1];
    final label = 'Step $step of ${RegistrationFlow.totalSteps}: $name';
    return Semantics(
      container: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: AppRadii.lgAll,
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 10, offset: const Offset(0, 4))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                if (icon != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Icon(icon, color: scheme.onSurfaceVariant),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            RegistrationDots(step: step),
          ],
        ),
      ),
    );
  }
}

class RegistrationDots extends StatelessWidget {
  const RegistrationDots({super.key, required this.step});

  final int step;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 1; i <= RegistrationFlow.totalSteps; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            width: i == step ? 12 : 8,
            height: i == step ? 12 : 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < step
                  ? scheme.secondary
                  : i == step
                      ? scheme.primary
                      : scheme.outlineVariant,
            ),
          ),
      ],
    );
  }
}
