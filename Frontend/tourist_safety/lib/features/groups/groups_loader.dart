import 'package:flutter/foundation.dart';

import '../../models/group_model.dart';

/// One step of loading the user's groups.
class GroupsLoad {
  const GroupsLoad(this.groups, {this.fromPhone = false, this.unreachable = false});

  final List<GroupModel> groups;

  /// The phone's saved copy; the server's answer may still come.
  final bool fromPhone;

  /// The server could not be reached: [groups] are what the phone had saved.
  final bool unreachable;
}

/// The phone's saved groups at once (when there are any), then the server's answer, saved for
/// next time. A failed request keeps the saved groups and says so, instead of reading as "no groups".
/// [fetch] must throw when the server cannot be reached.
Stream<GroupsLoad> loadGroups({
  required Future<List<GroupModel>> Function() cached,
  required Future<List<GroupModel>> Function() fetch,
  required Future<void> Function(GroupModel) save,
  void Function(String groupId, int? photoVersion)? photoSeen,

  /// Given the server's list (a successful answer only), returns what to show and save:
  /// drops groups hidden locally and purges groups the server no longer lists.
  Future<List<GroupModel>> Function(List<GroupModel> fresh)? reconcile,
}) async* {
  var local = const <GroupModel>[];
  try {
    local = await cached();
  } catch (e) {
    debugPrint('[groups] saved copy not read: $e');
  }
  if (local.isNotEmpty) yield GroupsLoad(local, fromPhone: true);
  var fresh = const <GroupModel>[];
  try {
    fresh = await fetch();
    if (reconcile != null) fresh = await reconcile(fresh);
  } catch (e) {
    debugPrint('[groups] server not reached: $e');
    yield GroupsLoad(local, unreachable: true);
    return;
  }
  for (final g in fresh) {
    // The server's word on each group's photo (the phone's copy may be out of date).
    photoSeen?.call(g.groupId, g.photoVersion);
    try {
      await save(g);
    } catch (e) {
      debugPrint('[groups] ${g.groupId} not saved: $e');
    }
  }
  yield GroupsLoad(fresh);
}

/// Groups still running, and groups that have ended.
({List<GroupModel> active, List<GroupModel> past}) splitByExpiry(List<GroupModel> groups, int nowMs) {
  bool ended(GroupModel g) => g.expiresAt != null && nowMs >= g.expiresAt!;
  return (active: [for (final g in groups) if (!ended(g)) g], past: [for (final g in groups) if (ended(g)) g]);
}
