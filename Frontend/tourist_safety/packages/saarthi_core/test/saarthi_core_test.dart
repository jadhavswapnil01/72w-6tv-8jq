import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:saarthi_core/src/messages.g.dart' show SaarthiCoreHostApi;

class FakeHost extends SaarthiCoreHostApi {
  CoreConfig? config;
  bool? scanner;
  bool? scannerEnabled;
  bool stopped = false;
  TrackingPrefs? prefs;
  List<DangerZone?>? zones;
  SystemSetting? opened;
  SafetyScoreSnapshot? score;
  bool refreshed = false;
  MeshIdentityKeys? identity;
  List<MeshPeerKeys?>? peers;
  bool meshReady = true;
  List<Object>? triggered;
  String? stoppedRelaying;
  bool? screenVisible;

  @override
  Future<void> configure(CoreConfig config) async => this.config = config;

  @override
  Future<void> startGuardian(bool scanner) async => this.scanner = scanner;

  @override
  Future<void> stopGuardian() async => stopped = true;

  @override
  Future<void> setScannerEnabled(bool enabled) async => scannerEnabled = enabled;

  @override
  Future<GuardianStatus> getStatus() async => GuardianStatus(
        enabled: true,
        running: false,
        scannerEnabled: true,
        scannerActive: false,
        blockedReason: 'location permission missing',
      );

  @override
  Future<SafetyScoreSnapshot?> getScore() async => score;

  @override
  Future<SafetyScoreSnapshot?> refreshScore() async {
    refreshed = true;
    return score;
  }

  @override
  Future<DeviceStats> getDeviceStats() async => DeviceStats(
        totalRamBytes: 6 << 30,
        availRamBytes: 2 << 30,
        totalStorageBytes: 128 << 30,
        freeStorageBytes: 40 << 30,
        batteryPercent: 64,
        charging: true,
        powerSave: false,
        dataSaver: false,
        sdkInt: 31,
        manufacturer: 'Xiaomi',
        model: 'M2007J20CI',
        socModel: 'SM7150',
        bleSupported: true,
        bleExtendedAdvertising: true,
        bleCodedPhy: false,
        bleMaxAdvertisingDataLength: 1650,
      );

  @override
  Future<LocationEstimate?> getLastEstimate() async => null;

  @override
  Future<void> setTrackingPrefs(TrackingPrefs prefs) async => this.prefs = prefs;

  @override
  Future<void> setDangerZones(List<DangerZone> zones) async => this.zones = zones;

  @override
  Future<bool> openSystemSettings(SystemSetting setting) async {
    opened = setting;
    return setting != SystemSetting.autostart;
  }

  @override
  Future<void> setMeshPeers(MeshIdentityKeys? identity, List<MeshPeerKeys> peers) async {
    this.identity = identity;
    this.peers = peers;
  }

  @override
  Future<String> triggerSos(int kind, double lat, double lon, int batteryPct) async {
    if (!meshReady) throw PlatformException(code: 'no-mesh-keys', message: 'not set up');
    triggered = [kind, lat, lon, batteryPct];
    return '0a1b2c3d';
  }

  @override
  Future<bool> updateSosLocation(double lat, double lon, int batteryPct) async => triggered != null;

  @override
  Future<bool> cancelSos() async => triggered != null;

  @override
  Future<MeshInfo> getMeshState() async => MeshInfo(
        hasIdentity: meshReady,
        scanning: true,
        bluetoothOn: true,
        bleSupported: true,
        scanPermitted: true,
        advertisePermitted: true,
        advertising: true,
        advertiseFailed: false,
        serviceRunning: true,
        sessions: [
          MeshSos(sid: '0a1b2c3d', own: false, state: MeshSessionState.active, hop: 2, rssi: -70, sentAtMs: 1, lastHeardMs: 2, relaying: true),
        ],
      );

  @override
  Future<void> stopRelaying(String sid) async => stoppedRelaying = sid;

  @override
  Future<void> setMeshScreenVisible(bool visible) async => screenVisible = visible;

  @override
  Future<void> setServerTime(int serverMs) async {}

