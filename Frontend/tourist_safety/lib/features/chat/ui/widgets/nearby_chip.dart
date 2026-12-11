import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../app/widgets/settling_pill.dart';
import '../../../../core/ui/presentation.dart';

/// In a chat with no internet, in place of the app's "Offline" pill: messages are going to members nearby
/// over Bluetooth. When the chat opens (or loses internet) it says "Nearby" with a soft glow, then settles
/// to a still icon; a tap explains how it works. It says "Nearby" once per chat while the app runs.
class NearbyChip extends StatefulWidget {
  const NearbyChip({super.key, required this.conversationId});

  final String conversationId;

  /// Chats that already said "Nearby" since the app started.
  static final _shown = <String>{};

  @override
  State<NearbyChip> createState() => _NearbyChipState();
}

class _NearbyChipState extends State<NearbyChip> {
  // Decided once, when the pill appears: later rebuilds keep it as it is.
  late final bool _settled = !NearbyChip._shown.add(widget.conversationId);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: AppSpacing.xs),
    child: SettlingPill(
      icon: Icons.wifi_tethering_rounded,
      label: 'Nearby',
      color: Theme.of(context).colorScheme.primary,
      pulse: true,
      settled: _settled,
      semanticLabel:
          'Nearby. No internet: messages go to members nearby over Bluetooth. Tap to learn more.',
      tooltip: 'No internet. Messages go to members nearby over Bluetooth.',
      onTap: () {
        HapticFeedback.selectionClick();
        showNearbyExplainer(context);
      },
    ),
  );
}

/// How chatting without internet works: a small picture of the path a message takes, then three lines.
Future<void> showNearbyExplainer(BuildContext context) => showQuickCard<void>(
  context,
  builder: (context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Chatting without internet',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const _Path(),
        const SizedBox(height: AppSpacing.lg),
        const _Point(
          icon: Iconsax.bluetooth,
          text:
              'Messages go phone to phone over Bluetooth, to members within about 30 m (100 ft).',
        ),
        const _Point(
          icon: Iconsax.global,
          text:
              'When you or anyone who has them is back online, they reach the rest of the group.',
        ),
        _Point(
          icon: Icons.done_all_rounded,
          text:
              'One tick: sent from this phone. Two: on their phone. Blue: read.',
          color: scheme.primary,
        ),
      ],
    );
  },
);

/// You -> members nearby -> everyone: three stops joined by the way the message travels.
class _Path extends StatelessWidget {
  const _Path();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.lg,
      ),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.06),
        borderRadius: AppRadii.lgAll,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Stop(icon: Iconsax.mobile, label: 'You', color: scheme.primary),
          _Link(label: 'Bluetooth', color: scheme.primary),
          _Stop(
            icon: Iconsax.people,
            label: 'Members nearby',
            color: scheme.primary,
          ),
          _Link(label: 'Internet', color: scheme.onSurfaceVariant),
          _Stop(
            icon: Iconsax.global,
            label: 'Everyone, once online',
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _Stop extends StatelessWidget {
  const _Stop({required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 72,
    child: Column(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: 0.14),
          ),
          child: Icon(icon, size: 22, color: color),
        ),
        const SizedBox(height: AppSpacing.xs + 2),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurface,
            fontWeight: FontWeight.w600,
            height: 1.25,
          ),
        ),
      ],
    ),
  );
}

/// A dotted line between two stops, with how the message gets across.
class _Link extends StatelessWidget {
  const _Link({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              for (var i = 0; i < 6; i++)
                Expanded(
                  child: Container(
                    height: 2,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.55),
                      borderRadius: AppRadii.pillAll,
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

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 20,
            color: color ?? theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
