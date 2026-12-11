// lib/features/privacy/consent_switches.dart
//
// The three consent switches, used by the registration step AND the Privacy & data screen.

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/features/privacy/consent_copy.dart';
import 'package:tourist_safety/utils/app_colors.dart';

class ConsentSwitches extends StatelessWidget {
  const ConsentSwitches({
    super.key,
    required this.values,
    required this.onChanged,
    this.enabled = true,
  });

  final Map<String, bool> values;
  final void Function(String key, bool value) onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final item in ConsentCopy.items) ...[
          _ConsentCard(
            item: item,
            value: values[item.key] ?? false,
            enabled: enabled,
            onChanged: (v) => onChanged(item.key, v),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _ConsentCard extends StatelessWidget {
  const _ConsentCard({
    required this.item,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final ConsentItem item;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: value ? AppColors.primary.withValues(alpha: 0.5) : AppColors.border,
        ),
      ),
      child: Column(
        children: [
          SwitchListTile(
            value: value,
            onChanged: enabled ? onChanged : null,
            secondary: Icon(item.icon, color: AppColors.primary),
            title: Text(
              item.title,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 15,
                color: AppColors.textPrimary,
              ),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                item.summary,
                style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary),
              ),
            ),
          ),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 16),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(
                'What this includes',
                style: TextStyle(fontSize: 13, color: AppColors.primary),
              ),
              children: [
                Text(
                  item.details,
                  style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 8),
                Text(
                  'If you leave this off: ${item.ifOff}',
                  style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
