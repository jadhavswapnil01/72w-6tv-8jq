// lib/providers/sse_providers.dart  -- FULL REPLACEMENT (adds netStatusProvider, resyncProvider)
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/net/connectivity_service.dart';
import '../core/net/resync_bus.dart';
import '../core/net/sse_client.dart';
import '../services/sse_manager.dart';

/// The app-wide live-updates manager (a singleton that lives as long as the app).
final sseManagerProvider = Provider<SSEManager>((ref) => SSEManager());

/// True while the live-updates stream is open.
final sseConnectionProvider = StreamProvider<bool>((ref) => ref.watch(sseManagerProvider).connectionStateStream);

/// Detailed stream status (waiting for network, connecting, open, backing off, ...).
final sseStatusProvider = StreamProvider<SseStatus>((ref) => ref.watch(sseManagerProvider).statusStream);

/// Fires after the stream reopens following a gap. Prefer [resyncProvider] (it also covers the network coming back).
final sseResyncProvider = StreamProvider<int>((ref) => ref.watch(sseManagerProvider).resyncStream);

/// Fires once when the app can reach the server again (internet back, server back, or the live
/// stream reopened). Listeners reload what they show. Coalesced, never fires at normal start-up.
final resyncProvider = StreamProvider<int>((ref) => ResyncBus.instance.stream);

/// Full network picture (link, internet, server, quality), starting from the current value.
final netStateProvider = StreamProvider<NetState>((ref) async* {
  final service = ConnectivityService.instance;
  yield service.current;
  yield* service.states;
});

/// What the UI shows; rebuilds only when the status itself changes.
final netStatusProvider = Provider<NetStatus>(
  (ref) => ref.watch(netStateProvider.select((a) => a.value?.status ?? NetStatus.online)),
);

final geofenceStreamProvider =
    StreamProvider<Map<String, dynamic>>((ref) => ref.watch(sseManagerProvider).geofenceStream);

final authorityAlertStreamProvider =
    StreamProvider<Map<String, dynamic>>((ref) => ref.watch(sseManagerProvider).authorityAlertStream);

final groupSOSStreamProvider =
    StreamProvider<Map<String, dynamic>>((ref) => ref.watch(sseManagerProvider).groupSOSStream);

final medicalStreamProvider =
    StreamProvider<Map<String, dynamic>>((ref) => ref.watch(sseManagerProvider).medicalStream);
