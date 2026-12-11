// lib/features/groups/group_repository.dart
//
// NEW FILE (R1, C-GRP 3, C-DATA 1-2). The one place screens read groups from and change them through.
//
//  * Reads: the phone's copy (tombstoned groups never included), then the server's answer.
//    The server answer is RECONCILED: groups it no longer lists (left elsewhere, kicked,
//    deleted, expired away) are purged from the phone together with their members, photos,
//    chat and keys. A request already in flight is shared (Home + Groups tab = one request).
//  * Leave / delete: the group is hidden and purged on this phone at once (a tombstone keeps it
//    hidden even if the server still lists it), the server call goes through [PendingOps]
//    (retried, survives restarts), a refusal brings the group back.
//  * Settings changes: applied locally at once, sent through the same outbox.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/group_model.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../../services/pending_ops_service.dart';
import '../../services/sse_manager.dart';
import '../chat/chat_service.dart';
import '../mesh/mesh_keys_sync.dart';
import '../people/group_photos.dart';
import 'groups_loader.dart';

enum GroupExitState { synced, queued, refused }

class GroupExit {
  const GroupExit(this.state, [this.reason]);

  final GroupExitState state;
  final String? reason;
}

class GroupRepository {
  GroupRepository._();

  static final instance = GroupRepository._();

  static const kLeave = 'group.leave';
  static const kDelete = 'group.delete';
  static const kUpdate = 'group.update';

  /// A tombstone the server never confirmed is dropped after this (the group then reappears).
  static const _tombstoneTtl = Duration(days: 30);

  final DatabaseService _db = DatabaseService();
  final ApiService _api = ApiService();
  final PendingOps _ops = PendingOps.instance;

  final _changes = StreamController<void>.broadcast();
  final _notices = StreamController<String>.broadcast();

  /// Fires when the phone's groups changed (purged, left, edited). Read [cached] again.
  Stream<void> get changes => _changes.stream;

  /// Things that went wrong after the user had moved on (an offline delete the server refused).
  Stream<String> get notices => _notices.stream;

  bool _started = false;
  Timer? _debounce;
  Future<List<GroupModel>>? _fetching;

  // While a screen waits for the first answer of an operation, a refusal is returned to it
  // instead of being announced as a notice.
  final _exiting = <String>{};
  final _updating = <String>{};
  final _refusals = <String, String>{};

  void ensureStarted() {
    if (_started) return;
    _started = true;
    _ops
      ..register(kLeave, _runExit, onDropped: _exitDropped)
      ..register(kDelete, _runExit, onDropped: _exitDropped)
      ..register(kUpdate, _runUpdate, onDropped: _updateDropped)
      ..start();
    SSEManager().resyncStream.listen((_) => requestSync());
  }

  // ------------------------------------------------------------------ reading

  /// Ids hidden because the user left/deleted them (the server may still list them for a moment).
  Future<Set<String>> hiddenIds() => _db.tombstoneIds();

  bool isExiting(String groupId) => _exiting.contains(groupId);

  Future<String?> currentUserId() async => (await _db.getUserProfile())?.id;

  Future<List<GroupModel>> cached() => _db.getAllGroups();

  /// The phone's groups at once, then the server's (reconciled). See [loadGroups].
  Stream<GroupsLoad> load() {
    ensureStarted();
    return loadGroups(
      cached: cached,
      fetch: _fetchShared,
      save: _db.saveGroup,
      photoSeen: GroupPhotos.instance.seen,
      reconcile: _reconcile,
    );
  }

  /// Fetch + reconcile, errors swallowed (callers that care use [load]).
  Future<void> sync() async {
    try {
      await load().drain<void>();
    } catch (e) {
      debugPrint('[groups] sync failed: $e');
    }
  }

