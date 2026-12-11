import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:saarthi_core/saarthi_core.dart';

import '../../services/api_service.dart';
import '../chat/chat_service.dart';
import '../groups/group_repository.dart';

/// This phone's mesh identity and the group members whose SOS it can read.
typedef MeshKeys = ({MeshIdentityKeys identity, List<MeshPeerKeys> peers});

/// Keys from `GET /mesh/identity` and `GET /mesh/peers`. A member in several groups is listed
/// once; a member whose key does not decode is skipped (their SOS stays anonymous).
MeshKeys meshKeysFrom(Map<String, Object?> identity, Map<String, Object?> peers) {
  final own = MeshIdentityKeys(
    meshId: (identity['mesh_id']! as num).toInt(),
    meshKey: base64.decode(identity['mesh_key']! as String),
    releaseKey: base64.decode(identity['release_key']! as String),
  );
  final byId = <int, MeshPeerKeys>{};
  for (final group in ((peers['groups'] as List?) ?? const []).cast<Map<String, Object?>>()) {
    for (final m in ((group['members'] as List?) ?? const []).cast<Map<String, Object?>>()) {
      final meshId = (m['mesh_id'] as num?)?.toInt();
      if (meshId == null || byId.containsKey(meshId)) continue;
      try {
        byId[meshId] = MeshPeerKeys(
          meshId: meshId,
          meshKey: base64.decode(m['mesh_key']! as String),
          touristId: '${m['tourist_id']}',
          name: (m['name'] as String?) ?? 'Group member',
        );
      } on FormatException {
        debugPrint('[mesh] skipped member $meshId: bad key');
      }
    }
  }
  return (identity: own, peers: byId.values.toList());
}

/// Keeps the native mesh's keys current: on sign-in, at app start and when the user's groups
/// change. A failed fetch leaves the keys the phone already has, so the mesh works offline.
class MeshKeysSync {
    MeshKeysSync({
    required this._client,
    required this._baseUrl,
    required this._headers,
    required this._apply,
    this._onFetched,
    this._hiddenGroups,
  });

  final http.Client _client;
  final String Function() _baseUrl;
  final Future<Map<String, String>> Function() _headers;
  final Future<void> Function(MeshIdentityKeys? identity, List<MeshPeerKeys> peers) _apply;

  /// Also given the raw responses (chat keys come from the same data).
  final Future<void> Function(Map<String, Object?> identity, Map<String, Object?> peers)? _onFetched;
  final Future<Set<String>> Function()? _hiddenGroups;

  static final instance = MeshKeysSync(
    client: http.Client(),
    baseUrl: () => ApiService().baseUrl,
    headers: () => ApiService().getHeaders(includeAuth: true),
    apply: SaarthiCore.setMeshPeers,
    onFetched: (identity, peers) => ChatService.instance.onKeys(identity, peers),
    hiddenGroups: () => GroupRepository.instance.hiddenIds(),
  );

  Future<bool>? _running;
  DateTime? _lastSynced;

  /// On app resume: a sync unless one succeeded in the last [every]. Keys changed while the app was in the
  /// background (a member reinstalled, a group changed) reach this phone before the next offline chat needs them.
  Future<bool> syncIfStale({Duration every = const Duration(minutes: 2)}) {
    final last = _lastSynced;
    if (last != null && DateTime.now().difference(last) < every) return Future.value(true);
    return sync();
  }

  /// Fetches and stores the keys. False (keys unchanged) when the server cannot be reached.
  /// A call during a sync joins it.
  Future<bool> sync() => _running ??= _sync().whenComplete(() => _running = null);

  Future<bool> _sync() async {
    try {
      final headers = await _headers();
      final base = _baseUrl();
      final [identity, peers] = await Future.wait([
        _client.get(Uri.parse('$base/mesh/identity'), headers: headers),
        _client.get(Uri.parse('$base/mesh/peers'), headers: headers),
      ]).timeout(const Duration(seconds: 20));
      if (identity.statusCode != 200 || peers.statusCode != 200) {
        debugPrint('[mesh] keys not synced: ${identity.statusCode}/${peers.statusCode}');
        return false;
      }
      final identityJson = (jsonDecode(identity.body) as Map).cast<String, Object?>();
      final peersJson = (jsonDecode(peers.body) as Map).cast<String, Object?>();
            final hidden = await _hiddenGroups?.call() ?? <String>{};
      if (hidden.isNotEmpty) {
        peersJson['groups'] = [
          for (final g in ((peersJson['groups'] as List?) ?? const []).cast<Map<String, Object?>>())
            if (!hidden.contains(g['group_id'])) g,
        ];
      }
      final keys = meshKeysFrom(identityJson, peersJson);
      await _apply(keys.identity, keys.peers);
      await _onFetched?.call(identityJson, peersJson);
      debugPrint('[mesh] keys synced: id ${keys.identity.meshId}, ${keys.peers.length} group members');
      _lastSynced = DateTime.now();
      return true;
    } catch (e) {
      debugPrint('[mesh] keys not synced: $e');
      return false;
    }
  }

  /// Sign-out: the phone forgets its mesh keys and the group members.
  Future<void> clear() => _apply(null, const []);
    /// Applies already-fetched answers (the cache with a group removed) without asking the server.
  Future<void> applyRaw(Map<String, Object?> identity, Map<String, Object?> peers) async {
    final keys = meshKeysFrom(identity, peers);
    await _apply(keys.identity, keys.peers);
  }
}
