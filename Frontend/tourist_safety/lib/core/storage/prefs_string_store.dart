import 'package:shared_preferences/shared_preferences.dart';

import '../push/fcm_token_sync.dart';

/// [StringStore] backed by SharedPreferences.
class PrefsStringStore implements StringStore {
  @override
  Future<String?> read(String key) async => (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String key, String value) async =>
      (await SharedPreferences.getInstance()).setString(key, value);
}
