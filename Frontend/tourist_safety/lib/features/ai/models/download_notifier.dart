// NEW FILE -> lib/features/ai/models/download_notifier.dart
//
// "Ready" / "did not download" notifications for models, the guide embedder and city guides,
// on the existing `saarthi_downloads` channel (low importance: no sound, no badge).
// Everything goes through AppNotifications, the single owner of flutter_local_notifications.
// Tapping opens On-device AI (Routes.models).

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../app/routes.dart';
import '../../../core/notifications/app_notifications.dart';
import '../../../core/push/push_channels.dart';
import '../rag/city_guides.dart';
import 'download_policy.dart';
import 'model_download_manager.dart';
import 'model_entry.dart';

class DownloadNotifier {
  DownloadNotifier._();

  static final instance = DownloadNotifier._();

  final _guideTimers = <String, Timer>{};
  final _lastGuide = <String, GuideStatus>{};

  /// Called by ModelDownloadManager on every state change.
  void onModelState(
    ModelDownloadState? before,
    ModelDownloadState now,
    ModelEntry? entry,
  ) {
    if (before == null) return;
    final wasBusy = before.active || before.phase == DownloadPhase.paused;
    if (!wasBusy) return;
    final name = entry?.displayName ?? 'The model';
    final embedder = entry?.embedder ?? false;
    final tag = 'dl-${now.variantId}';
    switch (now.phase) {
      case DownloadPhase.verifying when before.phase != DownloadPhase.verifying:
        _show(
          tag,
          embedder ? 'Checking smart search' : 'Checking $name',
          'Making sure the file is not damaged.',
        );
      case DownloadPhase.installing
          when before.phase != DownloadPhase.installing:
        _show(
          tag,
          embedder ? 'Setting up smart search' : 'Setting up $name',
          'Almost done.',
        );
      case DownloadPhase.ready:
        _show(
          tag,
          embedder ? 'Smart search is ready' : '$name is ready',
          embedder
              ? 'Saarthi can now find the right part of a city guide by meaning.'
              : 'Open On-device AI and tap Use to answer offline with it.',
        );
      case DownloadPhase.failed:
        _show(tag, '$name did not download', now.error ?? failureText(null));
      default:
        break;
    }
  }

  /// "Saarthi will use it": the offline setup chose the model after it finished.
  void modelChosen(ModelEntry model) => _show(
    'dl-${model.variantId}',
    'Saarthi can now answer offline',
    '${model.displayName} is set up and ready to use without internet.',
  );

  /// Watches the city guides and notifies when one finishes or fails.
  void watchGuides(ValueListenable<Map<String, GuideState>> states) {
    states.addListener(() {
      for (final s in states.value.values) {
        _guide(s);
      }
    });
  }

  void _guide(GuideState s) {
    final prev = _lastGuide[s.city];
    if (prev == s.status) return;
    _lastGuide[s.city] = s.status;
    _guideTimers.remove(s.city)?.cancel();
    final tag = 'guide-${s.city}';
    switch (s.status) {
      case GuideStatus.keywordOnly when prev == GuideStatus.downloading:
        // With an embedder, indexing starts right away and cancels this timer.
        _guideTimers[s.city] = Timer(
          const Duration(seconds: 2),
          () => _show(
            tag,
            '${s.city} guide is ready',
            'Saarthi can answer questions about ${s.city} without internet.',
          ),
        );
      case GuideStatus.ready when prev == GuideStatus.indexing:
        _show(
          tag,
          '${s.city} guide is ready',
          'Smart search is on. Saarthi can answer about ${s.city} offline.',
        );
      case GuideStatus.keywordOnly when prev == GuideStatus.indexing:
        _show(
          tag,
          '${s.city} guide is ready',
          'Searched by keyword. Smart search was not finished.',
        );
      case GuideStatus.failed:
        _show(
          tag,
          '${s.city} guide did not download',
          s.error ?? 'Check the connection and try again.',
        );
      default:
        break;
    }
  }

  void _show(String tag, String title, String body) {
    unawaited(
      AppNotifications.instance.showPush(
        title: title,
        body: body,
        channelId: PushChannels.downloads,
        tag: tag,
        route: Routes.models,
      ),
    );
  }
}
