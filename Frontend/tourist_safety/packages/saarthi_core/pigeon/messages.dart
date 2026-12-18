import 'package:pigeon/pigeon.dart';

// The Dart <-> Kotlin contract of saarthi_core. After editing, regenerate with
//   dart run pigeon --input pigeon/messages.dart
// (from packages/saarthi_core).

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'saarthi_core',
    dartOut: 'lib/src/messages.g.dart',
    kotlinOut: 'android/src/main/kotlin/com/example/saarthi_core/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.example.saarthi_core'),
  ),
)

/// Battery/precision trade-off chosen in Settings > Safety & tracking.
enum TrackingMode { batterySaver, balanced, precise }

/// Screens [SaarthiCoreHostApi.openSystemSettings] can open.
enum SystemSetting { appDetails, batteryOptimization, notifications, location, bluetooth, autostart }

enum ScoreSource { online, offline }

enum EstimateSource { cell, network, gps }

/// [beaconTag]: a 4-byte tag heard in a chat beacon (spec §5.21 typing; presence later), with its RSSI.
enum CoreEventType { status, score, estimate, log, mesh, chatInbox, reach, beaconTag, liveShare }

/// Whether the Saarthi server is reachable (spec §5.1). Bluetooth carries items only when [offline].
enum ReachState { online, offline }

/// D3 lifecycle of an SOS on the mesh, in order.
enum MeshSessionState { active, acked, cancelled, cancelAcked }

/// What the native side needs to call the server without the Flutter engine.
class CoreConfig {
  CoreConfig({required this.baseUrl, required this.authToken, required this.userId});

  String baseUrl;
  String authToken;
  String userId;
}

class GuardianStatus {
  GuardianStatus({
    required this.enabled,
    required this.running,
    required this.scannerEnabled,
    required this.scannerActive,
    this.lastScoreAtMs,
    this.blockedReason,
  });

  /// The user wants the guardian on (persists across reboots).
  bool enabled;

  /// The foreground service is running right now.
  bool running;
  bool scannerEnabled;
  bool scannerActive;
  int? lastScoreAtMs;

  /// Why the guardian cannot run (e.g. a missing permission), if it cannot.
  String? blockedReason;
}

class SafetyScoreSnapshot {
  SafetyScoreSnapshot({
    required this.score,
    required this.risk,
    required this.updatedAtMs,
    required this.source,
    required this.lat,
    required this.lon,
    this.accuracyM,
    required this.reasons,
    this.areaName,
  });

  int score;
  String risk;
  int updatedAtMs;
  ScoreSource source;
  double lat;
  double lon;
  double? accuracyM;

  /// Up to five short reasons behind the score.
  List<String> reasons;
  String? areaName;
}

class DeviceStats {
  DeviceStats({
    required this.totalRamBytes,
    required this.availRamBytes,
    required this.totalStorageBytes,
    required this.freeStorageBytes,
    required this.batteryPercent,
    required this.charging,
    required this.powerSave,
    required this.dataSaver,
    required this.sdkInt,
    required this.manufacturer,
    required this.model,
    this.socModel,
    required this.bleSupported,
    required this.bleExtendedAdvertising,
    required this.bleCodedPhy,
    required this.bleMaxAdvertisingDataLength,
  });

  int totalRamBytes;
  int availRamBytes;
  int totalStorageBytes;
  int freeStorageBytes;
  int batteryPercent;
  bool charging;
  bool powerSave;

  /// Data Saver is on and restricts Saarthi: large downloads wait for Wi-Fi.
  bool dataSaver;
  int sdkInt;
  String manufacturer;
  String model;
  String? socModel;
  bool bleSupported;
  bool bleExtendedAdvertising;
  bool bleCodedPhy;
  int bleMaxAdvertisingDataLength;
}

class LocationEstimate {
  LocationEstimate({
    required this.lat,
    required this.lon,
    required this.accuracyM,
    required this.source,
    required this.atMs,
  });

  double lat;
  double lon;
  double accuracyM;
  EstimateSource source;
  int atMs;
}

/// A place on the user's itinerary: its cell pack is fetched ahead of the trip (order: day/stop order).
class TripPlace {
  TripPlace({required this.name, required this.lat, required this.lon, required this.order});

  String name;
  double lat;
  double lon;
  int order;
}

/// What the always-on notification says about the trip between [fromMs] and [untilMs]: the next step ("next"),
/// one under way ("now"), or the place Saarthi is guiding at ("guide"). [route] is an app path without the
/// slash (`trip`, `tour/842`).
class TripLine {
  TripLine({required this.kind, required this.text, required this.route, required this.fromMs, required this.untilMs});

  String kind;
  String text;
  String route;
  int fromMs;
  int untilMs;
}

