import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/mesh/mesh_text.dart';

MeshSos _sos({
  bool own = false,
  MeshSessionState state = MeshSessionState.active,
  String? name,
  int? rssi,
  double? lat,
  double? lon,
  int? kind,
}) =>
    MeshSos(
      sid: '0a1b2c3d',
      own: own,
      state: state,
      hop: 1,
      rssi: rssi,
      name: name,
      lat: lat,
      lon: lon,
      kind: kind,
      sentAtMs: 0,
      lastHeardMs: 0,
      relaying: true,
    );

void main() {
  test('strangers stay anonymous, with a rough distance from signal strength', () {
    expect(MeshText.headline(_sos(rssi: -60)), 'Someone nearby needs help');
    expect(MeshText.where(_sos(rssi: -60), null), 'Within about 10 m');
    expect(MeshText.where(_sos(rssi: -80), null), 'Within about 30 m');
    expect(MeshText.where(_sos(rssi: -95), null), 'Nearby');
    expect(MeshText.where(_sos(), null), 'Nearby');
  });

  test('group members are named, with what happened and how far away they are', () {
    final s = _sos(name: 'Asha', kind: 1, lat: 18.5204, lon: 73.8567, rssi: -95);
    expect(MeshText.headline(s), 'Asha needs help');
    expect(MeshText.kind(s.kind), 'Medical emergency');
    expect(MeshText.where(s, (lat: 18.5204, lon: 73.8600)), '350 m away');
    expect(MeshText.where(s, (lat: 18.5204, lon: 73.8800)), '2.5 km away');
    expect(MeshText.where(s, null), 'Nearby', reason: 'without our own position, fall back to signal strength');
  });

  test('cancelled and own sessions say so', () {
    expect(MeshText.headline(_sos(state: MeshSessionState.cancelled)), 'Help no longer needed');
    expect(MeshText.headline(_sos(state: MeshSessionState.cancelAcked, name: 'Asha')), 'Asha is safe');
    expect(MeshText.headline(_sos(own: true)), 'Your SOS');
    expect(MeshText.headline(_sos(own: true, state: MeshSessionState.cancelled)), 'Your SOS, cancelled');
  });

  test('the status line says whether Saarthi has heard of it', () {
    expect(MeshText.status(_sos()), 'Not reached Saarthi yet. Phones nearby are passing it on.');
    expect(MeshText.status(_sos(state: MeshSessionState.acked)), 'Saarthi has the alert. Authorities are told.');
    expect(MeshText.status(_sos(state: MeshSessionState.cancelled)), 'Cancelled. Passing on that help is no longer needed.');
    expect(MeshText.status(_sos(state: MeshSessionState.cancelAcked)), 'Cancelled.');
  });

  test('unknown kinds read as an emergency', () {
    expect(MeshText.kind(null), 'Emergency');
    expect(MeshText.kind(15), 'Emergency');
    expect(MeshText.kind(5), 'Fire');
  });
}
