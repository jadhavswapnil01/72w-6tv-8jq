// lib/features/people/person_safety.dart
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/services/api_service.dart';

/// Who the user has muted or blocked, kept on the phone (so it works offline and applies at
/// once). Blocking is also sent to the server, best effort.
///
/// ENFORCEMENT lives elsewhere and must read this:
///   * chat_service / the notification layer: drop or silence direct messages when
///     `PersonSafety.instance.isBlocked(senderId)`, and skip alerts when `isMuted(senderId)`.
///   * this class only stores the choice.
class PersonSafety extends ChangeNotifier {
  PersonSafety._();

  static final PersonSafety instance = PersonSafety._();

  static const _mutedKey = 'people.muted';
  static const _blockedKey = 'people.blocked';

  final Set<String> _muted = {};
  final Set<String> _blocked = {};
  Future<void>? _loading;

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _muted
        ..clear()
        ..addAll(prefs.getStringList(_mutedKey) ?? const []);
      _blocked
        ..clear()
        ..addAll(prefs.getStringList(_blockedKey) ?? const []);
      notifyListeners();
    } catch (e) {
      debugPrint('[people] safety lists not read: $e');
    }
  }

  bool isMuted(String id) => _muted.contains(id);
  bool isBlocked(String id) => _blocked.contains(id);

  Future<void> setMuted(String id, bool on) async {
    await ensureLoaded();
    if (on) {
      _muted.add(id);
    } else {
      _muted.remove(id);
    }
    notifyListeners();
    await _save();
  }

  /// Blocks or unblocks [id] on this phone, then tells the server. True when the server was
  /// told too (the block holds on this phone either way).
  Future<bool> setBlocked(String id, bool on) async {
    await ensureLoaded();
    if (on) {
      _blocked.add(id);
    } else {
      _blocked.remove(id);
    }
    notifyListeners();
    await _save();
    try {
      final api = ApiService();
      if (on) {
        await api.blockPerson(id);
      } else {
        await api.unblockPerson(id);
      }
      return true;
    } catch (e) {
      debugPrint('[people] block not sent to the server: $e');
      return false;
    }
  }

  /// On log out.
  Future<void> clear() async {
    _muted.clear();
    _blocked.clear();
    notifyListeners();
    await _save();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_mutedKey, _muted.toList());
      await prefs.setStringList(_blockedKey, _blocked.toList());
    } catch (e) {
      debugPrint('[people] safety lists not saved: $e');
    }
  }
}