class TrackingPrefs {
  TrackingPrefs({required this.mode, required this.distanceMultiplier, required this.stalenessMultiplier});

  TrackingMode mode;

  /// Battery saver 2.0, Balanced 1.0, Precise 0.5 (advanced sliders may override).
  double distanceMultiplier;
  double stalenessMultiplier;
}

/// Zone alerts while Saarthi is closed (Android geofences): what is set up and what is missing.
class ZoneFenceStatus {
  ZoneFenceStatus({
    required this.enabled,
    required this.permitted,
    required this.count,
    this.refreshedAtMs,
    this.problem,
    this.tips,
    this.tipsCount,
  });

  bool enabled;

  /// Precise location, "Allow all the time": Android watches areas for an app only with it.
  bool permitted;

  /// Areas Android is watching now (the refresh circle not counted).
  int count;
  int? refreshedAtMs;

  /// Why the last refresh did not work, in words for the screen; null when it did.
  String? problem;

  /// Travel tips are on (arrival briefs and place tips).
  bool? tips;

  /// Arrival and place areas watched for tips.
  int? tipsCount;
}

class DangerZone {
  DangerZone({required this.id, required this.lat, required this.lon, required this.radiusM, required this.severity});

  String id;
  double lat;
  double lon;
  double radiusM;

  /// 0..1
  double severity;
}

/// This phone's mesh keys (from `GET /mesh/identity`).
class MeshIdentityKeys {
  MeshIdentityKeys({required this.meshId, required this.meshKey, required this.releaseKey});

  int meshId;
  Uint8List meshKey;
  Uint8List releaseKey;
}

/// A group member whose SOS this phone can read (from `GET /mesh/peers`).
class MeshPeerKeys {
  MeshPeerKeys({required this.meshId, required this.meshKey, required this.touristId, required this.name});

  int meshId;
  Uint8List meshKey;
  String touristId;
  String name;
}

/// An SOS this phone carries. Strangers' SOS cannot be read: no name, place, kind or battery.
class MeshSos {
  MeshSos({
    required this.sid,
    required this.own,
    required this.state,
    required this.hop,
    this.rssi,
    this.touristId,
    this.name,
    this.lat,
    this.lon,
    this.kind,
    this.batteryPct,
    required this.sentAtMs,
    required this.lastHeardMs,
    required this.relaying,
  });

  /// 8 hex characters.
  String sid;
  bool own;
  MeshSessionState state;
  int hop;
  int? rssi;
  String? touristId;
  String? name;
  double? lat;
  double? lon;

  /// 0 general, 1 medical, 2 accident, 3 harassment, 4 lost, 5 fire, 6 disaster.
  int? kind;
  int? batteryPct;

  /// When the sender last updated it (minute precision).
  int sentAtMs;
  int lastHeardMs;

  /// False once the user stopped relaying a cancelled SOS.
  bool relaying;
}

class MeshInfo {
  MeshInfo({
    required this.hasIdentity,
    required this.scanning,
    required this.sessions,
    required this.bluetoothOn,
    required this.bleSupported,
    required this.scanPermitted,
    required this.advertisePermitted,
    required this.advertising,
    required this.advertiseFailed,
    required this.serviceRunning,
    this.blockedReason,
    this.slots,
    this.dutyItems,
  });

  /// The last 8 advertising-slot owners picked by the airtime scheduler (newest last), for the debug radio overlay.
  List<String?>? slots;

  /// Chat items this phone is carrying actively (on duty) right now.
  int? dutyItems;

  /// Keys are synced: this phone can send an SOS over the mesh.
  bool hasIdentity;
  bool scanning;

  /// Own first, then group members, then the newest.
  List<MeshSos> sessions;

  /// The Bluetooth adapter is on (read live; a native receiver publishes every change).
  bool bluetoothOn;

  /// The phone has Bluetooth LE.
  bool bleSupported;

  /// The scan permission is granted (Nearby devices on Android 12+, location below).
  bool scanPermitted;

  /// The advertise permission is granted (always true below Android 12).
  bool advertisePermitted;

  /// At least one advertising set is really on the air (started, not merely requested).
  bool advertising;

  /// Every advertising set we tried failed and nothing is on the air.
  bool advertiseFailed;

  /// The guardian foreground service (which runs the radios) is running.
  bool serviceRunning;

  /// Why the service could not start (a missing permission, a refused background start), if so.
  String? blockedReason;
}

/// A chat envelope fetched from a phone nearby, for Dart to open.
class ChatEnvelope {
  ChatEnvelope({
    required this.envelope,
    required this.hint,
    required this.receivedAtMs,
    required this.itemId,
    required this.fragIndex,
    required this.fragCount,
    required this.doneCommit,
  });

  Uint8List envelope;