  @override
  Future<String?> getNetworkCountryIso() async => 'IN';

  @override
  Future<void> setShakeSos(bool enabled) async {}

  @override
  Future<bool> getShakeSos() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeHost host;

  setUp(() {
    host = FakeHost();
    SaarthiCore.hostApi = host;
  });

  test('models survive the Pigeon codec (encode -> decode)', () {
    final s = SafetyScoreSnapshot(
      score: 62,
      risk: 'MEDIUM',
      updatedAtMs: 1764720000000,
      source: ScoreSource.online,
      lat: 18.52,
      lon: 73.85,
      reasons: ['Crowded market', 'Evening'],
    );
    final back = SafetyScoreSnapshot.decode(s.encode());
    expect(back.score, 62);
    expect(back.source, ScoreSource.online);
    expect(back.accuracyM, isNull);
    expect(back.reasons, ['Crowded market', 'Evening']);

    final e = CoreEvent(type: CoreEventType.score, score: s);
    final eBack = CoreEvent.decode(e.encode());
    expect(eBack.type, CoreEventType.score);
    expect(eBack.score!.risk, 'MEDIUM');
    expect(eBack.status, isNull);
  });

  test('configure sends the server config to the native side', () async {
    await SaarthiCore.configure(CoreConfig(baseUrl: 'https://h/api', authToken: 'tok', userId: 'DTID-1'));
    expect(host.config!.baseUrl, 'https://h/api');
    expect(host.config!.authToken, 'tok');
    expect(host.config!.userId, 'DTID-1');
  });

  test('startGuardian turns the scanner on unless told otherwise', () async {
    await SaarthiCore.startGuardian();
    expect(host.scanner, isTrue);
    await SaarthiCore.startGuardian(scanner: false);
    expect(host.scanner, isFalse);
    await SaarthiCore.stopGuardian();
    expect(host.stopped, isTrue);
    await SaarthiCore.setScannerEnabled(false);
    expect(host.scannerEnabled, isFalse);
  });

  test('status, including why the guardian cannot run', () async {
    final s = await SaarthiCore.getStatus();
    expect(s.enabled, isTrue);
    expect(s.running, isFalse);
    expect(s.blockedReason, 'location permission missing');
  });

  test('getScore is null before the first score', () async {
    expect(await SaarthiCore.getScore(), isNull);
  });

  test('a score snapshot keeps every field across the channel', () async {
    host.score = SafetyScoreSnapshot(
      score: 47,
      risk: 'HIGH',
      updatedAtMs: 1764720000000,
      source: ScoreSource.offline,
      lat: 18.5204,
      lon: 73.8567,
      accuracyM: 850,
      reasons: ['Inside a reported danger zone', 'Night time'],
      areaName: 'Pune',
    );
    final s = (await SaarthiCore.refreshScore())!;
    expect(host.refreshed, isTrue);
    expect(s.score, 47);
    expect(s.source, ScoreSource.offline);
    expect(s.lat, closeTo(18.5204, 1e-9));
    expect(s.reasons, ['Inside a reported danger zone', 'Night time']);
    expect(s.areaName, 'Pune');
  });

  test('device stats decode', () async {
    final d = await SaarthiCore.getDeviceStats();
    expect(d.totalRamBytes, 6 << 30);
    expect(d.bleMaxAdvertisingDataLength, 1650);
    expect(d.socModel, 'SM7150');
  });

  test('tracking prefs for each mode use the spec multipliers', () async {
    expect(trackingPrefsFor(TrackingMode.batterySaver).distanceMultiplier, 2.0);
    expect(trackingPrefsFor(TrackingMode.balanced).distanceMultiplier, 1.0);
    expect(trackingPrefsFor(TrackingMode.precise).distanceMultiplier, 0.5);
    await SaarthiCore.setTrackingPrefs(trackingPrefsFor(TrackingMode.precise));
    expect(host.prefs!.mode, TrackingMode.precise);
    expect(host.prefs!.stalenessMultiplier, 0.5);
  });

