import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/theme/app_layout.dart';
import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';

/// What the phone can do while there is no internet.
enum OfflineStripState {
  /// Nothing on the phone answers: offer to set it up.
  setUp,

  /// A model is chosen and waits for the internet.
  waiting,

  /// The phone's own model answers.
  ready;

  /// The strip to show; null for none.
  static OfflineStripState? of({required bool offline, required bool hasModel, required bool downloading}) {
    if (!offline) return null;
    if (hasModel) return ready;
    return downloading ? waiting : setUp;
  }
}

/// Remembers a strip closed with its cross, each kind by itself: closing "set up" must not hide "answering from your
/// phone" later.
abstract final class OfflineStripMemory {
  static const quiet = Duration(days: 7);

  static String _key(OfflineStripState s) => 'offline_strip_closed_${s.name}';

  static Future<bool> closed(OfflineStripState s, {DateTime? now}) async {
    final at = (await SharedPreferences.getInstance()).getInt(_key(s));
    if (at == null) return false;
    return (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(at)) < quiet;
  }

  static Future<void> close(OfflineStripState s, {DateTime? now}) async =>
      (await SharedPreferences.getInstance()).setInt(_key(s), (now ?? DateTime.now()).millisecondsSinceEpoch);
}

/// A slim note that comes out from behind the text bar's top edge while there is no internet: lay the bar over its
/// last [tuck] pixels.
class OfflineStrip extends StatelessWidget {
  const OfflineStrip({super.key, required this.state, required this.onSetUp, required this.onClose});

  /// What stays in sight, and what the text bar covers.
  static const double visible = 36;
  static const double tuck = 14;

  final OfflineStripState state;
  final VoidCallback onSetUp;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, text, action) = switch (state) {
      OfflineStripState.setUp => (Icons.cloud_off_rounded, 'No internet.', 'Set up offline Saarthi'),
      OfflineStripState.waiting => (Iconsax.document_download, 'Offline Saarthi waits for internet', null),
      OfflineStripState.ready => (Iconsax.cpu, 'Answering from your phone', null),
    };
    final accent = AppColors.offlineAccent;
    final words = theme.textTheme.labelMedium;
    return AppLayout.clampBar(
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Material(
          color: AppColors.offlineTintFor(theme.brightness),
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            side: BorderSide(color: accent.withValues(alpha: 0.35)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: action == null ? null : onSetUp,
            child: Container(
              height: visible + tuck,
              padding: const EdgeInsets.only(bottom: tuck),
              child: Row(
                children: [
                  const SizedBox(width: AppSpacing.md),
                  Icon(icon, size: 16, color: accent),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: text),
                          if (action != null)
                            TextSpan(
                              text: '  $action',
                              style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: words,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Hide for a week',
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: onClose,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
