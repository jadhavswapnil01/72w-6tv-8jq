import 'package:background_downloader/background_downloader.dart';

import 'model_entry.dart';

const _mib = 1024 * 1024;

/// Settings > Storage & data: offline models download on Wi-Fi only (besides the phone's Data Saver).
const wifiOnlyDownloadsKey = 'downloads_wifi_only';

/// Where a model download stands. [none]: not downloading (never started, or canceled).
enum DownloadPhase {
  none,
  queued,
  waitingForNetwork,
  downloading,
  paused,
  verifying,
  installing,
  ready,
  failed,
}

/// Request headers for [entry]. Only gated files get the Hugging Face token; public
/// files go without it, so the token is not sent where it is not needed.
Map<String, String> headersFor(ModelEntry entry, String? token) {
  final value = token?.trim() ?? '';
  if (!entry.gated || value.isEmpty) return const {};
  return {'Authorization': 'Bearer $value'};
}

/// Parallel chunks make the library's own speed and time-left wrong (the notification
/// then shows progress only), and Hugging Face's CDN does not throttle a single stream
/// hard. Single stream is the default; flip this to bring parallel back for huge files.
const parallelDownloadsEnabled = false;

/// Files over 200 MB download in 4 parallel chunks (only when [parallelDownloadsEnabled]).
bool useParallel(int sizeBytes) =>
    parallelDownloadsEnabled && sizeBytes > 200 * _mib;

/// The phase for a downloader [status]. [held]: the downloader is holding the task
/// until the network (or Wi-Fi, under Data Saver) is back. A completed file still
/// has to be checked and installed, so it reads as [DownloadPhase.verifying].
DownloadPhase phaseFor(TaskStatus status, {required bool held}) {
  if (status == TaskStatus.waitingToRetry)
    return DownloadPhase.waitingForNetwork;
  if (held && (status == TaskStatus.enqueued || status == TaskStatus.running)) {
    return DownloadPhase.waitingForNetwork;
  }
  return switch (status) {
    TaskStatus.enqueued => DownloadPhase.queued,
    TaskStatus.running => DownloadPhase.downloading,
    TaskStatus.paused => DownloadPhase.paused,
    TaskStatus.complete => DownloadPhase.verifying,
    TaskStatus.failed || TaskStatus.notFound => DownloadPhase.failed,
    TaskStatus.canceled => DownloadPhase.none,
    TaskStatus.waitingToRetry => DownloadPhase.waitingForNetwork,
  };
}

/// What to tell the user when a download fails with [httpCode] (null: no response).
String failureText(int? httpCode) => switch (httpCode) {
  401 || 403 =>
    'This model needs its license accepted on Hugging Face. Accept it there, then try again.',
  404 => 'This file is no longer on Hugging Face. Choose another model.',
  _ => 'The download stopped. Check the connection, then tap Try again.',
};

const checksumFailureText =
    'The downloaded file was damaged. Download it again.';

/// Shown when a downloaded file is fine but could not be installed into the engine.
const setupFailureText = 'Saarthi could not set up this model. Try again.';

/// The downloader's own "finished" notification. It appears even if Saarthi's process is
/// gone, when the check-and-install step cannot run yet.
const downloadFinishedTitle = '{displayName} downloaded';
const downloadFinishedBody = 'Open Saarthi to finish setting up.';

/// The running notification's text. background_downloader turns each chunk's
/// update of a parallel task into a speed (megabytes over a few milliseconds:
/// hundreds of MB/s on a 3 MB/s link), and its time left comes from that speed,
/// so parallel downloads show progress only.
String notificationBody({required bool parallel}) => parallel
    ? '{progress}'
    : '{progress} · {networkSpeed} · {timeRemaining} left';

/// Download speed from overall progress over the last few seconds, and the time
/// left at that speed. Call [reset] when the download pauses or waits.
class SpeedMeter {
  static const window = Duration(seconds: 5);
  static const minSpan = Duration(seconds: 1);

  final _samples = <(DateTime, int)>[];

  void reset() => _samples.clear();

  /// Adds [doneBytes] of [totalBytes] at [at]; null until there is a second of
  /// progress to measure.
  ({double mbps, Duration remaining})? sample(
    int doneBytes,
    int totalBytes,
    DateTime at,
  ) {
    if (_samples.isNotEmpty && doneBytes < _samples.last.$2) _samples.clear();
    _samples.add((at, doneBytes));
    // Keep one sample at or before the window's start, so sparse updates still measure.
    final start = at.subtract(window);
    while (_samples.length > 2 && _samples[1].$1.isBefore(start)) {
      _samples.removeAt(0);
    }
    final (firstAt, firstBytes) = _samples.first;
    final span = at.difference(firstAt);
    final bytes = doneBytes - firstBytes;
    if (span < minSpan || bytes <= 0) return null;
    final bytesPerMs = bytes / span.inMilliseconds;
    return (
      mbps: bytesPerMs / 1000,
      remaining: Duration(
        milliseconds: ((totalBytes - doneBytes) / bytesPerMs).round(),
      ),
    );
  }
}
