import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../app/routes.dart';
import 'trip_api.dart';

/// What another app shared into Saarthi ("Add to trip" in its Share menu).
@immutable
class TripShare {
  const TripShare({this.files = const [], this.text, this.lost = 0});

  final List<TripInput> files;
  final String? text;

  /// Files the other app did not hand over, or that are too large.
  final int lost;

  bool get isEmpty => files.isEmpty && (text == null || text!.trim().isEmpty);
}

/// Receives shares from MainActivity (`saarthi/share`) and opens the trip import with them. A share that
/// arrives while signed out waits in memory: the router takes the traveller to the import after sign-in.
class ShareInbox {
  ShareInbox._();

  static final instance = ShareInbox._();

  static const _channel = MethodChannel('saarthi/share');

  TripShare? _pending;
  void Function(String location)? _open;

  /// Starts listening; [open] navigates (the router's openLocation).
  Future<void> start(void Function(String location) open) async {
    _open = open;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') await _take();
    });
    await _take();
  }

  /// The share for the import screen to show; null when none is waiting.
  TripShare? takePending() {
    final p = _pending;
    _pending = null;
    return p;
  }

  Future<void> _take() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('take');
      if (raw is! Map) return;
      final files = <TripInput>[
        for (final f in (raw['files'] as List? ?? const []).whereType<Map>())
          if (f['path'] is String)
            TripInput(
              path: f['path'] as String,
              mime: _mime('${f['mime'] ?? ''}', f['path'] as String),
              name: '${f['name'] ?? 'Shared file'}',
              kind: '${f['mime']}'.startsWith('image/') ? 'photo' : ('${f['mime']}'.startsWith('audio/') ? 'voice' : 'file'),
            ),
      ];
      final text = (raw['text'] as String?)?.trim();
      final share = TripShare(files: files, text: text == null || text.isEmpty ? null : text, lost: (raw['lost'] as num?)?.toInt() ?? 0);
      if (share.isEmpty && share.lost == 0) return;
      _pending = share;
      _open?.call(Routes.tripImport);
    } on MissingPluginException {
      // Not Android (tests, other platforms).
    } catch (e) {
      debugPrint('[share] $e');
    }
  }

  /// The sender's type when it is one the import reads, else the one the file name suggests.
  static String _mime(String given, String path) {
    final g = given.toLowerCase().split(';').first.trim();
    if (g == 'application/pdf' || g.startsWith('image/') || g == 'text/plain') return g;
    if (g.startsWith('audio/')) {
      return switch (g) {
        'audio/mpeg' => 'audio/mp3',
        'audio/x-wav' || 'audio/wave' => 'audio/wav',
        'audio/mp4' || 'audio/m4a' || 'audio/x-m4a' => 'audio/aac',
        'audio/opus' => 'audio/ogg',
        _ => g,
      };
    }
    return mimeFor(path);
  }
}
