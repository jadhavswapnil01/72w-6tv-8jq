// lib/screens/profile/profile_cache.dart
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The last profile the server sent, so the profile page has something true to show offline
/// (instead of a made-up "Traveller") when the phone's database has no user yet. Only the
/// fields the page shows. Cleared on log out.
abstract final class ProfileCache {
  static const _key = 'profile_cache_v1';
  static const _fields = ['name', 'email', 'mobile_number', 'gender', 'nationality', 'age_group', 'tour_type'];

  static Future<Map<String, dynamic>?> read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return null;
      final data = jsonDecode(raw);
      return data is Map ? Map<String, dynamic>.from(data) : null;
    } catch (e) {
      debugPrint('[profile] cache not read: $e');
      return null;
    }
  }

  static Future<void> write(Map<String, dynamic> profile) async {
    try {
      final slim = {for (final f in _fields) if (profile[f] != null) f: profile[f]};
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(slim));
    } catch (e) {
      debugPrint('[profile] cache not saved: $e');
    }
  }

  static Future<void> clear() async {
    try {
      await (await SharedPreferences.getInstance()).remove(_key);
    } catch (e) {
      debugPrint('[profile] cache not cleared: $e');
    }
  }
}