  /// The conversation hint it was listed under.
  Uint8List hint;
  int receivedAtMs;

  /// The logical item (8 bytes) the envelope belongs to; empty from a phone on the older protocol.
  Uint8List itemId;
  int fragIndex;
  int fragCount;

  /// The commitment the sender attached (empty when the item cannot be ended with a DONE).
  Uint8List doneCommit;
}

/// How an item is carried (chat v3): who it is for, how it ends, how it is split.
class ChatItemMeta {
  ChatItemMeta({
    required this.tag,
    required this.itemId,
    required this.doneCommit,
    required this.ttlSeconds,
    required this.hops,
    required this.budget,
    required this.kind,
    required this.fragIndex,
    required this.fragCount,
  });

  /// The conversation hint (4 bytes).
  Uint8List tag;
  Uint8List itemId;
  Uint8List doneCommit;
  int ttlSeconds;
  int hops;

  /// Copies a courier may carry onward.
  int budget;
  int kind;
  int fragIndex;
  int fragCount;
}

/// Whether Dart still wants an item carried actively (in the beacon) or leaves it passive.
class ChatDuty {
  ChatDuty({required this.itemId, required this.active});

  Uint8List itemId;
  bool active;
}

/// One event from the native core; exactly the field matching [type] is set
/// (chatInbox carries nothing: call drainChatInbox).
/// Developer switches (Settings > Developer). Persisted natively so the guardian honours them without Dart.
class DevFlags {
  DevFlags({
    required this.actOffline,
    required this.courierMode,
    required this.connectionlessOnly,
    required this.radioOverlay,
  });

  /// Behave as if there were no internet: Reach is offline everywhere and backend calls are refused.
  bool actOffline;

  /// Any Saarthi phone may carry sealed chat items (spray-and-wait), not only conversation members.
  bool courierMode;

  /// Small items go only by connectionless extended adverts (no GATT connections).
  bool connectionlessOnly;

  /// Show the radio overlay (slots, items, have-sets) in debug builds.
  bool radioOverlay;
}

class CoreEvent {
  CoreEvent({
    required this.type,
    this.status,
    this.score,
    this.estimate,
    this.message,
    this.mesh,
    this.reach,
    this.tag,
    this.rssi,
  });

  CoreEventType type;
  GuardianStatus? status;
  SafetyScoreSnapshot? score;
  LocationEstimate? estimate;
  String? message;
  MeshInfo? mesh;
  ReachState? reach;

  /// [CoreEventType.beaconTag]: the tag and the signal strength it was heard at.
  Uint8List? tag;
  int? rssi;
}

/// Live location sharing run by the core service, so it survives the app being swiped away (spec §5.7).
class LiveShareSpec {
  LiveShareSpec({required this.sessionId, required this.label, required this.endsAtMs, required this.intervalMs});

  String sessionId;

  /// Who sees it, as the notification says it: "Trek group".
  String label;
  int endsAtMs;
  int intervalMs;
}

@HostApi()
abstract class SaarthiCoreHostApi {
  void configure(CoreConfig config);

  void startGuardian(bool scanner);

  void stopGuardian();

  /// Starts (or replaces) live sharing; the service uploads fixes itself. Events: `liveShare` with
  /// message "sent", "failed" or "ended", and each fix as an `estimate` with source gps.
  void startLiveShare(LiveShareSpec spec);

  void stopLiveShare();

  /// The share the core is running, if any (after the app was closed).
  LiveShareSpec? liveShare();

  void wipeUserData();

  void setScannerEnabled(bool enabled);

  GuardianStatus getStatus();

  SafetyScoreSnapshot? getScore();

  @async
  SafetyScoreSnapshot? refreshScore();

  DeviceStats getDeviceStats();

  LocationEstimate? getLastEstimate();

  void setTrackingPrefs(TrackingPrefs prefs);

  /// The itinerary's places, replaced whole after every itinerary change.
  void setTripPlaces(List<TripPlace> places);

  /// The trip's lines for the always-on notification, replaced whole: the first whose time has come is shown, so
  /// the notification moves to the next step by itself while the app is closed. Empty clears them.
  void setTripLines(List<TripLine> lines);

  /// The tracking preferences in use (Balanced with 1.0 multipliers until set).
  TrackingPrefs getTrackingPrefs();

  void setDangerZones(List<DangerZone> zones);

  /// Zone alerts while Saarthi is closed: turns the Android geofences on or off; when on, the set is chosen again
  /// in the background (the status returned is the one before that).
  ZoneFenceStatus setZoneFences(bool enabled);

  ZoneFenceStatus getZoneFenceStatus();

  /// Travel tips while Saarthi is closed: the arrival brief on reaching the next trip city, and a short tip after a
  /// stay at a known sight (quiet, at most 3 a day).
  ZoneFenceStatus setFenceTips(bool enabled);

