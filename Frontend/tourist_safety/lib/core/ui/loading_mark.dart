import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// Something bigger is on its way: its icon with a ring turning around it, and below what is being done.
class LoadingMark extends StatelessWidget {
  const LoadingMark({super.key, required this.icon, required this.words, this.title, this.busy = true, this.onDark = false});

  final IconData icon;
  final String words;
  final String? title;

  /// False while it has only just begun: the ring and the words stay away, their room is kept.
  final bool busy;

  /// On the tour's shade instead of on a page.
  final bool onDark;

  static const _circle = 72.0, _ring = 84.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = onDark ? Colors.white : scheme.onSurface;
    final accent = onDark ? Colors.white : scheme.primary;
    Widget late(Widget child) => AnimatedOpacity(opacity: busy ? 1 : 0, duration: AppMotion.medium, child: child);
    return Semantics(
      liveRegion: busy,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: _ring,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Container(
                    width: _circle,
                    height: _circle,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: onDark ? Colors.white.withValues(alpha: 0.14) : scheme.surface,
                      border: Border.all(color: onDark ? Colors.white.withValues(alpha: 0.3) : scheme.outlineVariant),
                    ),
                    child: Icon(icon, color: accent, size: 30),
                  ),
                ),
                AnimatedSwitcher(
                  duration: AppMotion.medium,
                  child: busy
                      ? SizedBox.square(
                          dimension: _ring,
                          child: CircularProgressIndicator(strokeWidth: 3, strokeCap: StrokeCap.round, color: accent),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
          if (title case final title?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(title, style: TextStyle(color: ink, fontSize: 22, fontWeight: FontWeight.w700)),
            ),
          Padding(
            padding: EdgeInsets.only(top: title == null ? AppSpacing.md : AppSpacing.xs),
            child: late(
              ExcludeSemantics(
                excluding: !busy,
                child: Text(
                  words,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: onDark ? Colors.white70 : scheme.onSurfaceVariant, fontSize: 15, height: 1.3),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
