// lib/screens/auth/registration_chrome.dart
//
// ONE header + progress indicator for the whole registration flow. Replaces the five private
// copies of `_RegistrationHeader` / `RegistrationProgressIndicator` / `TripProgressIndicator`
// and fixes the inconsistent numbering ("1 of 5" ... "3 of 6" ... "6 of 6").
//
// The flow has exactly 5 pages (identity step was removed):
//   1 Personal info -> 2 Trip & itinerary -> 3 AI suggestions -> 4 Health & emergency -> 5 Finish

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/app/theme/tokens.dart';

abstract final class RegistrationSteps {
  static const int total = 5;

  static const int personal = 1;
  static const int itinerary = 2;
  static const int suggestions = 3;
  static const int emergency = 4;
  static const int finish = 5;

  static const List<String> titles = [
    'About you',
    'Your trip',
    'Suggestions',
    'Health & emergency',
    'Verify email',
  ];

  static const List<IconData> icons = [
    Iconsax.user,
    Iconsax.map,
    Iconsax.magic_star,
    Iconsax.health,
    Iconsax.tick_circle,
  ];
}

/// What the registration header's back does: the flow's previous step, or leaving on the first.
class RegistrationNav extends InheritedWidget {
  const RegistrationNav({super.key, required this.back, required super.child});

  final VoidCallback back;

  static RegistrationNav? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RegistrationNav>();

  @override
  bool updateShouldNotify(RegistrationNav old) => old.back != back;
}

/// The registration flow's top bar (spec §5.19): the app's floating bar with back, the step's name and
/// "Step x of 5" with a five-part progress line. Place it with `Positioned(top: 0, left: 0, right: 0)`;
/// it clears the status bar itself. Content starts below [RegistrationHeader.inset].
class RegistrationHeader extends StatelessWidget {
  const RegistrationHeader({super.key, required this.step});

  /// 1-based step number (use the [RegistrationSteps] constants).
  final int step;

  /// Where a page's content starts so the bar does not cover it.
  static double inset(BuildContext context) =>
      MediaQuery.paddingOf(context).top +
      AppBars.gap +
      AppBars.topHeight +
      AppSpacing.lg;

  @override
  Widget build(BuildContext context) {
    final i = (step - 1).clamp(0, RegistrationSteps.total - 1);
    final title = RegistrationSteps.titles[i];
    return SaarthiTopBar(
      title: title,
      fitTitle: false,
      titleWidget: _StepTitle(title: title, step: step),
      leading: IconButton(
        tooltip: step == 1 ? 'Leave' : 'Back',
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () {
          final nav = RegistrationNav.maybeOf(context);
          if (nav != null) {
            nav.back();
          } else {
            Navigator.maybePop(context);
          }
        },
      ),
    );
  }
}

class _StepTitle extends StatelessWidget {
  const _StepTitle({required this.title, required this.step});

  final String title;
  final int step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      header: true,
      label: '$title. Step $step of ${RegistrationSteps.total}',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Text(
                'Step $step of ${RegistrationSteps.total}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              for (var s = 1; s <= RegistrationSteps.total; s++)
                AnimatedContainer(
                  duration: AppMotion.medium,
                  margin: const EdgeInsets.only(right: 3),
                  width: s == step ? 14 : 6,
                  height: 4,
                  decoration: BoxDecoration(
                    borderRadius: AppRadii.pillAll,
                    color: s <= step ? scheme.primary : scheme.outlineVariant,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A registration step's main action, pinned to the bottom and above the keyboard (spec §5.19).
class RegistrationAction extends StatelessWidget {
  const RegistrationAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.enabled = true,
    this.note,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final bool enabled;

  /// A short line under the button (what happens next, a status).
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.md,
            AppSpacing.xl,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                button: true,
                enabled: enabled && !busy,
                label: busy ? '$label, working' : label,
                excludeSemantics: true,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  onPressed: enabled && !busy
                      ? onPressed
                      : (busy ? () {} : null),
                  child: busy
                      ? SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: scheme.onPrimary,
                          ),
                        )
                      : Text(label),
                ),
              ),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    note!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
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
