import 'package:material_ui/material_ui.dart';

import 'location_service.dart';

/// "Exact, 12 m", "About 800 m, cell towers": how well the phone knows where it is, in one small pill.
class PositionPill extends StatelessWidget {
  const PositionPill({super.key, required this.fix, this.saving = false, this.onlyApproximate = false, this.onTap, this.now});

  final LocationFix fix;

  /// Battery saver is on.
  final bool saving;

  /// The traveller allowed an approximate position only.
  final bool onlyApproximate;
  final VoidCallback? onTap;
  final DateTime? now;

  static String distance(double metres) =>
      metres >= 1000 ? '${(metres / 1000).toStringAsFixed(metres < 10000 ? 1 : 0)} km' : '${metres.round()} m';

  static String wordsFor(LocationFix fix, {bool onlyApproximate = false, DateTime? now}) {
    final far = distance(fix.accuracyM);
    final minutes = (now ?? DateTime.now()).difference(fix.at).inMinutes;
    final old = minutes < 10 ? null : (minutes < 60 ? '$minutes min ago' : '${minutes ~/ 60} h ago');
    if (onlyApproximate) return ['About $far', ?old].join(', ');
    if (fix.isApproximate) return ['About $far', old ?? (fix.accuracyM >= 800 ? 'cell towers' : 'Wi-Fi')].join(', ');
    return old == null ? 'Exact, $far' : 'Within $far, $old';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final exact = !fix.isApproximate && !onlyApproximate;
    return Material(
      color: scheme.surface,
      elevation: 2,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(exact ? Icons.gps_fixed : Icons.gps_not_fixed, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  wordsFor(fix, onlyApproximate: onlyApproximate, now: now),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              if (saving) ...[
                const SizedBox(width: 6),
                Icon(Icons.battery_saver, size: 14, color: scheme.onSurfaceVariant, semanticLabel: 'Battery saver on'),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
