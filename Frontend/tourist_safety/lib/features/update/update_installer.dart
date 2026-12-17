import 'dart:io';

import 'package:flutter/services.dart';

/// What Android said about installing the downloaded file.
enum InstallResult { started, differentSignature, olderBuild, failed }

/// Hands a downloaded update to Android to install, and tidies update files left by earlier versions of the app.
/// The download itself is [UpdateDownload]'s (the system downloader).
class UpdateInstaller {
  UpdateInstaller({required this.dir, MethodChannel? channel}) : _channel = channel ?? const MethodChannel('saarthi/update');

  final Directory dir;
  final MethodChannel _channel;

  /// Deletes downloaded updates that are no newer than the installed build [upToBuild] (already installed, or
  /// superseded).
  void clean({required int upToBuild}) {
    if (!dir.existsSync()) return;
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
}
