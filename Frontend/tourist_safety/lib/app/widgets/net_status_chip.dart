// lib/app/widgets/net_status_chip.dart  -- NEW FILE
//
// The ONE offline indicator. Use it in every header (SaarthiTopBar, Home, Map) and as an AppBar
// action on plain-AppBar screens:  AppBar(actions: [const NetStatusChip(), ...])
//   offline          -> "Offline"          (no internet; the app works from saved data)
//   captive portal   -> "Sign in to Wi-Fi"
//   server down      -> "Limited"          (internet works, Saarthi's server does not answer)
// Tap = check again now. No banners, no red error boxes.
// It says its words once per change of status, wherever the user is, then settles to its icon (SettlingPill);
// a bar built later (another screen) shows the icon alone, on the tinted bar.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/connectivity_service.dart';
import '../../providers/sse_providers.dart';
import '../../utils/app_colors.dart';
import '../theme/tokens.dart';
import 'settling_pill.dart';

class NetStatusChip extends ConsumerWidget {
  const NetStatusChip({super.key, this.status, this.compact = false});

  /// The chip's words for [status] ('' online, when it shows nothing).
  static String labelFor(NetStatus status) => switch (status) {
    NetStatus.offline => 'Offline',
    NetStatus.captivePortal => 'Sign in to Wi-Fi',
    NetStatus.serverDown => 'Limited',
    NetStatus.online => '',
  };

  /// Overrides the app-wide status (tests, previews).
  final NetStatus? status;

  /// Icon only from the start (the words stay in the tooltip and for screen readers): for a bar whose title
  /// needs the room, like Home's name.
  final bool compact;

  /// How long the words of a new status stay before the chip settles to its icon.
  static const hold = Duration(seconds: 3);

  // The words go out once per change of status, app-wide: the last status any chip saw, whether its words
  // are still owed (only a chip with room shows them), and when they were shown.
  static NetStatus? _seen;
  static bool _owed = false;
  static DateTime _announcedAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = status ?? ref.watch(netStatusProvider) ?? NetStatus.online;
    final now = DateTime.now();
    if (s != _seen) {
      _seen = s;
      _owed = true;
    }
    // Home's icon-only chip leaves the words for the first bar that can show them.
    if (_owed && !compact) {
      _owed = false;
      _announcedAt = now;
    }
    final left = compact || _owed
        ? Duration.zero
        : hold - now.difference(_announcedAt);
    return AnimatedSwitcher(
      duration: AppMotion.medium,
      child: s == NetStatus.online
          ? const SizedBox.shrink(key: ValueKey('net-online'))
          : _Chip(
              key: ValueKey(s),
              status: s,
              settled: compact || left <= Duration.zero,
              hold: left > Duration.zero ? left : hold,
            ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.status,
    required this.settled,
    required this.hold,
  });

  final NetStatus status;
  final bool settled;
  final Duration hold;

  (IconData, String, Color, String) get _look => switch (status) {
    NetStatus.offline => (
      Icons.cloud_off_rounded,
      'Offline',
      AppColors.offlineAccent,
      'No internet. Showing what is saved on this phone. Tap to check again.',
    ),
    NetStatus.captivePortal => (
      Icons.wifi_lock_rounded,
      'Sign in to Wi-Fi',
      AppColors.offlineAccent,
      'This Wi-Fi needs a sign-in page before it gives internet. Tap to check again.',
    ),
    NetStatus.serverDown => (
      Icons.sync_problem_rounded,
      'Limited',
      AppColors.warning,
      'Saarthi cannot be reached right now. Showing saved data. Tap to try again.',
    ),
    NetStatus.online => (Icons.check_rounded, '', AppColors.success, ''),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, label, color, hint) = _look;
    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.xs),
      child: SettlingPill(
        icon: icon,
        label: label,
        color: color,
        semanticLabel: '$label. $hint',
        tooltip: hint,
        settled: settled,
        hold: hold,
        onTap: () {
          HapticFeedback.selectionClick();
          ConnectivityService.instance.recheck(force: true);
        },
      ),
    );
  }
}

/// Gives a header its background: the normal surface online, the offline tint when there is no
/// internet. `builder` gets the colour to paint and the status.
class NetAwareSurface extends ConsumerWidget {
  const NetAwareSurface({super.key, required this.builder, this.base});

  final Color? base;
  final Widget Function(BuildContext context, Color surface, NetStatus status)
  builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(netStatusProvider);
    final theme = Theme.of(context);
    final tinted =
        status == NetStatus.offline || status == NetStatus.captivePortal;
    final surface = tinted
        ? AppColors.offlineTintFor(theme.brightness)
        : (base ?? theme.colorScheme.surface);
    return builder(context, surface, status);
  }
}
