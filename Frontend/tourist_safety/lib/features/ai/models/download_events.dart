import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../../app/routes.dart';
import '../../../core/notifications/app_event.dart';
import '../../../core/notifications/app_events.dart';
import '../../../core/push/push_channels.dart';
import '../engine/active_model.dart';
import 'download_policy.dart';
import 'model_download_manager.dart';
import 'model_entry.dart';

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

  /// The first model on the phone is the one to answer with: nobody downloads one to then look for "Use".
  Future<void> _chooseFirst(ModelEntry entry) async {
    try {
      await ActiveModel.instance.restore();
      if (ActiveModel.instance.state.value.entry == null) await ActiveModel.instance.select(entry);
    } catch (e) {
      debugPrint('[models] ${entry.variantId} could not be chosen: $e');
    }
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
        if (entry != null && !embedder) unawaited(_chooseFirst(entry));
        unawaited(
          AppEvents.instance.emit(
            AppEvent(
              id: 'download-${s.variantId}',
              kind: AppEventKind.download,
              severity: AppEventSeverity.success,
              title: '$name is ready',
              body: embedder
                  ? 'Without internet, Saarthi now finds the right part of your city guides.'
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
