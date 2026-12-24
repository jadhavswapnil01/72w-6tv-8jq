import 'package:flutter_edge_ai/flutter_edge_ai.dart';

import '../../../core/net/wifi_only.dart';
import '../models/download_policy.dart';
import '../models/model_download_manager.dart';
import '../models/model_entry.dart';

/// The models matching [query] (name, family or id, any case) that have every one of [caps].
List<ModelEntry> filterModels(
  List<ModelEntry> all, {
  String query = '',
  Set<ModelCap> caps = const {},
}) {
  final q = query.trim().toLowerCase();
  return [
    for (final e in all)
      if ((q.isEmpty ||
              e.displayName.toLowerCase().contains(q) ||
              e.family.toLowerCase().contains(q) ||
              e.id.toLowerCase().contains(q)) &&
          e.caps.containsAll(caps))
        e,
  ];
}

/// Decimal units, as Android's storage settings show them: 345 MB, 1.8 GB.
String sizeLabel(int bytes) {
  if (bytes < 1000 * 1000) return '${(bytes / 1e3).round()} KB';
  if (bytes < 1000 * 1000 * 1000) return '${(bytes / 1e6).round()} MB';
  final gb = bytes / 1e9;
  return gb >= 10 ? '${gb.round()} GB' : '${gb.toStringAsFixed(1)} GB';
}

String _left(Duration d) {
  if (d.inMinutes < 1) return 'less than a minute left';
  if (d.inHours < 1) return '${d.inMinutes} min left';
  final minutes = d.inMinutes % 60;
  return minutes == 0
      ? '${d.inHours} h left'
      : '${d.inHours} h $minutes min left';
}

/// The status line under a model while it downloads.
String downloadLine(ModelDownloadState s) {
  final percent = '${(s.progress * 100).round()}%';
  return switch (s.phase) {
    DownloadPhase.none => '',
    DownloadPhase.queued => 'Starting',
    DownloadPhase.waitingForNetwork => WifiOnly.waiting,
    DownloadPhase.downloading => [
      percent,
      if (s.speedMBps != null) '${s.speedMBps!.toStringAsFixed(1)} MB/s',
      if (s.timeRemaining != null) _left(s.timeRemaining!),
    ].join(' · '),
    DownloadPhase.paused => 'Paused at $percent',
    DownloadPhase.verifying => 'Checking the file',
    DownloadPhase.installing => 'Setting up',
    DownloadPhase.ready => 'Downloaded',
    DownloadPhase.failed => s.error ?? 'The download stopped.',
  };
}

String backendLabel(PreferredBackend? backend) => switch (backend) {
  PreferredBackend.gpu => 'GPU',
  PreferredBackend.cpu => 'CPU',
  PreferredBackend.npu => 'NPU',
  null => 'Not loaded',
};

/// The one button a model's tile offers.
enum TileAction {
  download,
  needsAccess,
  pause,
  resume,
  retry,
  busy,
  use,
  active,
  installed,
}

/// [selectable] is false for the guide embedder: once installed there is nothing
/// to choose.
TileAction tileAction(
  ModelDownloadState s, {
  required bool active,
  required bool gatedWithoutToken,
  bool selectable = true,
}) => switch (s.phase) {
  DownloadPhase.none =>
    gatedWithoutToken ? TileAction.needsAccess : TileAction.download,
  DownloadPhase.queued ||
  DownloadPhase.waitingForNetwork ||
  DownloadPhase.downloading => TileAction.pause,
  DownloadPhase.paused => TileAction.resume,
  DownloadPhase.failed => TileAction.retry,
  DownloadPhase.verifying || DownloadPhase.installing => TileAction.busy,
  DownloadPhase.ready when !selectable => TileAction.installed,
  DownloadPhase.ready => active ? TileAction.active : TileAction.use,
};

String fileTypeLabel(ModelFileType type) => switch (type) {
  ModelFileType.litertlm => 'LiteRT-LM',
  ModelFileType.task || ModelFileType.binary => 'MediaPipe',
  ModelFileType.gguf => 'GGUF',
  ModelFileType.builtIn => 'Built-in',
  ModelFileType.onnx => 'ONNX',
};
