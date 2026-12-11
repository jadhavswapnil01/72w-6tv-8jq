import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/router.dart' show rootNavigatorKey;
import 'app_event.dart';
import 'app_notifications.dart';

/// A top banner drawn in the root navigator's overlay, so it shows over any screen (tabs,
/// pushed routes, the map). One at a time: a new event replaces the current banner.
/// Tap opens the event's route; swipe up (or wait) dismisses it.
abstract final class InAppBanner {
  static OverlayEntry? _entry;
  static Timer? _timer;
  static int _serial = 0;

  static void show(AppEvent event, {Duration duration = const Duration(seconds: 5)}) {
    final overlay = rootNavigatorKey.currentState?.overlay;
    if (overlay == null) {
      // Router not built yet (very early startup): fall back to a system notification.
      unawaited(AppNotifications.instance.showPush(
        title: event.title,
        body: event.body,
        channelId: event.channelId,
        tag: event.id,
        route: event.route,
      ));
      return;
    }
    dismiss();
    if (event.severity == AppEventSeverity.warning || event.severity == AppEventSeverity.critical) {
      HapticFeedback.mediumImpact();
    }
    final serial = ++_serial;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _BannerView(
        key: ValueKey(serial),
        event: event,
        onTap: () {
          _remove(entry);
          AppNotifications.instance.dispatcher.dispatch(actionId: null, payload: event.route);
        },
        onDismissed: () => _remove(entry),
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    final lifetime = event.severity == AppEventSeverity.critical ? duration * 2 : duration;
    _timer = Timer(lifetime, () => _remove(entry));
  }

  static void dismiss() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry = null;
  }

  static void _remove(OverlayEntry entry) {
    if (identical(_entry, entry)) dismiss();
  }
}

class _BannerView extends StatefulWidget {
  const _BannerView({super.key, required this.event, required this.onTap, required this.onDismissed});

  final AppEvent event;
  final VoidCallback onTap;
  final VoidCallback onDismissed;

  @override
  State<_BannerView> createState() => _BannerViewState();
}

class _BannerViewState extends State<_BannerView> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 260))..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  IconData get _icon => switch (widget.event.kind) {
        AppEventKind.download => Icons.download_done_rounded,
        AppEventKind.assistant => Icons.auto_awesome_rounded,
        AppEventKind.safety => Icons.shield_outlined,
        AppEventKind.sos => Icons.sos_rounded,
        AppEventKind.chat => Icons.chat_bubble_outline_rounded,
        AppEventKind.system => Icons.info_outline_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final e = widget.event;
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (e.severity) {
      AppEventSeverity.info => (scheme.surfaceContainerHigh, scheme.onSurface),
      AppEventSeverity.success => (scheme.primaryContainer, scheme.onPrimaryContainer),
      AppEventSeverity.warning => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      AppEventSeverity.critical => (scheme.errorContainer, scheme.onErrorContainer),
    };
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, -1.4), end: Offset.zero)
                .animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic)),
            child: Dismissible(
              key: ValueKey('dismiss-${e.id}'),
              direction: DismissDirection.up,
              onDismissed: (_) => widget.onDismissed(),
              child: Semantics(
                liveRegion: true,
                container: true,
                child: Material(
                  color: bg,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: widget.onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          Icon(_icon, color: fg, size: 22),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15),
                                ),
                                if ((e.body ?? '').isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      e.body!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 13, height: 1.3),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
