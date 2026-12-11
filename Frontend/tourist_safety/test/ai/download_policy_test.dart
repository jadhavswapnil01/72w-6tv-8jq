import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/ai/models/download_policy.dart';
import 'package:tourist_safety/features/ai/models/model_entry.dart';

const _mib = 1024 * 1024;

ModelEntry model({bool gated = false, int size = 300 * _mib}) => ModelEntry(
      id: 'm',
      displayName: 'M',
      family: 'f',
      variantId: 'm/v',
      sizeBytes: size,
      fileType: ModelFileType.litertlm,
      modelType: ModelType.general,
      gated: gated,
      sha256: 'a' * 64,
      url: 'https://huggingface.co/o/r/resolve/abc/m.litertlm',
      installFilename: 'm.litertlm',
      caps: const {},
    );

void main() {
  test('publicModelGetsNoAuthHeader', () {
    expect(headersFor(model(), 'hf_secret'), isEmpty);
    expect(headersFor(model(), null), isEmpty);
  });

  test('gatedModelGetsBearer', () {
    expect(headersFor(model(gated: true), 'hf_secret'), {'Authorization': 'Bearer hf_secret'});
    expect(headersFor(model(gated: true), null), isEmpty);
    expect(headersFor(model(gated: true), '  '), isEmpty);
  });

  test('parallelAbove200MB', () {
    expect(useParallel(200 * _mib), isFalse);
    // Single-stream by default (parallelDownloadsEnabled = false) so UIDT notifications show speed & ETA.
    expect(useParallel(200 * _mib + 1), isFalse);
    expect(useParallel(50 * _mib), isFalse);
  });

  group('phaseFor', () {
    test('held for the network reads as waiting, whatever the status', () {
      expect(phaseFor(TaskStatus.enqueued, held: true), DownloadPhase.waitingForNetwork);
      expect(phaseFor(TaskStatus.running, held: true), DownloadPhase.waitingForNetwork);
      expect(phaseFor(TaskStatus.waitingToRetry, held: false), DownloadPhase.waitingForNetwork);
    });

    test('maps the downloader statuses', () {
      expect(phaseFor(TaskStatus.enqueued, held: false), DownloadPhase.queued);
      expect(phaseFor(TaskStatus.running, held: false), DownloadPhase.downloading);
      expect(phaseFor(TaskStatus.paused, held: false), DownloadPhase.paused);
      expect(phaseFor(TaskStatus.complete, held: false), DownloadPhase.verifying);
      expect(phaseFor(TaskStatus.failed, held: false), DownloadPhase.failed);
      expect(phaseFor(TaskStatus.notFound, held: false), DownloadPhase.failed);
      expect(phaseFor(TaskStatus.canceled, held: false), DownloadPhase.none);
    });
  });

  test('failure text says what to do, without blaming the user', () {
    expect(failureText(401), contains('license'));
    expect(failureText(403), contains('license'));
    expect(failureText(404), contains('no longer'));
    expect(failureText(null), contains('Try again'));
    expect(checksumFailureText, contains('Download it again'));
  });

  group('SpeedMeter', () {
    final t0 = DateTime(2026, 12, 3, 8, 37);
    DateTime at(int ms) => t0.add(Duration(milliseconds: ms));
    const total = 214643392;

    test('measures over at least a second, not per chunk update', () {
      // Parallel chunks report a few ms apart: 2 MB in 5 ms must not read as 400 MB/s.
      final meter = SpeedMeter();
      expect(meter.sample(0, total, at(0)), isNull);
      expect(meter.sample(2000000, total, at(5)), isNull);
      final r = meter.sample(3400000, total, at(1000))!;
      expect(r.mbps, closeTo(3.4, 0.001));
      expect(r.remaining.inSeconds, ((total - 3400000) / 3400000).round());
    });

    test('follows the recent rate, not the whole download', () {
      final meter = SpeedMeter();
      meter.sample(0, total, at(0));
      meter.sample(1000000, total, at(10000)); // 0.1 MB/s for 10 s
      meter.sample(11000000, total, at(15000)); // then 2 MB/s
      final r = meter.sample(13000000, total, at(16000))!;
      expect(r.mbps, closeTo(2.0, 0.05));
    });

    test('a pause starts a fresh measurement', () {
      final meter = SpeedMeter();
      meter.sample(0, total, at(0));
      meter.sample(5000000, total, at(2000));
      meter.reset();
      expect(meter.sample(5000000, total, at(60000)), isNull);
      expect(meter.sample(8000000, total, at(61000))!.mbps, closeTo(3.0, 0.001));
    });

    test('no progress reads as no estimate', () {
      final meter = SpeedMeter();
      meter.sample(5000000, total, at(0));
      expect(meter.sample(5000000, total, at(2000)), isNull);
    });
  });

  test('parallel downloads leave the library speed out of the notification', () {
    // background_downloader divides chunk bursts by milliseconds for parallel tasks.
    expect(notificationBody(parallel: false), '{progress} · {networkSpeed} · {timeRemaining} left');
    expect(notificationBody(parallel: true), '{progress}');
  });
}
