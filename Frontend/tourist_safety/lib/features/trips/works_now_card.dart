// lib/features/trips/works_now_card.dart
import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/assistant_screen.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import 'rail.dart';

/// What still works today when a ticket does not confirm, the best first.
class WorksNow extends StatelessWidget {
  const WorksNow({super.key, required this.options, this.title = 'What works now'});

  final List<RailOption> options;
  final String title;

  static Future<void> _go(BuildContext context, RailOption o) async {
    if (o.url != null) {
      await launchUrl(Uri.parse(o.url!), mode: LaunchMode.externalApplication);
    } else if (o.ask != null) {
      Navigator.of(context).pop();
      AssistantScreen.ask(context, o.ask!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.sm),
        Material(
          color: scheme.surfaceContainerLow,
          borderRadius: AppRadii.lgAll,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, o) in options.indexed) ...[
                if (i > 0) Divider(height: 1, indent: 60, color: scheme.outlineVariant.withValues(alpha: 0.6)),
                Entrance(
                  order: i,
                  rise: 8,
                  child: InkWell(
                    onTap: () => unawaited(_go(context, o)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md - 2),
                      child: Row(
                        children: [
                          IconDisc(o.icon == 'bolt' ? Icons.bolt_rounded : cardIcon(o.icon), size: 36),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(o.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.3)),
                                Text(
                                  o.line,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Icon(o.url != null ? Icons.open_in_new_rounded : Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
