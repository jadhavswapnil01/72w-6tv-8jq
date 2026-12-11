import 'dart:async';

import '../../../app/routes.dart';
import '../../../core/notifications/app_event.dart';
import '../../../core/notifications/app_events.dart';
import '../../../core/push/push_channels.dart';
import 'download_policy.dart';
import 'model_download_manager.dart';

/// Tells the user when a model/embedder download is ready or has failed, wherever they are in
/// the app (in-app banner) or outside it (system notification on `saarthi_downloads`).
///
/// Division of labour with the downloader's own notifications (see model_download_manager.dart):
///  * progress, paused, "downloaded" and plain network failures: shown by background_downloader
///    (it is the only thing that can speak while the Dart side is not running), so those events
///    use `pushCovers` and only add the in-app banner;
///  * checksum / install failures only this app knows about: system notification from here.
///
/// Start it BEFORE `ModelDownloadManager.initialize()`, so downloads that finished while Saarthi
/// was closed are announced when the manager verifies and installs them at startup.
class DownloadEvents {
  DownloadEvents._();
  static final DownloadEvents instance = DownloadEvents._();

  StreamSubscription<ModelDownloadState>? _sub;
  final Map<String, DownloadPhase> _last = {};
  final Set<String> _muted = {};

  /// Variants announced some other way (the offline setup says "Saarthi can now answer offline").
  void mute(String variantId) => _muted.add(variantId);

  void start() =>
      _sub ??= ModelDownloadManager.instance.changes.listen(_onChange);

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _last.clear();
  }

  static const _localFailures = {checksumFailureText, setupFailureText};

  void _onChange(ModelDownloadState s) {
    final before = _last[s.variantId];
    _last[s.variantId] = s.phase;
    if (before == s.phase) return;
    final entry = ModelDownloadManager.instance.entryFor(s.variantId);
    final name = entry?.displayName ?? 'The model';

    switch (s.phase) {
      case DownloadPhase.ready:
        if (_muted.remove(s.variantId)) return;
        final embedder = entry?.embedder ?? false;
        unawaited(
          AppEvents.instance.emit(
            AppEvent(
              id: 'download-${s.variantId}',
              kind: AppEventKind.download,
              severity: AppEventSeverity.success,
              title: '$name is ready',
              body: embedder
                  ? 'City guides can now be searched without internet.'
                  : 'Saarthi can use it to answer without internet.',
              channelId: PushChannels.downloads,
              route: Routes.models,
              pushCovers:
                  true, // the downloader's "downloaded" notification covers the background
            ),
          ),
        );
      case DownloadPhase.failed:
        final error = s.error ?? failureText(null);
        unawaited(
          AppEvents.instance.emit(
            AppEvent(
              id: 'download-${s.variantId}',
              kind: AppEventKind.download,
              severity: AppEventSeverity.warning,
              title: '$name is not ready',
              body: error,
              channelId: PushChannels.downloads,
              route: Routes.models,
              pushCovers: !_localFailures.contains(
                error,
              ), // plain failures: the downloader's error notification
            ),
          ),
        );
      default:
        break;
    }
  }
}