  /// Returns false when the screen could not be opened on this device.
  bool openSystemSettings(SystemSetting setting);

  /// Whether the phone's Location switch is on.
  bool isLocationOn();

  /// Turns Location on from inside the app: the system's one-tap dialog, never the Settings screen.
  /// True when Location is on afterwards.
  @async
  bool requestLocationOn();

  /// Stores this phone's mesh keys (null: signed out) and the group members it can read.
  void setMeshPeers(MeshIdentityKeys? identity, List<MeshPeerKeys> peers);

  /// Starts (or refreshes) this phone's SOS on the mesh and returns its sid.
  /// Throws when the mesh keys are not synced yet.
  String triggerSos(int kind, double lat, double lon, int batteryPct);

  /// New position for the running SOS; false when none is running.
  bool updateSosLocation(double lat, double lon, int batteryPct);

  /// Cancels the running SOS (spreads the proof that it is over); false when none is running.
  bool cancelSos();

  MeshInfo getMeshState();

  /// Takes a cancelled SOS off the air.
  void stopRelaying(String sid);

  /// The mesh screen is open: scan at full speed until it closes.
  void setMeshScreenVisible(bool visible);

  /// Plays a vibration waveform once (timings in ms, amplitudes 0..255; equal lengths).
  void vibrateWaveform(List<int> timingsMs, List<int> amplitudes);

  void stopVibration();

  /// Serves an encrypted chat envelope to phones nearby for [ttlSeconds] (at most 24 h); receivers pass it on
  /// while [hops] allow. Returns its mailbox id (hex). Throws 'radio-unavailable' when Bluetooth chat cannot run.
  String queueChatEnvelope(Uint8List envelope, Uint8List hint, int ttlSeconds, int hops);

  /// Chat v3: like [queueChatEnvelope] with the item's metadata. Same errors.
  String queueChatItem(Uint8List envelope, ChatItemMeta meta);

  /// Marks items active (worth a beacon) or passive (served only to a phone that asks).
  void setChatDuty(List<ChatDuty> duties);

  /// The receiver of [itemId] has it: reveal [secret] so every holder drops the item and spreads the news.
  void publishDone(Uint8List itemId, Uint8List secret);

  /// Takes items off the air (acknowledged, delivered, cancelled).
  void cancelChatEnvelopes(List<String> ids);

  /// This phone is offline and in conversations: keep the radio on (a Bluetooth-only service).
  void setChatListening(bool active);

  /// Envelopes fetched from phones nearby since the last call.
  List<ChatEnvelope> drainChatInbox();

  /// Hints of this phone's conversations (today and tomorrow): beacons naming one are fetched from.
  void setChatHints(List<Uint8List> hints);

  /// Puts this phone's 4-byte "typing" tag in the chat beacon (null takes it off). It drops by itself 6 s after the
  /// last call, so Dart refreshes it while the user types (spec §5.21).
  void setChatTyping(Uint8List? tag);

  /// This phone's presence tags (one per group, spec §5.22), shown in turn in the chat beacon while offline with
  /// group proximity on; an empty list takes them off. Heard presence tags arrive as [CoreEventType.beaconTag].
  void setPresenceTags(List<Uint8List> tags);

  /// A chat or the chat list is on screen: while chat needs the radio, scan and announce at low latency (spec §5.22).
  void setChatOnScreen(bool visible);

  /// Someone in one of this phone's conversations is typing nearby: their message is seconds away, so the radio
  /// listens at full rate for a short while (and faster than idle for half an hour).
  void noteChatTyping();

  /// A 4-byte delivered/read receipt tag in the chat beacon for 10 s (a newer one replaces it): the sender's phone
  /// hears it without a connection (spec §5.22). The mailbox ack still goes.
  void setChatReceipt(Uint8List tag);

  /// The server's clock (epoch ms, from an HTTP Date header). SOS timestamps use it when the
  /// phone's own clock is wrong, so other phones do not ignore the frames.
  void setServerTime(int serverMs);

  /// Country of the network the phone is on (ISO 3166-1 alpha-2, upper case), else the SIM's; null if unknown.
  String? getNetworkCountryIso();

  /// Shake the phone hard to start an SOS (a 10 second countdown with Cancel first). Off by default.
  void setShakeSos(bool enabled);

  bool getShakeSos();

  /// Developer switches; [DevFlags.actOffline] takes effect at once (Reach goes offline).
  void setDevFlags(DevFlags flags);

  DevFlags getDevFlags();

  /// The native reach state (spec §5.1).
  ReachState getReach();
}

@EventChannelApi()
abstract class SaarthiCoreEventApi {
  CoreEvent coreEvents();
}
