import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/connectivity_service.dart' show NetStatus;
import '../../providers/sse_providers.dart';
import '../../utils/app_colors.dart';
import '../theme/app_layout.dart';
import '../theme/tokens.dart';
import '../widgets/net_status_chip.dart';
import 'edge_scrims.dart';

/// The floating top bar every tab uses: 12 dp from the edges, 56 dp high, radius 22, just
/// below the status bar, over a top scrim. When the app is offline it is tinted and shows an
/// "Offline" chip instead of any error banner.
///
/// Place it at the top of a Stack, outside SafeArea (it handles the status bar itself).
class SaarthiTopBar extends ConsumerWidget {
  const SaarthiTopBar({
    super.key,
    required this.title,
    this.icon,
    this.leading,
    this.titleTrailing,
    this.titleWidget,
    this.fitTitle = true,
    this.actions = const [],
    this.offline,
    this.scrim = true,
    this.onTitleTap,
    this.compactStatus = false,
    this.statusChip,
    this.stretchTitle = false,
    this.tray = const [],
  });

  static const Key barKey = Key('saarthi-top-bar');

  /// How far the [tray] reaches below the bar: content under a bar with a tray starts this much lower.
  static const double trayDrop = 40;

  /// [titleWidget] takes the bar's whole width (the Chat tab's switch).
  final bool stretchTitle;

  /// The page's own buttons, on a tab hanging from the bar's bottom edge (right side). Empty: no tab.
  final List<Widget> tray;

  final String title;

  /// Shown in a tinted circle before the title (ignored when [leading] is given).
  final IconData? icon;
  final Widget? leading;

  /// Small widget right after the title (e.g. a live indicator).
  final Widget? titleTrailing;

  /// Shown instead of the title text (e.g. the Chat tab's section switch); [title] stays the
  /// header's name for screen readers.
  final Widget? titleWidget;

  /// Shrinks [titleWidget] to fit (a switch); false gives it the width to cut long text short.
  final bool fitTitle;
  final List<Widget> actions;

  /// Overrides the app-wide network state (tests, previews).
  final bool? offline;
  final bool scrim;
  final VoidCallback? onTitleTap;

  /// Shows the Offline chip as an icon only, leaving the title the room (Home's name).
  final bool compactStatus;

  /// In place of the app's network chip: a screen's own, more precise status (a chat going to members
  /// nearby says "Nearby", not "Offline").
  final Widget? statusChip;

  /// The status chip shrinks to its icon when the title would not fit beside its words (large text, a
  /// narrow phone): the title is what tells the user where they are.
  bool _crowded(
    BuildContext context,
    double width,
    NetStatus? status,
    double leadWidth,
  ) {
    if (titleWidget != null || status == null || status == NetStatus.online)
      return false;
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    double measure(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: scaler,
        maxLines: 1,
        textDirection: Directionality.of(context),
      )..layout();
      final w = painter.width;
      painter.dispose();
      return w;
    }

    final titleWidth = measure(
      title,
      theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    );
    // Icon 14, its gap, the pill's padding and margin (NetStatusChip).
    final chipWidth =
        measure(
          NetStatusChip.labelFor(status),
          theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
        ) +
        14 +
        AppSpacing.xs +
        2 * AppSpacing.sm +
        AppSpacing.xs;
    final room =
        width -
        (leadWidth > 0 ? leadWidth + AppSpacing.md : 0) -
        (titleTrailing != null ? 48 + AppSpacing.sm : 0) -
        actions.length * 48;
    return titleWidth + chipWidth > room;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = offline == null
        ? ref.watch(netStatusProvider)
        : (offline! ? NetStatus.offline : NetStatus.online);
    final isOffline =
        status == NetStatus.offline || status == NetStatus.captivePortal;
    final padding = MediaQuery.paddingOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = isOffline
        ? AppColors.offlineTintFor(theme.brightness)
        : scheme.surface;
    final barTop = padding.top + AppBars.gap;

    final lead =
        leading ??
        (icon == null
            ? null
            : Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: isOffline ? AppColors.offlineAccent : scheme.primary,
                ),
              ));

    final radius = BorderRadius.circular(AppBars.radius);
    // The shape casts its own shadow, so it follows the rounded corners and stays with the bar.
    final bar = AnimatedPhysicalModel(
      key: barKey,
      duration: AppMotion.medium,
      curve: AppMotion.standard,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      elevation: AppBars.topElevation(theme.brightness),
      color: background,
      shadowColor: AppBars.topShadowColor(theme.brightness),
      child: Container(
        height: AppBars.topHeight,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              if (lead != null) ...[lead, const SizedBox(width: AppSpacing.md)],
              if (titleWidget != null && stretchTitle)
                Expanded(child: titleWidget!)
              else if (titleWidget != null)
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: fitTitle
                        ? FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: titleWidget,
                          )
                        : titleWidget,
                  ),
                )
              else
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: GestureDetector(
                          onTap: onTitleTap,
                          behavior: HitTestBehavior.opaque,
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                      if (titleTrailing != null) ...[
                        const SizedBox(width: AppSpacing.sm),
                        titleTrailing!,
                      ],
                    ],
                  ),
                ),
              if (titleTrailing != null && titleWidget != null) ...[
                const SizedBox(width: AppSpacing.sm),
                titleTrailing!,
              ],
              statusChip ??
                  NetStatusChip(
                    status: status,
                    compact:
                        compactStatus ||
                        _crowded(
                          context,
                          box.maxWidth,
                          status,
                          lead == null ? 0 : (leading != null ? 48 : 36),
                        ),
                  ),
              ...actions,
            ],
          ),
        ),
      ),
    );

    Widget body = bar;
    if (tray.isNotEmpty) {
      // The tab starts under the bar (its top is hidden there), so it seems to come out of the bar's edge.
      const tuck = 16.0;
      final tab = Material(
        color: background,
        elevation: AppBars.topElevation(theme.brightness) * 0.6,
        shadowColor: AppBars.topShadowColor(theme.brightness),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.xs, tuck, AppSpacing.xs, 0),
          child: SizedBox(
            height: trayDrop - 2,
            child: IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  iconSize: 19,
                  foregroundColor: scheme.onSurfaceVariant,
                ),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: tray),
            ),
          ),
        ),
      );
      body = SizedBox(
        height: AppBars.topHeight + trayDrop,
        child: Stack(
          children: [
            Positioned(top: AppBars.topHeight - tuck, right: AppSpacing.lg, child: tab),
            Positioned(top: 0, left: 0, right: 0, height: AppBars.topHeight, child: bar),
          ],
        ),
      );
    }

    final drop = tray.isEmpty ? 0.0 : trayDrop;
    return AppLayout.clampBar(
      SizedBox(
        height: (topScrimExtent(padding) + drop).clamp(
          barTop + AppBars.topHeight + drop + AppBars.shadowRoom,
          double.infinity,
        ),
        child: Stack(
          children: [
            if (scrim)
              const Positioned(top: 0, left: 0, right: 0, child: TopScrim()),
            Positioned(
              top: padding.top,
              left: 0,
              right: 0,
              child: BelowStatusBar(
                gap: AppBars.gap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppBars.horizontalMargin,
                    AppBars.gap,
                    AppBars.horizontalMargin,
                    AppBars.shadowRoom,
                  ),
                  child: Semantics(header: true, child: body),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
