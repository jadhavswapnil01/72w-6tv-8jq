/// Saarthi's native core: the guardian foreground service, the movement-aware safety
/// score, device stats and the Bluetooth SOS mesh. Everything here keeps working when
/// the Flutter UI is closed; this API only configures and observes it.
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'src/mesh_api.dart';
import 'src/messages.g.dart';

export 'src/mesh_api.dart';
export 'src/messages.g.dart'
    show
        ChatDuty,
        ChatEnvelope,
        ChatItemMeta,
        CoreConfig,
        CoreEvent,
        CoreEventType,
        DangerZone,
        DevFlags,
        DeviceStats,
        EstimateSource,
        GuardianStatus,
        LiveShareSpec,
        LocationEstimate,
        MeshIdentityKeys,
        MeshInfo,
        MeshPeerKeys,
        MeshSessionState,
        MeshSos,
        ReachState,
        SafetyScoreSnapshot,
        ScoreSource,
        SystemSetting,
        TrackingMode,
        TrackingPrefs,
        TripLine,
        TripPlace,
        ZoneFenceStatus;

/// Tracking preferences for a mode with the spec multipliers
/// (distance: battery saver 2.0, balanced 1.0, precise 0.5; staleness the same).
TrackingPrefs trackingPrefsFor(TrackingMode mode) {
  final m = switch (mode) {
    TrackingMode.batterySaver => 2.0,
    TrackingMode.balanced => 1.0,
    TrackingMode.precise => 0.5,
  };
  return TrackingPrefs(
    mode: mode,
    distanceMultiplier: m,
    stalenessMultiplier: m,
  );
}

abstract final class SaarthiCore {
  static SaarthiCoreHostApi _api = SaarthiCoreHostApi();

  /// Replaces the generated host API with a fake in tests.
  @visibleForTesting
  static set hostApi(SaarthiCoreHostApi api) => _api = api;
  static Stream<CoreEvent>? _events;

  /// Server URL, token and user, stored natively so the guardian can work alone.
  static Future<void> configure(CoreConfig config) => _api.configure(config);

  static Future<void> startGuardian({bool scanner = true}) =>
      _api.startGuardian(scanner);

  static Future<void> stopGuardian() => _api.stopGuardian();

  static Future<void> startLiveShare(LiveShareSpec spec) => _api.startLiveShare(spec);

  static Future<void> stopLiveShare() => _api.stopLiveShare();

  static Future<LiveShareSpec?> liveShare() => _api.liveShare();

  static Future<void> wipeUserData() => _api.wipeUserData();

  static Future<void> setScannerEnabled(bool enabled) =>
      _api.setScannerEnabled(enabled);

  static Future<GuardianStatus> getStatus() => _api.getStatus();

  /// The last score (online or offline estimate), or null before the first one.
  static Future<SafetyScoreSnapshot?> getScore() => _api.getScore();

  /// Fetches a fresh score now (falls back to the offline estimate without a network).
  static Future<SafetyScoreSnapshot?> refreshScore() => _api.refreshScore();

  static Future<DeviceStats> getDeviceStats() => _api.getDeviceStats();

  static Future<LocationEstimate?> getLastEstimate() => _api.getLastEstimate();

  static Future<void> setTrackingPrefs(TrackingPrefs prefs) =>
      _api.setTrackingPrefs(prefs);

  /// The itinerary's places: their cell packs are fetched ahead of the trip.
  static Future<void> setTripPlaces(List<TripPlace> places) =>
      _api.setTripPlaces(places);

  /// The trip's lines in the always-on notification (the next steps, or the place being toured), each shown
  /// from its start time; empty clears them.
  static Future<void> setTripLines(List<TripLine> lines) => _api.setTripLines(lines);

  /// The tracking preferences in use (Balanced until changed).
  static Future<TrackingPrefs> getTrackingPrefs() => _api.getTrackingPrefs();

  /// Zones used by the offline estimate when the server cannot be reached.
  static Future<void> setDangerZones(List<DangerZone> zones) =>
      _api.setDangerZones(zones);

  /// Zone alerts while Saarthi is closed (Android geofences): on or off; the set refreshes in the background.
  static Future<ZoneFenceStatus> setZoneFences(bool enabled) => _api.setZoneFences(enabled);

  static Future<ZoneFenceStatus> getZoneFenceStatus() => _api.getZoneFenceStatus();

  /// Arrival briefs and place tips while Saarthi is closed (Android geofences); quiet, at most 3 tips a day.
  static Future<ZoneFenceStatus> setFenceTips(bool enabled) => _api.setFenceTips(enabled);

  /// Opens a system screen; false when this device has no such screen.
  static Future<bool> openSystemSettings(SystemSetting setting) =>
      _api.openSystemSettings(setting);

  static Future<bool> isLocationOn() => _api.isLocationOn();

  /// The system's in-app "Turn on location" dialog; true when Location is on afterwards.
  static Future<bool> requestLocationOn() => _api.requestLocationOn();

  /// Stores this phone's mesh keys (null when signed out) and the group members whose SOS it can read.
  static Future<void> setMeshPeers(
    MeshIdentityKeys? identity,
    List<MeshPeerKeys> peers,
  ) => _api.setMeshPeers(identity, peers);

