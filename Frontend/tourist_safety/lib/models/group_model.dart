// lib/models/group_model.dart

import 'dart:convert';
const Object _unset = Object();
class GroupModel {
  final String groupId;
  final String name;
  final String ownerId;
  final String ownerName;
  final String visibility;
  final int memberCount;
  final Map<String, dynamic> settings;
  final int createdAt;
  final int? expiresAt;
  final String myRole;

  /// When the group's photo last changed (ms); null when it has none.
  final int? photoVersion;

  GroupModel({
    required this.groupId,
    required this.name,
    required this.ownerId,
    required this.ownerName,
    required this.visibility,
    required this.memberCount,
    required this.settings,
    required this.createdAt,
    this.expiresAt,
    required this.myRole,
    this.photoVersion,
  });

  factory GroupModel.fromJson(Map<String, dynamic> json) {
    return GroupModel(
      groupId: json['group_id'] ?? '',
      name: json['name'] ?? '',
      ownerId: json['owner_id'] ?? '',
      ownerName: json['owner_name'] ?? '',
      visibility: json['visibility'] ?? 'INVITE_ONLY',
      memberCount: json['member_count'] ?? 0,
      settings: Map<String, dynamic>.from(json['settings'] ?? {}),
      createdAt: json['created_at'] ?? 0,
      expiresAt: json['expires_at'],
      myRole: json['my_role'] ?? 'MEMBER',
      photoVersion: (json['photo_version'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'group_id': groupId,
      'name': name,
      'owner_id': ownerId,
      'owner_name': ownerName,
      'visibility': visibility,
      'member_count': memberCount,
      'settings': settings,
      'created_at': createdAt,
      'expires_at': expiresAt,
      'my_role': myRole,
      'photo_version': photoVersion,
    };
  }

  Map<String, dynamic> toDbMap() {
    return {
      'group_id': groupId,
      'name': name,
      'owner_id': ownerId,
      'owner_name': ownerName,
      'visibility': visibility,
      'member_count': memberCount,
      'settings': settings.isNotEmpty ? json.encode(settings) : null,
      'created_at': createdAt,
      'expires_at': expiresAt,
      'my_role': myRole,
      'photo_version': photoVersion,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  factory GroupModel.fromDbMap(Map<String, dynamic> map) {
    return GroupModel(
      groupId: map['group_id'] ?? '',
      name: map['name'] ?? '',
      ownerId: map['owner_id'] ?? '',
      ownerName: map['owner_name'] ?? '',
      visibility: map['visibility'] ?? 'INVITE_ONLY',
      memberCount: map['member_count'] ?? 0,
      settings: map['settings'] != null 
          ? Map<String, dynamic>.from(json.decode(map['settings']))
          : {},
      createdAt: map['created_at'] ?? 0,
      expiresAt: map['expires_at'],
      myRole: map['my_role'] ?? 'MEMBER',
      photoVersion: (map['photo_version'] as num?)?.toInt(),
    );
  }

  // Helper methods
    /// The owner is known from the owner id, not the role: other admins are not owners.
  bool isOwnedBy(String? userId) => userId != null && userId.isNotEmpty && ownerId == userId;

  /// Stored in `settings` by the Create/Settings screens.
  String get description => '${settings['description'] ?? ''}'.trim();

  GroupModel copyWith({
    String? name,
    Map<String, dynamic>? settings,
    Object? expiresAt = _unset,
    String? myRole,
    int? memberCount,
    Object? photoVersion = _unset,
  }) =>
      GroupModel(
        groupId: groupId,
        name: name ?? this.name,
        ownerId: ownerId,
        ownerName: ownerName,
        visibility: visibility,
        memberCount: memberCount ?? this.memberCount,
        settings: settings ?? this.settings,
        createdAt: createdAt,
        expiresAt: identical(expiresAt, _unset) ? this.expiresAt : expiresAt as int?,
        myRole: myRole ?? this.myRole,
        photoVersion: identical(photoVersion, _unset) ? this.photoVersion : photoVersion as int?,
      );
  bool get isAdmin => myRole == 'ADMIN';
  bool get isExpired => expiresAt != null && DateTime.now().millisecondsSinceEpoch > expiresAt!;
  
  bool get autoShareSOS => settings['auto_share_sos'] == true;
  int get proximityAlertMeters => settings['proximity_alert_meters'] ?? 50;
  bool get locationSharingEnabled => settings['location_sharing_enabled'] == true;
}

class GroupMemberModel {
  final String touristId;
  final String name;
  final String role;
  final int joinedAt;
  final bool isMe;
  final bool isOnline;

  GroupMemberModel({
    required this.touristId,
    required this.name,
    required this.role,
    required this.joinedAt,
    required this.isMe,
    this.isOnline = false,
  });

  factory GroupMemberModel.fromJson(Map<String, dynamic> json) {
    return GroupMemberModel(
      touristId: json['tourist_id'] ?? '',
      name: json['name'] ?? '',
      role: json['role'] ?? 'MEMBER',
      joinedAt: json['joined_at'] ?? 0,
      isMe: json['is_me'] == true,
      isOnline: json['is_online'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'tourist_id': touristId,
      'name': name,
      'role': role,
      'joined_at': joinedAt,
      'is_me': isMe,
      'is_online': isOnline,
    };
  }

  Map<String, dynamic> toDbMap(String groupId) {
    return {
      'group_id': groupId,
      'tourist_id': touristId,
      'name': name,
      'role': role,
      'joined_at': joinedAt,
      'is_me': isMe ? 1 : 0,
      'is_online': isOnline ? 1 : 0,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  factory GroupMemberModel.fromDbMap(Map<String, dynamic> map) {
    return GroupMemberModel(
      touristId: map['tourist_id'] ?? '',
      name: map['name'] ?? '',
      role: map['role'] ?? 'MEMBER',
      joinedAt: map['joined_at'] ?? 0,
      isMe: map['is_me'] == 1,
      isOnline: map['is_online'] == 1,
    );
  }
}

// lib/models/live_session_model.dart

class LiveSessionModel {
  final String sessionId;
  final String touristId;
  final int samplingRateSeconds;
  final Map<String, dynamic> sharedWith;
  final String status;
  final int startTs;
  final int? endTs;

  LiveSessionModel({
    required this.sessionId,
    required this.touristId,
    required this.samplingRateSeconds,
    required this.sharedWith,
    required this.status,
    required this.startTs,
    this.endTs,
  });

  factory LiveSessionModel.fromJson(Map<String, dynamic> json) {
    return LiveSessionModel(
      sessionId: json['session_id'] ?? '',
      touristId: json['tourist_id'] ?? '',
      samplingRateSeconds: json['sampling_rate_seconds'] ?? 5,
      sharedWith: Map<String, dynamic>.from(json['shared_with'] ?? {}),
      status: json['status'] ?? 'ACTIVE',
      startTs: json['start_ts'] ?? 0,
      endTs: json['end_ts'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'session_id': sessionId,
      'tourist_id': touristId,
      'sampling_rate_seconds': samplingRateSeconds,
      'shared_with': sharedWith,
      'status': status,
      'start_ts': startTs,
      'end_ts': endTs,
    };
  }

  bool get isActive => status == 'ACTIVE';
  Duration get duration => Duration(
    milliseconds: (endTs ?? DateTime.now().millisecondsSinceEpoch) - startTs
  );
}