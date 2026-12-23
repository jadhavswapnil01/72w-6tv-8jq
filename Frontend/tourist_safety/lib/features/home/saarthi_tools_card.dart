import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/assistant_screen.dart';
import '../reminders/place_reminders.dart';
import '../reminders/time_reminders.dart';

/// One thing Saarthi does in a tap: an icon, two words, and what happens.
@immutable
class SaarthiTool {
  const SaarthiTool(this.icon, this.label, this.color, this.run);

  final IconData icon;
  final String label;
  final Color color;
  final void Function(BuildContext context) run;
}

/// What the Home card offers. A tool that needs a place starts the question for the traveller to
/// finish; "Check prices" takes the photo first.
List<SaarthiTool> saarthiTools() => [
  SaarthiTool(Iconsax.routing, 'Safest way', AppColors.success, (c) => AssistantScreen.draft(c, 'Safest way to ')),
  SaarthiTool(Iconsax.car, 'Fair fare', AppColors.info, (c) => AssistantScreen.draft(c, 'Fair auto fare to ')),
  SaarthiTool(
    Iconsax.receipt_search,
    'Check prices',
    const Color(0xFFF97316),
    (c) => AssistantScreen.askWithPhoto(c, 'Are these prices fair here?'),
  ),
  SaarthiTool(
    Iconsax.calendar_edit,
    'Plan my day',
    AppColors.primary,
    (c) => AssistantScreen.ask(c, 'Plan my day here'),
  ),
];

/// Home's way into Saarthi: an ask bar that opens the chat, and the tools people reach for on the
/// road, each one tap. Replaces a plain "Ask Saarthi" row: show what it can do, then let them ask.
class SaarthiToolsCard extends StatelessWidget {
  const SaarthiToolsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tools = saarthiTools();
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconDisc(Iconsax.magic_star, size: 36),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Ask Saarthi', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      Text(
                        'Your local friend. Works offline too.',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            _AskBar(onTap: () => context.go(Routes.assistant)),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                for (final (i, t) in tools.indexed) ...[
                  if (i > 0) const SizedBox(width: AppSpacing.sm),
                  Expanded(child: _ToolTile(tool: t)),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            const _RemindRow(),
          ],
        ),
      ),
    );
  }
}

class _AskBar extends StatelessWidget {
  const _AskBar({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Ask Saarthi anything',
      excludeSemantics: true,
      child: Material(
        color: scheme.surface,
        shape: StadiumBorder(side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, 12, 6, 12),
            child: Row(
              children: [
                Icon(Iconsax.search_normal_1, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Places, food, plans, prices...',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                  ),
                ),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                  child: Icon(Iconsax.arrow_right_3, size: 16, color: scheme.onPrimary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.tool});

  final SaarthiTool tool;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: tool.label,
      excludeSemantics: true,
      child: Material(
        color: tool.color.withValues(alpha: 0.08),
        shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            tool.run(context);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md, horizontal: 2),
            child: Column(
              children: [
                Icon(tool.icon, size: 24, color: tool.color),
                const SizedBox(height: 6),
                SizedBox(
                  height: 30,
                  child: Center(
                    child: Text(
                      tool.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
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

/// "Remind me at a place": a note that pops up on arrival. Shows how many are waiting.
class _RemindRow extends StatefulWidget {
  const _RemindRow();

  @override
  State<_RemindRow> createState() => _RemindRowState();
}

class _RemindRowState extends State<_RemindRow> {
  @override
  void initState() {
    super.initState();
    unawaited(PlaceReminders.instance.load());
    unawaited(TimeReminders.instance.load());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const color = Color(0xFF0D9488);
    return ListenableBuilder(
      listenable: Listenable.merge([PlaceReminders.instance.state, TimeReminders.instance.state]),
      builder: (context, _) {
        final n = PlaceReminders.instance.state.value.reminders.length + TimeReminders.instance.state.value.length;
        return Semantics(
          button: true,
          label: n == 0 ? 'Remind me at a place or time' : 'Reminders, $n waiting',
          excludeSemantics: true,
          child: Material(
            color: color.withValues(alpha: 0.08),
            shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                context.push(Routes.reminders);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
                child: Row(
                  children: [
                    const Icon(Iconsax.location_tick, size: 20, color: color),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'Remind me',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (n > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: const BoxDecoration(color: color, borderRadius: AppRadii.pillAll),
                        child: Text(
                          '$n waiting',
                          style: theme.textTheme.labelSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                      ),
                    const SizedBox(width: AppSpacing.xs),
                    Icon(Iconsax.arrow_right_3, size: 16, color: scheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