  /// Sync soon (server events, reconnects); bursts become one request.
  void requestSync() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1500), () => unawaited(sync()));
  }

  /// A group from the phone, or (when the phone does not know it) after one sync. Null when the
  /// user left it, it is gone, or the server cannot be reached.
  Future<GroupModel?> byId(String groupId) async {
    ensureStarted();
    if ((await hiddenIds()).contains(groupId)) return null;
    final saved = await _db.getGroupById(groupId);
    if (saved != null) return saved;
    await sync();
    return _db.getGroupById(groupId);
  }

  Future<List<GroupModel>> _fetchShared() => _fetching ??= () async {
        try {
          return [for (final j in await _api.fetchMyGroups()) GroupModel.fromJson(j)];
        } finally {
          _fetching = null;
        }
      }();

  /// Called with a successful server answer. Returns the groups to show.
  Future<List<GroupModel>> _reconcile(List<GroupModel> server) async {
    final serverIds = {for (final g in server) g.groupId};
    final now = DateTime.now().millisecondsSinceEpoch;
    final exiting = await _ops.keysOf([kLeave, kDelete]);

    // Tombstones: lifted once the server confirms the group is gone (or after a month).
    final hidden = <String>{};
    for (final t in (await _db.tombstones()).entries) {
      final waiting = exiting.contains(t.key);
      final confirmed = !waiting && !serverIds.contains(t.key);
      final stale = !waiting && now - t.value > _tombstoneTtl.inMilliseconds;
      if (confirmed || stale) {
        await _db.removeTombstone(t.key);
      } else {
        hidden.add(t.key);
      }
    }

    var visible = [for (final g in server) if (!hidden.contains(g.groupId)) g];

    // An edit still on its way keeps showing what the user saved.
    final editing = await _ops.keysOf([kUpdate]);
    if (editing.isNotEmpty) {
      visible = [
        for (final g in visible)
          if (editing.contains(g.groupId))
            await _db.getGroupById(g.groupId).then((l) => l == null ? g : g.copyWith(name: l.name, settings: l.settings))
          else
            g,
      ];
    }

    // Groups the server no longer lists: left on another phone, removed, deleted, ended.
    final gone = [for (final id in await _db.savedGroupIds()) if (!serverIds.contains(id)) id];
    for (final id in gone) {
      await _purgeLocal(id);
    }
    unawaited(ChatService.instance.pruneGroups({for (final g in visible) g.groupId}));
    if (gone.isNotEmpty) {
      _changes.add(null);
      unawaited(MeshKeysSync.instance.sync());
    }
    return visible;
  }

  // ------------------------------------------------------------------ leave / delete

  /// Leaves (members, admins who are not the owner) or deletes (owner) [group].
  /// Hidden and purged on this phone at once; the server call is retried until it goes through.
  Future<GroupExit> exit(GroupModel group, {required bool owner}) async {
    ensureStarted();
    final id = group.groupId;
    final kind = owner ? kDelete : kLeave;
    _exiting.add(id);
    try {
      await _ops.cancel(kUpdate, id);
      await _db.addTombstone(id, owner ? 'delete' : 'leave');
      await _purgeLocal(id);
      await _ops.enqueue(kind, key: id, payload: {'name': group.name});
      _changes.add(null);
      await _ops.flush().timeout(const Duration(seconds: 15), onTimeout: () {});
      final refusal = _refusals.remove(id);
      if (refusal != null) {
        await sync();
        unawaited(MeshKeysSync.instance.sync());
        return GroupExit(GroupExitState.refused, refusal);
      }
      return GroupExit(await _ops.has(kind, id) ? GroupExitState.queued : GroupExitState.synced);
    } finally {
      _exiting.remove(id);
    }
  }

  /// Takes back a leave/delete that has not reached the server yet.
  Future<void> undo(String groupId) async {
    await _ops.cancel(kLeave, groupId);
    await _ops.cancel(kDelete, groupId);
    await _db.removeTombstone(groupId);
    await sync(); // the group comes back from the server, with its chat
    unawaited(MeshKeysSync.instance.sync());
    _changes.add(null);
  }

  Future<OpResult> _runExit(PendingOp op) async {
    try {
      if (op.kind == kDelete) {
        await _api.deleteGroup(op.key);
      } else {
        await _api.leaveGroup(op.key);
      }
    } on ApiException catch (e) {
      if (e.statusCode == 404) return OpResult.done; // already gone
      rethrow;
    }
    return OpResult.done;
  }

  Future<void> _exitDropped(PendingOp op, String reason) async {
    // The server refused (not the owner, not a member any more ...): the truth comes back from it.
    await _db.removeTombstone(op.key);
    if (_exiting.contains(op.key)) {
      _refusals[op.key] = reason;
    } else {
      final verb = op.kind == kDelete ? 'delete' : 'leave';
      _notices.add('Could not $verb "${op.payload['name'] ?? 'the group'}": $reason');
      requestSync();
    }
  }

  /// Joins a group from an invite. Anything left pending for the same group is settled first, so a
  /// queued "leave" can never remove the user from the group they have just rejoined.
  Future<Map<String, dynamic>> acceptInvite(String token) async {
    ensureStarted();
    await _ops.flush();
    await sync(); // lifts tombstones the server has confirmed
    final result = await _api.acceptGroupInvite(token);
    final id = result['group_id'];
    if (id is String && id.isNotEmpty) {
      await _ops.cancel(kLeave, id);
      await _ops.cancel(kDelete, id);
      await _db.removeTombstone(id);
    }
    unawaited(sync());
    return result;
  }

  // ------------------------------------------------------------------ edits

  /// Saves a group's name/settings on the phone at once and sends them through the outbox.
  /// [error] is set when the server refused it right away (the phone's copy is restored).
  Future<({GroupModel group, bool synced, String? error})> updateGroup(
    GroupModel group, {
    String? name,
    Map<String, dynamic>? settings,
    int? expiresAt,
    bool clearExpiry = false,
  }) async {
    ensureStarted();
    final id = group.groupId;
    final next = group.copyWith(
      name: name,
      settings: settings,
      expiresAt: clearExpiry ? null : (expiresAt ?? group.expiresAt),
    );
    _updating.add(id);
    try {
      await _db.updateGroup(next);
      await _ops.enqueue(
        kUpdate,
        key: id,
        payload: {
          'name': ?name,
          'settings': ?settings,
          if (clearExpiry) 'expires_at': null else 'expires_at': ?expiresAt,
        },
        merge: true,
      );
      _changes.add(null);
      await _ops.flush().timeout(const Duration(seconds: 10), onTimeout: () {});
      final refusal = _refusals.remove('update:$id');
      if (refusal != null) {
        await sync();
        return (group: group, synced: false, error: refusal);
      }
      return (group: next, synced: !await _ops.has(kUpdate, id), error: null);
    } finally {
      _updating.remove(id);
    }
  }

  Future<OpResult> _runUpdate(PendingOp op) async {
    final settings = op.payload['settings'];
    final hasExpiry = op.payload.containsKey('expires_at');
    final rawExpiry = op.payload['expires_at'] as int?;
    await _api.updateGroup(
      groupId: op.key,
      name: op.payload['name'] as String?,
      settings: settings is Map ? settings.cast<String, dynamic>() : null,
      expiresAt: rawExpiry,
      clearExpiry: hasExpiry && rawExpiry == null,
    );
    return OpResult.done;
  }

  Future<void> _updateDropped(PendingOp op, String reason) async {
    if (_updating.contains(op.key)) {
      _refusals['update:${op.key}'] = reason;
    } else {
      _notices.add('Could not save the changes to the group: $reason');
      requestSync();
    }
  }

  // ------------------------------------------------------------------ cleanup

  /// A group is gone from this phone: row, members, invites, photo, chat, notifications and keys.
  Future<void> _purgeLocal(String groupId) async {
    await _safe('rows', () => _db.deleteGroupData(groupId));
    await _safe('photo', () => GroupPhotos.instance.forget(groupId));
    await _safe('chat and keys', () async {
      final keys = await ChatService.instance.forgetGroup(groupId);
      if (keys != null) await MeshKeysSync.instance.applyRaw(keys.identity, keys.peers);
    });
  }

  Future<void> _safe(String what, Future<void> Function() job) async {
    try {
      await job();
    } catch (e) {
      debugPrint('[groups] cleanup ($what): $e');
    }
  }

  /// Sign-out.
  Future<void> reset() async {
    _debounce?.cancel();
    _fetching = null;
    _exiting.clear();
    _updating.clear();
    _refusals.clear();
  }
}