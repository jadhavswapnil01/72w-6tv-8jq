// lib/features/near/near_chip.dart
import 'package:material_ui/material_ui.dart';

import '../../utils/app_colors.dart';
import 'near.dart';

/// A kind that is on the map now: its name opens the list, the cross takes it away; a spinner while it is looked for.
class NearChip extends StatelessWidget {
  NearChip({super.key, required NearKind kind, required this.onClose, this.onTap, this.loading = false, this.count})
    : icon = kind.icon,
      color = kind.color,
      label = kind.label;

  /// Anything else that was asked onto the map, such as the saved places.
  const NearChip.of({super.key, required this.icon, required this.color, required this.label, required this.onClose, this.onTap, this.count})
    : loading = false;

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onClose;
  final VoidCallback? onTap;
  final bool loading;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      elevation: 2,
      shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: 0.5))),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: InkWell(
              onTap: loading ? null : onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (loading)
                      SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: color))
                    else
                      Icon(icon, size: 16, color: color),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        count == null ? label : '$label, $count',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Tooltip(
            message: 'Hide',
            child: InkWell(
              onTap: onClose,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 11, 12, 11),
                child: Icon(Icons.close_rounded, size: 16, color: AppColors.textSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
