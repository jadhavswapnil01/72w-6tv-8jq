import 'package:material_ui/material_ui.dart';

import '../net/connectivity_service.dart';

/// The one "you are offline" indicator for every header (SaarthiTopBar, Home, Map, plain AppBars).
/// Shows nothing while online or still checking; otherwise says which layer is down.
class NetworkStatusChip extends StatelessWidget {
  const NetworkStatusChip({super.key, this.compact = false});

  final bool compact;

  static (IconData, String)? _look(NetStatus s) => switch (s) {
        NetStatus.offline => (Icons.wifi_off_rounded, 'Offline'),
        NetStatus.captivePortal => (Icons.public_off_rounded, 'Sign in to Wi-Fi'),
        NetStatus.serverDown => (Icons.cloud_off_rounded, 'Server unreachable'),
        NetStatus.online => null,
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return StreamBuilder<NetState>(
      stream: ConnectivityService.instance.states,
      initialData: ConnectivityService.instance.current,
      builder: (context, snap) {
        final look = _look((snap.data ?? ConnectivityService.instance.current).status);
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: look == null
              ? const SizedBox.shrink(key: ValueKey('online'))
              : Semantics(
                  liveRegion: true,
                  label: look.$2,
                  child: Container(
                    key: ValueKey(look.$2),
                    padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 4),
                    decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(999)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(look.$1, size: 14, color: scheme.onErrorContainer),
                        if (!compact) ...[
                          const SizedBox(width: 4),
                          Text(
                            look.$2,
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                  color: scheme.onErrorContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}
