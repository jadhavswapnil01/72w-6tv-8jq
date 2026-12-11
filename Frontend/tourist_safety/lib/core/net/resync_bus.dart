// lib/core/net/resync_bus.dart  -- NEW FILE
//
// "Everything is reachable again: reload what you show." One coalesced signal for the whole app,
// fed by the connectivity service (NetEvent.restored) and by the SSE stream reopening after a gap.
// Screens listen with the [ResyncOnRestore] mixin (StatefulWidget) or `resyncProvider` (Riverpod).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../services/sse_manager.dart';
import 'connectivity_service.dart';

class ResyncBus {
  ResyncBus._();
  static final ResyncBus instance = ResyncBus._();

  final StreamController<int> _controller = StreamController<int>.broadcast();
  StreamSubscription<NetEvent>? _net;
  StreamSubscription<int>? _sse;
  Timer? _timer;
  int _count = 0;

  Stream<int> get stream => _controller.stream;

  /// Call once at start-up (main()).
  void start() {
    _net ??= ConnectivityService.instance.events.listen((e) {
      if (e == NetEvent.restored) trigger();
    });
    _sse ??= SSEManager().resyncStream.listen((_) => trigger());
  }

  /// Several sources often fire together (link back + SSE reopened): one signal, 1.2 s later.
  void trigger() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1200), () {
      if (!_controller.isClosed) _controller.add(++_count);
    });
  }
}

/// Add to a State to reload its data whenever the app is reachable again:
///
/// ```dart
/// class _MyState extends State<My> with ResyncOnRestore<My> {
///   @override
///   Future<void> onResync() => _load();
/// }
/// ```
mixin ResyncOnRestore<T extends StatefulWidget> on State<T> {
  StreamSubscription<int>? _resyncSub;

  /// Reload from the server (the screen's usual "load" function).
  Future<void> onResync();

  @override
  void initState() {
    super.initState();
    _resyncSub = ResyncBus.instance.stream.listen((_) {
      if (mounted) unawaited(onResync().catchError((Object e) => debugPrint('[resync] $runtimeType: $e')));
    });
  }

  @override
  void dispose() {
    _resyncSub?.cancel();
    super.dispose();
  }
}