  test('danger zones are sent as a list', () async {
    await SaarthiCore.setDangerZones([
      DangerZone(id: 'g1', lat: 18.5, lon: 73.8, radiusM: 300, severity: 0.8),
      DangerZone(id: 'g2', lat: 18.6, lon: 73.9, radiusM: 120, severity: 0.3),
    ]);
    expect(host.zones!.map((z) => z!.id), ['g1', 'g2']);
    expect(host.zones!.first!.severity, 0.8);
  });

  group('mesh', () {
    test('keys go to the native side as they are', () async {
      await SaarthiCore.setMeshPeers(
        MeshIdentityKeys(meshId: 4097, meshKey: Uint8List(16), releaseKey: Uint8List(32)),
        [MeshPeerKeys(meshId: 12, meshKey: Uint8List(16), touristId: 'T-1', name: 'Asha')],
      );
      expect(host.identity!.meshId, 4097);
      expect(host.peers!.single!.name, 'Asha');
      await SaarthiCore.setMeshPeers(null, const []);
      expect(host.identity, isNull);
    });

    test('an SOS goes out with its kind as the wire code', () async {
      final sid = await SaarthiCore.triggerSos(SosKind.medical, lat: 18.52, lon: 73.85, batteryPct: 40);
      expect(sid, '0a1b2c3d');
      expect(host.triggered, [1, 18.52, 73.85, 40]);
      expect(await SaarthiCore.updateSosLocation(lat: 18.53, lon: 73.86, batteryPct: 39), isTrue);
      expect(await SaarthiCore.cancelSos(), isTrue);
    });

    test('an SOS before the keys are synced fails with a clear reason', () async {
      host.meshReady = false;
      expect(
        () => SaarthiCore.triggerSos(SosKind.general, lat: 0, lon: 0, batteryPct: 50),
        throwsA(isA<MeshNotReadyException>()),
      );
    });

    test('kinds use the D3 codes 0 to 6', () {
      expect(SosKind.values.map((k) => k.code), [0, 1, 2, 3, 4, 5, 6]);
      expect(SosKind.fromCode(5), SosKind.fire);
      expect(SosKind.fromCode(99), SosKind.general);
      expect(SosKind.values.map((k) => k.label), ['Emergency', 'Medical emergency', 'Accident', 'Harassment', 'Lost', 'Fire', 'Disaster']);
    });

    test('state, relaying and the screen hint pass through', () async {
      final info = await SaarthiCore.getMeshState();
      expect(info.sessions.single.rssi, -70);
      expect(info.sessions.single.name, isNull);
      await SaarthiCore.stopRelaying('0a1b2c3d');
      expect(host.stoppedRelaying, '0a1b2c3d');
      await SaarthiCore.setMeshScreenVisible(true);
      expect(host.screenVisible, isTrue);
    });

    test('a mesh event survives the codec', () {
      final e = CoreEvent(
        type: CoreEventType.mesh,
        mesh: MeshInfo(
          hasIdentity: true,
          scanning: false,
          bluetoothOn: true,
          bleSupported: true,
          scanPermitted: true,
          advertisePermitted: true,
          advertising: true,
          advertiseFailed: false,
          serviceRunning: true,
          sessions: [
            MeshSos(sid: 'ffffffff', own: true, state: MeshSessionState.cancelAcked, hop: 0, lat: 18.5, lon: 73.8,
                kind: 1, batteryPct: 80, sentAtMs: 60000, lastHeardMs: 61000, relaying: false),
          ],
        ),
      );
      final back = CoreEvent.decode(e.encode()).mesh!.sessions.single;
      expect(back.state, MeshSessionState.cancelAcked);
      expect(back.lat, 18.5);
      expect(back.relaying, isFalse);
    });
  });

  test('openSystemSettings reports whether the screen could be opened', () async {
    expect(await SaarthiCore.openSystemSettings(SystemSetting.batteryOptimization), isTrue);
    expect(host.opened, SystemSetting.batteryOptimization);
    expect(await SaarthiCore.openSystemSettings(SystemSetting.autostart), isFalse);
  });
}
