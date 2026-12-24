import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/header_room.dart';
import '../../../app/theme/app_layout.dart';
import '../../../app/theme/tokens.dart';
import '../../../app/widgets/net_status_chip.dart';
import '../../../core/net/connectivity_service.dart' show NetStatus;
import '../../../providers/sse_providers.dart';
import '../../../utils/app_colors.dart';
import 'chat_sections.dart';

/// The Chat tab's header: one row with the Saarthi | Messages switch and the page's buttons, on a solid block that starts at the
/// top edge of the screen. What is said slides under its lower edge. While somebody reads on, the row makes room
/// ([HeaderRoom]) and only the status bar's own strip stays.
class ChatHeader extends ConsumerWidget {
  const ChatHeader({super.key, required this.title, this.actions = const [], this.inTour = false});

  static const Key blockKey = Key('chat-header');

  /// The row's height: what [HeaderRoom] takes away.
  static const double row = 52;

  /// How far down the whole block reaches: what lies under it starts here.
  static double heightOf(BuildContext context) => MediaQuery.paddingOf(context).top + row;

  /// The page's name for a screen reader; to the eye the switch says it.
  final String title;

  /// The page's buttons, shown as one small group.
  final List<Widget> actions;

  /// The tour points at this header's switch.
  final bool inTour;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(netStatusProvider);
    final offline = status == NetStatus.offline || status == NetStatus.captivePortal;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final block = offline ? AppColors.offlineTintFor(theme.brightness) : theme.colorScheme.surface;
    final status0 = MediaQuery.paddingOf(context).top;
    return AppLayout.clampBar(
      AnimatedBuilder(
        animation: HeaderRoomScope.of(context)?.gone ?? kAlwaysDismissedAnimation,
        builder: (context, child) {
          final gone = HeaderRoomScope.of(context)?.gone.value ?? 0;
          return Container(
            key: blockKey,
            height: status0 + row * (1 - gone),
            clipBehavior: Clip.hardEdge,
            decoration: BoxDecoration(
              // Away, it is a strip of the page that keeps the clock readable.
              color: Color.lerp(block, theme.scaffoldBackgroundColor, gone),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(AppBars.radius * (1 - gone))),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: (dark ? 0.45 : 0.10) * (1 - gone)),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: row,
                  child: IgnorePointer(
                    ignoring: gone > 0.5,
                    child: Opacity(opacity: (1 - 1.6 * gone).clamp(0, 1), child: child),
                  ),
                ),
              ],
            ),
          );
        },
        child: Semantics(
          header: true,
          label: title,
          explicitChildNodes: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FittedBox(fit: BoxFit.scaleDown, child: ChatSectionSwitch(inTour: inTour)),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                NetStatusChip(status: status, compact: true),
                if (actions.isNotEmpty) HeaderIconGroup(children: actions),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A header's buttons close together on one pill: 36 dp signs, each with a touch area as high as the row.
class HeaderIconGroup extends StatelessWidget {
  const HeaderIconGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: Center(
              child: Container(
                height: 36,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
                  borderRadius: AppRadii.pillAll,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
            child: IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 48),
                  maximumSize: const Size(36, 48),
                  padding: EdgeInsets.zero,
                  iconSize: 19,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: scheme.onSurface,
                ),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        ],
      ),
    );
  }
}
