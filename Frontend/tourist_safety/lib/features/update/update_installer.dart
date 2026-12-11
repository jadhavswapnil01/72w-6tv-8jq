import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'update_models.dart';

class UpdateFailed implements Exception {
  UpdateFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The user paused: the partial file is kept and the download continues from it.
class UpdatePaused implements Exception {}

/// The file arrived whole but is not what the server announced: it was deleted.
class UpdateCorrupt extends UpdateFailed {
  UpdateCorrupt() : super('The download was damaged. Try again.');
}

class DownloadResponse {
  DownloadResponse({required this.status, required this.body, this.close});
  final int status;
  final Stream<List<int>> body;
  final void Function()? close;
}

typedef Opener = Future<DownloadResponse> Function(Uri url, int from);

/// What Android said about installing the downloaded file.
enum InstallResult { started, differentSignature, olderBuild, failed }

/// Downloads an update (resuming, and checking its SHA-256) and hands it to Android to install.
class UpdateInstaller {
  UpdateInstaller({required this.dir, Opener? open, MethodChannel? channel})
      : _open = open ?? _openOverHttp,
        _channel = channel ?? const MethodChannel('saarthi/update');

  /// True while a download runs, so the start-up tidy never deletes the file being written.
  static bool downloading = false;

  final Directory dir;
  final Opener _open;
  final MethodChannel _channel;

  File _part(UpdateOffer o) => File('${dir.path}/update-${o.build}.apk.part');
  File _done(UpdateOffer o) => File('${dir.path}/update-${o.build}.apk');

  /// The verified APK for [offer]. A partial file from an interrupted try is continued.
  Future<File> download(UpdateOffer offer, Uri url, void Function(double) onProgress, {bool Function()? paused}) async {
    downloading = true;
    try {
      return await _download(offer, url, onProgress, paused);
    } finally {
      downloading = false;
    }
  }

  Future<File> _download(UpdateOffer offer, Uri url, void Function(double) onProgress, bool Function()? paused) async {
    final done = _done(offer);
    if (done.existsSync() && await _hash(done) == offer.sha256) {
      onProgress(1);
      return done;
    }
    final part = _part(offer);
    var from = part.existsSync() ? part.lengthSync() : 0;
    if (from > offer.size) {
      part.deleteSync();
      from = 0;
    }
    final response = await _open(url, from);
    try {
      final resumed = from > 0 && response.status == 206;
      if (response.status != 200 && !resumed) {
        throw UpdateFailed('The server could not send the update (${response.status}).');
      }
      if (!resumed) from = 0;
      onProgress((from / offer.size).clamp(0.0, 1.0));
      final sink = part.openSync(mode: resumed ? FileMode.append : FileMode.write);
      var have = from;
      try {
        await for (final chunk in response.body) {
          if (paused?.call() ?? false) throw UpdatePaused();
          sink.writeFromSync(chunk);
          have += chunk.length;
          onProgress((have / offer.size).clamp(0.0, 1.0));
        }
      } finally {
        sink.closeSync();
      }
    } catch (e) {
      if (e is UpdateFailed && part.existsSync() && part.lengthSync() == 0) part.deleteSync();
      rethrow;
    } finally {
      response.close?.call();
    }
    if (part.lengthSync() != offer.size || await _hash(part) != offer.sha256) {
      part.deleteSync();
      throw UpdateCorrupt();
    }
    part.renameSync(done.path);
    onProgress(1);
    return done;
  }

  static Future<String> _hash(File f) async => (await sha256.bind(f.openRead()).first).toString();

  /// Deletes downloaded updates that are no newer than the installed build [upToBuild] (already installed, or
  /// superseded). Never touches anything while a download is running.
  void clean({required int upToBuild}) {
    if (downloading || !dir.existsSync()) return;
    for (final f in dir.listSync()) {
      final name = f.path.split(Platform.pathSeparator).last;
      final m = RegExp(r'^update-(\d+)\.apk(\.part)?$').firstMatch(name);
      if (f is File && m != null && int.parse(m.group(1)!) <= upToBuild) f.deleteSync();
    }
  }

  Future<bool> canInstall() async => (await _channel.invokeMethod<bool>('canInstall')) ?? false;

  Future<void> openInstallSettings() => _channel.invokeMethod<void>('openInstallSettings');

  Future<InstallResult> install(File apk) async {
    final code = await _channel.invokeMethod<String>('install', {'path': apk.path});
    return switch (code) {
      'started' => InstallResult.started,
      'signature' => InstallResult.differentSignature,
      'older' => InstallResult.olderBuild,
      _ => InstallResult.failed,
    };
  }

  static Future<DownloadResponse> _openOverHttp(Uri url, int from) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 30);
    try {
      final req = await client.getUrl(url);
      if (url.host.contains('ngrok')) req.headers.set('ngrok-skip-browser-warning', 'true');
      if (from > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
      final res = await req.close();
      // A download that stalls for 30 s fails instead of hanging; the next try resumes.
      return DownloadResponse(
        status: res.statusCode,
        body: res.timeout(const Duration(seconds: 30)),
        close: () => client.close(force: true),
      );
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }
}
