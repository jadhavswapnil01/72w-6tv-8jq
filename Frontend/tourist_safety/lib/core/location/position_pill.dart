import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart' show EstimateSource;

import 'location_service.dart';

/// "Exact, 12 m", "About 800 m, cell towers": how well the phone knows where it is, in one small pill. While GPS
/// listens it says how that goes ("35 m, getting better").
class PositionPill extends StatelessWidget {
  const PositionPill({
    super.key,
    required this.fix,
    this.saving = false,
    this.onlyApproximate = false,
    this.off = false,
    this.search,
    this.onTap,
    this.now,
  });

  final LocationFix? fix;

  /// Battery saver is on.
  final bool saving;

  /// The traveller allowed an approximate position only.
  final bool onlyApproximate;

  /// Location is off or not allowed: this is where they were last.
  final bool off;

  /// GPS is listening.
  final ExactSearch? search;
  final VoidCallback? onTap;
  final DateTime? now;

  static String distance(double metres) =>
      metres >= 1000 ? '${(metres / 1000).toStringAsFixed(metres < 10000 ? 1 : 0)} km' : '${metres.round()} m';

  static String wordsFor(LocationFix fix, {bool onlyApproximate = false, bool off = false, DateTime? now}) {
    final far = distance(fix.accuracyM);
    final minutes = (now ?? DateTime.now()).difference(fix.at).inMinutes;
    final ago = switch (minutes) {
      < 60 => '$minutes min ago',
      < 48 * 60 => '${minutes ~/ 60} h ago',
      _ => '${minutes ~/ (24 * 60)} days ago',
    };
    if (off) return 'Location is off, seen here ${minutes < 2 ? 'just now' : ago}';
    final old = minutes < 10 ? null : ago;
    if (onlyApproximate) return ['About $far', ?old].join(', ');
    if (fix.isApproximate) {
      final towers = fix.source == null ? fix.accuracyM >= 800 : fix.source == EstimateSource.cell;
      return ['About $far', old ?? (towers ? 'cell towers' : 'Wi-Fi')].join(', ');
    }
    return old == null && fix.accuracyM <= 50 ? 'Exact, $far' : ['Within $far', ?old].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final f = fix;
    final looking = search;
    final exact = f != null && !f.isApproximate && !onlyApproximate;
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
              if (looking != null)
                const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
              else
                Icon(
                  off ? Icons.location_off_outlined : (exact ? Icons.gps_fixed : Icons.gps_not_fixed),
                  size: 16,
                  color: scheme.primary,
                ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  looking?.words ??
                      (f == null ? 'Looking for you' : wordsFor(f, onlyApproximate: onlyApproximate, off: off, now: now)),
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
