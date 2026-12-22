import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_layout.dart';
import '../../../app/theme/tokens.dart';
import '../../../app/widgets/net_status_chip.dart';
import '../../../core/net/connectivity_service.dart' show NetStatus;
import '../../../providers/sse_providers.dart';
import '../../../utils/app_colors.dart';
import 'chat_sections.dart';

/// The Chat tab's header: title, the page's buttons and the Saarthi | Messages switch on one solid block that starts
/// at the top edge of the screen. What is said slides under its lower edge; nothing shows between its parts.
class ChatHeader extends ConsumerWidget {
  const ChatHeader({
    super.key,
    required this.title,
    required this.icon,
    this.actions = const [],
    this.switchKey,
    this.messagesKey,
  });

  static const Key blockKey = Key('chat-header');

  static const double _row = 52;
  static const double _below = AppSpacing.sm + 2;

  /// How far down the block reaches: what lies under it starts here.
  static double heightOf(BuildContext context) =>
      MediaQuery.paddingOf(context).top + _row + ChatSectionSwitch.wideHeight + _below;

  final String title;
  final IconData icon;

  /// The page's buttons, shown as one small group.
  final List<Widget> actions;

  /// The switch and its Messages side, for the tour to point at.
  final Key? switchKey;
  final GlobalKey? messagesKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(netStatusProvider);
    final offline = status == NetStatus.offline || status == NetStatus.captivePortal;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return AppLayout.clampBar(
      AnimatedContainer(
        key: blockKey,
        duration: AppLayout.motion(context, AppMotion.medium),
        height: heightOf(context),
        padding: EdgeInsets.fromLTRB(AppSpacing.lg, MediaQuery.paddingOf(context).top, AppSpacing.lg, _below),
        decoration: BoxDecoration(
          color: offline ? AppColors.offlineTintFor(theme.brightness) : scheme.surface,
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(AppBars.radius)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.45 : 0.10),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          children: [
            SizedBox(
              height: _row,
              child: Row(
                children: [
                  Icon(icon, size: 21, color: offline ? AppColors.offlineAccent : scheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  NetStatusChip(status: status, compact: true),
                  if (actions.isNotEmpty) HeaderIconGroup(children: actions),
                ],
              ),
            ),
            ChatSectionSwitch(key: switchKey, messagesKey: messagesKey, expand: true),
          ],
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