  /// Starts this phone's SOS on the Bluetooth mesh (or refreshes the running one) and returns its id.
  /// Throws [MeshNotReadyException] when the mesh keys have never been synced.
  static Future<String> triggerSos(
    SosKind kind, {
    required double lat,
    required double lon,
    required int batteryPct,
  }) async {
    try {
      return await _api.triggerSos(kind.code, lat, lon, batteryPct);
    } on PlatformException catch (e) {
      if (e.code == 'no-mesh-keys')
        throw MeshNotReadyException(
          e.message ?? 'The SOS mesh is not set up yet.',
        );
      rethrow;
    }
  }

  /// New position for the running SOS; false when none is running.
  static Future<bool> updateSosLocation({
    required double lat,
    required double lon,
    required int batteryPct,
  }) => _api.updateSosLocation(lat, lon, batteryPct);

  /// Cancels the running SOS; nearby phones and the server learn it is over. False when none is running.
  static Future<bool> cancelSos() => _api.cancelSos();

  static Future<MeshInfo> getMeshState() => _api.getMeshState();

  /// Takes a cancelled SOS off the air.
  static Future<void> stopRelaying(String sid) => _api.stopRelaying(sid);

  /// While the mesh screen is open the phone scans at full speed.
  static Future<void> setMeshScreenVisible(bool visible) =>
      _api.setMeshScreenVisible(visible);

  /// Plays a vibration waveform once: [timingsMs] alternate off/on, [amplitudes] 0..255 per step.
  /// Phones without amplitude control vibrate at their default strength.
  static Future<void> vibrateWaveform(
    List<int> timingsMs,
    List<int> amplitudes,
  ) => _api.vibrateWaveform(timingsMs, amplitudes);

  static Future<void> stopVibration() => _api.stopVibration();

  /// Serves an encrypted chat envelope to phones nearby; returns its mailbox id (hex).
  static Future<String> queueChatEnvelope(
    Uint8List envelope,
    Uint8List hint, {
    int ttlSeconds = 86400,
    int hops = 4,
  }) => _api.queueChatEnvelope(envelope, hint, ttlSeconds, hops);

  /// Chat v3: like [queueChatEnvelope], with the item's metadata (pieces, done commitment, hops, life).
  static Future<String> queueChatItem(Uint8List envelope, ChatItemMeta meta) =>
      _api.queueChatItem(envelope, meta);

  /// Marks items active (in the beacon) or passive (served only to a phone that asks).
  static Future<void> setChatDuty(List<ChatDuty> duties) => _api.setChatDuty(duties);

  /// The receiver of [itemId] has it: reveal [secret] so every phone carrying it lets go.
  static Future<void> publishDone(Uint8List itemId, Uint8List secret) =>
      _api.publishDone(itemId, secret);

  static Future<void> cancelChatEnvelopes(List<String> ids) =>
      _api.cancelChatEnvelopes(ids);

  static Future<void> setChatListening(bool active) =>
      _api.setChatListening(active);

  /// Envelopes fetched from phones nearby since the last call (a [CoreEventType.chatInbox] event says when).
  static Future<List<ChatEnvelope>> drainChatInbox() => _api.drainChatInbox();

  /// Hints of this phone's conversations (today and tomorrow).
  static Future<void> setChatHints(List<Uint8List> hints) =>
      _api.setChatHints(hints);

  /// This phone's 4-byte "typing" tag in the chat beacon, or null to take it off; it drops by itself 6 s after the
  /// last call (spec §5.21).
  static Future<void> setChatTyping(Uint8List? tag) => _api.setChatTyping(tag);

  static Future<void> setPresenceTags(List<Uint8List> tags) => _api.setPresenceTags(tags);

  /// A chat or the chat list is on screen: scan and announce for chat at low latency while it needs the radio.
  static Future<void> setChatOnScreen(bool visible) =>
      _api.setChatOnScreen(visible);

  /// Someone nearby is typing in one of this phone's conversations: listen at full rate for a few seconds.
  static Future<void> noteChatTyping() => _api.noteChatTyping();

  /// A delivered/read receipt tag in the chat beacon for 10 s: the fast path to the sender (spec §5.22).
  static Future<void> setChatReceipt(Uint8List tag) => _api.setChatReceipt(tag);

  /// Tells the core the server's clock (epoch ms from an HTTP `Date` header).
  static Future<void> setServerTime(int serverMs) =>
      _api.setServerTime(serverMs);

  /// ISO 3166-1 alpha-2 country of the current network (or SIM), upper case; null when unknown.
  static Future<String?> getNetworkCountryIso() => _api.getNetworkCountryIso();

  static Future<void> setShakeSos(bool enabled) => _api.setShakeSos(enabled);

  static Future<bool> getShakeSos() => _api.getShakeSos();

  /// Developer switches; Act offline takes effect natively at once (reach goes offline).
  static Future<void> setDevFlags(DevFlags flags) => _api.setDevFlags(flags);

  static Future<DevFlags> getDevFlags() => _api.getDevFlags();

  /// The native reach state (spec §5.1); changes also arrive as [CoreEventType.reach] events.
  static Future<ReachState> getReach() => _api.getReach();

  /// Status, score, estimate, mesh and log events from the native side (broadcast).
  static Stream<CoreEvent> get events => _events ??= coreEvents();
}
